#!/usr/bin/env bash
# samba-ad-dc.sh - fait de srv-ad01 (Debian 13) le controleur de domaine
# Samba AD de ch-saintpouls.local (LDAP + Kerberos + DNS, compatible AD),
# puis cree les OU, groupes et comptes FICTIFS de l'hopital.
#
# Usage (en root sur srv-ad01) : bash samba-ad-dc.sh
# Les mots de passe sont demandes au lancement, jamais ecrits dans le
# fichier. Relancable : ce qui existe deja est ignore.
# Lignes courtes : le terminal web du portail coupe mal les longues.
set -euo pipefail

REALM=CH-SAINTPOULS.LOCAL
DOMAINE=CHSAINTPOULS
DNSDOM=ch-saintpouls.local
IP=10.0.20.10
FORWARDER=10.0.20.254          # gw-routeur
RACINE="OU=CH-Saint-Pouls"
UTIL="OU=Utilisateurs,$RACINE"

[[ $EUID -eq 0 ]] || { echo "A lancer en root." >&2; exit 1; }
if ! ip -4 -o addr | grep -q " $IP/"; then
  echo "L'adresse $IP n'est pas sur cette machine." >&2
  exit 1
fi

read -r -s -p "Mot de passe Administrator du domaine : " MDP_ADMIN
echo
read -r -s -p "Mot de passe commun des comptes fictifs : " MDP_USERS
echo
read -r -s -p "Mot de passe du compte svc-keycloak : " MDP_SVC
echo

# ------------------------------------------------------------ nom et hosts
hostnamectl set-hostname srv-ad01
sed -i '/srv-ad01/d' /etc/hosts
echo "$IP srv-ad01.$DNSDOM srv-ad01" >> /etc/hosts
# Empeche cloud-init de remettre "127.0.1.1 srv-ad01" au redemarrage.
mkdir -p /etc/cloud/cloud.cfg.d
echo 'manage_etc_hosts: false' > /etc/cloud/cloud.cfg.d/99-samba-ad.cfg

# ------------------------------------------------------------ paquets
export DEBIAN_FRONTEND=noninteractive
debconf-set-selections <<EOF
krb5-config krb5-config/default_realm string $REALM
krb5-config krb5-config/kerberos_servers string srv-ad01.$DNSDOM
krb5-config krb5-config/admin_server string srv-ad01.$DNSDOM
EOF
apt-get update -q
apt-get install -y -q samba krb5-user winbind smbclient \
  ldb-tools dnsutils

# Le role AD DC remplace smbd/nmbd/winbind lances separement.
for s in smbd nmbd winbind; do
  systemctl disable --now "$s" 2>/dev/null || true
  systemctl mask "$s" 2>/dev/null || true
done

# ------------------------------------------------------------ domaine
if [[ ! -f /var/lib/samba/private/sam.ldb ]]; then
  if [[ -f /etc/samba/smb.conf ]]; then
    mv /etc/samba/smb.conf /etc/samba/smb.conf.orig
  fi
  samba-tool domain provision \
    --use-rfc2307 \
    --realm="$REALM" \
    --domain="$DOMAINE" \
    --server-role=dc \
    --dns-backend=SAMBA_INTERNAL \
    --host-ip="$IP" \
    --option="dns forwarder = $FORWARDER" \
    --adminpass="$MDP_ADMIN"
  echo "Domaine $REALM cree."
else
  echo "Domaine deja provisionne : etape ignoree."
fi
cp /var/lib/samba/private/krb5.conf /etc/krb5.conf

# ------------------------------------------------------------ resolveur
# Le DC se resout lui-meme ; dhcpcd ne doit plus reecrire resolv.conf.
if [[ -f /etc/dhcpcd.conf ]]; then
  if ! grep -q '^nohook resolv.conf' /etc/dhcpcd.conf; then
    echo 'nohook resolv.conf' >> /etc/dhcpcd.conf
  fi
fi
systemctl disable --now systemd-resolved 2>/dev/null || true
rm -f /etc/resolv.conf
printf 'search %s\nnameserver 127.0.0.1\n' "$DNSDOM" > /etc/resolv.conf

# ------------------------------------------------------------ service
systemctl unmask samba-ad-dc
systemctl enable samba-ad-dc
systemctl restart samba-ad-dc
sleep 8

# ------------------------------------------------------------ annuaire
ok() { "$@" >/dev/null 2>&1 && echo "  + $*" | cut -c1-70 || true; }

echo "Unites d'organisation :"
for ou in "$RACINE" "$UTIL" \
  "OU=Soins,$UTIL" "OU=Medecins,$UTIL" \
  "OU=Administratif,$UTIL" "OU=Informatique,$UTIL" \
  "OU=Comptes-de-service,$RACINE" "OU=Postes,$RACINE" \
  "OU=Groupes,$RACINE"; do
  ok samba-tool ou add "$ou"
done

echo "Groupes :"
for g in GG-Infirmiers GG-Medecins GG-Secretariat \
  GG-DPI-Utilisateurs GG-Admins-IT; do
  ok samba-tool group add "$g" --groupou="OU=Groupes,$RACINE"
done

# Personnes inventees. c.morel utilise pc-inf-01 (patient zero).
# Format : identifiant;prenom;nom;OU;fonction;groupe metier
PERSONNES="
c.morel;Claire;Morel;Soins;Infirmiere Hospitalisation;GG-Infirmiers
j.petit;Julien;Petit;Soins;Infirmier Urgences;GG-Infirmiers
s.laurent;Sophie;Laurent;Medecins;Medecin interne;GG-Medecins
m.garnier;Marc;Garnier;Medecins;Medecin urgentiste;GG-Medecins
n.roux;Nadia;Roux;Administratif;Secretaire medicale;GG-Secretariat
t.lefevre;Thomas;Lefevre;Informatique;Technicien IT;GG-Admins-IT
"
echo "Utilisateurs :"
while IFS=';' read -r sam prenom nom ou titre groupe; do
  [[ -z "$sam" ]] && continue
  ok samba-tool user create "$sam" "$MDP_USERS" \
    --userou="OU=$ou,$UTIL" \
    --given-name="$prenom" --surname="$nom" \
    --mail-address="$sam@$DNSDOM" --job-title="$titre"
  ok samba-tool group addmembers "$groupe" "$sam"
  if [[ "$groupe" != GG-Admins-IT ]]; then
    ok samba-tool group addmembers GG-DPI-Utilisateurs "$sam"
  fi
done <<< "$PERSONNES"

echo "Compte de service Keycloak :"
ok samba-tool user create svc-keycloak "$MDP_SVC" \
  --userou="OU=Comptes-de-service,$RACINE" \
  --description="Lecture LDAP pour Keycloak (srv-idp01)"
ok samba-tool user setexpiry svc-keycloak --noexpiry

# ------------------------------------------------------------ controle
echo
echo "Verifications :"
systemctl is-active samba-ad-dc || true
dig +short -t SRV "_ldap._tcp.$DNSDOM" @127.0.0.1 || true
dig +short deb.debian.org @127.0.0.1 | head -1 || true
samba-tool user list | sort | tr '\n' ' ' || true
echo
echo "Base LDAP pour Keycloak : $UTIL,DC=ch-saintpouls,DC=local"
echo "LDAPS : ldaps://srv-ad01.$DNSDOM:636 (certificat auto-signe)"
