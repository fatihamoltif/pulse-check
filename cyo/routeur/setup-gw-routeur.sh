#!/usr/bin/env bash
# Configure gw-routeur (CH Saint-Pouls) apres le deploiement CYO-Infra.
#
#   - pose 10.0.X.254 sur chaque carte interne (CYO refuse les IP fixes hors 10.0.0.205-238) ;
#   - dnsmasq : DHCP avec baux fixes par nom de machine + DNS (zone AD transmise a SRV-AD01) ;
#   - nftables : matrice des flux (inter-zones refuse par defaut) + NAT vers le lan OPNsense.
#
# Usage (en root sur gw-routeur) :
#   ./setup-gw-routeur.sh            # affiche la correspondance cartes <-> reseaux, ne change rien
#   ./setup-gw-routeur.sh --apply    # applique la configuration
#
# Les cartes sont associees aux reseaux dans l'ordre de `networks` du YAML CYO (net0 = lan,
# net1 = dmz, ...). Pour forcer : IFACES="eth0 eth1 ..." ./setup-gw-routeur.sh --apply
set -euo pipefail

# Ordre identique a `networks:` de gw-routeur dans cyo/ch-saint-pouls.yaml.
NETS=(lan dmz clinique admin identite collab sante internet)
declare -A SUBNET=(
  [dmz]=10.0.5 [clinique]=10.0.10 [admin]=10.0.15 [identite]=10.0.20 [collab]=10.0.30
  [sante]=10.0.40 [internet]=10.0.100
)
AD_IP=10.0.20.10
AD_DOMAIN=ch-saintpouls.local

# Baux fixes : nom de machine (vars.name dans CYO) -> IP.
RESERVATIONS="
srv-rp01      10.0.5.10
pc-inf-01     10.0.10.21
pc-med-01     10.0.10.22
srv-ad01      10.0.20.10
srv-idp01     10.0.20.11
srv-mail01    10.0.30.10
srv-dpi01     10.0.40.10
ext-atk01     10.0.100.66
"

APPLY=0
[[ "${1:-}" == "--apply" ]] && APPLY=1

# ------------------------------------------------------------------ cartes reseau
if [[ -n "${IFACES:-}" ]]; then
  read -r -a IFS_LIST <<<"$IFACES"
else
  # Cartes physiques triees par adresse PCI (= ordre net0, net1, ... de Proxmox).
  mapfile -t IFS_LIST < <(
    for d in /sys/class/net/*; do
      [[ -e "$d/device" ]] || continue
      printf '%s %s\n' "$(readlink -f "$d/device")" "$(basename "$d")"
    done | LC_ALL=C sort | awk '{print $2}'
  )
fi

if (( ${#IFS_LIST[@]} != ${#NETS[@]} )); then
  echo "ERREUR : ${#IFS_LIST[@]} cartes trouvees (${IFS_LIST[*]}), ${#NETS[@]} attendues." >&2
  echo "Verifier les reseaux de gw-routeur dans CYO, ou forcer IFACES=\"...\"." >&2
  exit 1
fi

declare -A IF
echo "Correspondance cartes <-> reseaux :"
for i in "${!NETS[@]}"; do
  n=${NETS[$i]}; IF[$n]=${IFS_LIST[$i]}
  mac=$(cat "/sys/class/net/${IF[$n]}/address")
  addr=${SUBNET[$n]:+${SUBNET[$n]}.254/24}
  printf '  %-9s %-10s %s  %s\n' "$n" "${IF[$n]}" "$mac" "${addr:-(IP fixe CYO)}"
done
echo "Comparer les MAC avec Proxmox (VM gw-routeur > Hardware) : net0 = lan, net1 = dmz, ..."

if (( ! APPLY )); then
  echo; echo "Rien n'a ete modifie. Relancer avec --apply si la correspondance est bonne."
  exit 0
fi
[[ $EUID -eq 0 ]] || { echo "A lancer en root." >&2; exit 1; }

# ------------------------------------------------------------------ DNS du routeur lui-meme
# Le cloud-init CYO fixe l'IP du lan sans serveur DNS : on donne l'OPNsense au routeur.
# resolv.conf est regenere par dhcpcd ; resolv.conf.tail est recopie a chaque fois.
UPSTREAM_DNS=${UPSTREAM_DNS:-$(
  awk '/^nameserver/ && $2 !~ /^127\./ {print $2; exit}' \
    /run/systemd/resolve/resolv.conf /etc/resolv.conf 2>/dev/null || true)}
UPSTREAM_DNS=${UPSTREAM_DNS:-10.0.0.254}   # OPNsense (LAN 10.0.0.0/24, d'apres CYO "Verifier")
if ! grep -q '^nameserver' /etc/resolv.conf 2>/dev/null; then
  echo "nameserver ${UPSTREAM_DNS}" > /etc/resolv.conf.tail
  echo "nameserver ${UPSTREAM_DNS}" >> /etc/resolv.conf
fi

# ------------------------------------------------------------------ paquets
export DEBIAN_FRONTEND=noninteractive
# Empeche dnsmasq de demarrer avec sa config par defaut pendant l'installation.
printf '#!/bin/sh\nexit 101\n' > /usr/sbin/policy-rc.d && chmod 755 /usr/sbin/policy-rc.d
trap 'rm -f /usr/sbin/policy-rc.d' EXIT
apt-get update -q
apt-get install -y -q dnsmasq nftables
rm -f /usr/sbin/policy-rc.d

# ------------------------------------------------------------------ adresses .254 (au demarrage)
{
  echo '#!/bin/sh'
  echo '# Genere par setup-gw-routeur.sh : pose les passerelles .254 des reseaux internes.'
  for n in "${NETS[@]:1}"; do
    echo "ip link set ${IF[$n]} up"
    echo "ip addr replace ${SUBNET[$n]}.254/24 dev ${IF[$n]}"
  done
} > /usr/local/sbin/gw-routeur-addrs
chmod 755 /usr/local/sbin/gw-routeur-addrs

cat > /etc/systemd/system/gw-routeur-addrs.service <<'EOF'
[Unit]
Description=Passerelles .254 des reseaux internes (CH Saint-Pouls)
After=network-online.target
Wants=network-online.target
Before=dnsmasq.service

[Service]
Type=oneshot
ExecStart=/usr/local/sbin/gw-routeur-addrs
RemainAfterExit=yes

[Install]
WantedBy=multi-user.target
EOF

echo 'net.ipv4.ip_forward=1' > /etc/sysctl.d/90-gw-routeur.conf
sysctl -q -p /etc/sysctl.d/90-gw-routeur.conf

# ------------------------------------------------------------------ dnsmasq (DHCP + DNS)
{
  echo "# Genere par setup-gw-routeur.sh"
  echo "bind-interfaces"
  for n in "${NETS[@]:1}"; do echo "interface=${IF[$n]}"; done
  echo "domain-needed"
  echo "bogus-priv"
  echo "no-resolv"
  echo "server=${UPSTREAM_DNS}"
  echo "server=/${AD_DOMAIN}/${AD_IP}"
  echo "dhcp-authoritative"
  echo "dhcp-option=option:domain-search,${AD_DOMAIN}"
  for n in "${NETS[@]:1}"; do
    s=${SUBNET[$n]}
    echo "dhcp-range=${s}.100,${s}.199,255.255.255.0,10m"
  done
  echo "$RESERVATIONS" | awk 'NF==2 {print "dhcp-host=" $1 "," $2 ",infinite"}'
} > /etc/dnsmasq.d/ch-saint-pouls.conf

# ------------------------------------------------------------------ nftables (matrice des flux)
cat > /etc/nftables.conf <<EOF
#!/usr/sbin/nft -f
# Genere par setup-gw-routeur.sh - matrice des flux CH Saint-Pouls, version allegee (cyo/README.md).
flush ruleset

define LAN_IF   = "${IF[lan]}"
define CLINIQUE = 10.0.10.0/24
define ADMIN    = 10.0.15.0/24
define INTERNET = 10.0.100.0/24
define GROUPE   = 10.0.0.205-10.0.0.238

define RP01    = 10.0.5.10
define PC_INF  = 10.0.10.21
define AD01    = 10.0.20.10
define IDP01   = 10.0.20.11
define MAIL01  = 10.0.30.10
define DPI01   = 10.0.40.10

table inet gw {
  chain input {
    type filter hook input priority 0; policy accept;
  }

  chain forward {
    type filter hook forward priority 0; policy drop;
    ct state established,related accept
    ct state invalid drop

    # --- Entrees depuis l'internet simule (teletravailleur, attaquant)
    ip saddr \$INTERNET ip daddr \$RP01 tcp dport 443 accept comment "internet -> reverse proxy (DPI, SSO)"
    ip saddr \$INTERNET ip daddr \$MAIL01 tcp dport 25 accept comment "internet -> messagerie (faux mail, etape 1)"

    # --- DMZ -> interne
    ip saddr \$RP01 ip daddr \$DPI01 tcp dport 443 accept comment "RP -> DPI"
    ip saddr \$RP01 ip daddr \$IDP01 tcp dport { 443, 8443 } accept comment "RP -> Keycloak (OIDC)"

    # --- Postes cliniques
    ip saddr \$PC_INF ip daddr \$AD01 accept comment "pc-inf-01 (seul poste joint au domaine) -> AD"
    ip saddr \$CLINIQUE ip daddr \$DPI01 tcp dport 443 accept comment "cliniques -> DPI"
    ip saddr \$CLINIQUE ip daddr \$IDP01 tcp dport { 443, 8443 } accept comment "cliniques -> Keycloak"
    ip saddr \$CLINIQUE ip daddr \$MAIL01 tcp dport { 443, 587, 993 } accept comment "cliniques -> messagerie"
    ip saddr \$CLINIQUE ip daddr \$INTERNET tcp dport { 80, 443 } accept comment "cliniques -> internet simule (etapes 1-2)"

    # --- Postes administratifs (secretariat medical : messagerie + DPI via SSO)
    ip saddr \$ADMIN ip daddr \$MAIL01 tcp dport { 443, 587, 993 } accept comment "admin -> messagerie"
    ip saddr \$ADMIN ip daddr \$DPI01 tcp dport 443 accept comment "admin -> DPI"
    ip saddr \$ADMIN ip daddr \$IDP01 tcp dport { 443, 8443 } accept comment "admin -> Keycloak"

    # --- Serveurs
    ip saddr \$DPI01 ip daddr \$IDP01 tcp dport { 443, 8443 } accept comment "DPI -> Keycloak (OIDC)"
    # Keycloak -> AD (LDAP) reste dans le reseau identite : pas de regle necessaire.

    # --- Sortie vers le lan OPNsense (internet, ELK)
    oifname \$LAN_IF accept comment "interne -> lan / internet / ELK"

    # --- Machines du groupe sur le lan (ELK, poste SOC, OpenAEV eventuel) -> tout le jumeau
    iifname \$LAN_IF ip saddr \$GROUPE accept comment "lan groupe -> jumeau"
  }
}

table ip nat {
  chain postrouting {
    type nat hook postrouting priority srcnat; policy accept;
    oifname \$LAN_IF ip saddr 10.0.0.0/16 ip saddr != 10.0.0.0/24 masquerade
  }
}
EOF

nft -c -f /etc/nftables.conf

# ------------------------------------------------------------------ activation
systemctl daemon-reload
systemctl enable --now gw-routeur-addrs.service
systemctl enable nftables dnsmasq
systemctl restart nftables
dnsmasq --test --conf-file=/etc/dnsmasq.d/ch-saint-pouls.conf
systemctl restart dnsmasq

echo
echo "gw-routeur configure. Verifications :"
echo "  ip -br a ; nft list ruleset | head -40 ; journalctl -u dnsmasq -n 20"
echo "Redemarrer ensuite les autres VM pour qu'elles prennent leur bail fixe."
