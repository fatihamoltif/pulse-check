# Jumeau numerique CYO-Infra - CH Saint-Pouls (version minimale)

Deploiement de l'architecture avec **CYO-Infra** (outil de M. Briffaut), l'alternative a Ludus
proposee par le prof, sur le Proxmox du projet (6 CPU, 492 Go de disque, 32 Go configures).

**Contrainte memoire** : le Proxmox du projet est lui-meme une VM du cluster, en *ballooning*
(32 Go configures, 8 Go minimum). Le 24/11/2026, il n'avait que ~19 Go reels, dont ~14,4 Go libres,
et CYO bloque tout deploiement qui demande plus que la RAM reellement libre. Fixer la memoire a 32 Go
est reserve aux admins du cluster. D'ou cette version minimale a ~14,3 Go : un seul Windows
(le poste infirmier), l'AD en **Samba AD** sur Debian (compatible AD : LDAP, Kerberos, DNS,
jonction de postes Windows) et **ELK** sur le lan.

- [ch-saint-pouls.yaml](ch-saint-pouls.yaml) : l'infra a importer dans CYO (10 VM).
- [routeur/setup-gw-routeur.sh](routeur/setup-gw-routeur.sh) : configuration de `gw-routeur` apres le deploiement.
- [ad/samba-ad-dc.sh](ad/samba-ad-dc.sh) : controleur de domaine Samba AD et comptes fictifs (srv-ad01).
- [elk/setup-elk.sh](elk/setup-elk.sh) : Elasticsearch + Kibana 8.x (paquets Elastic, TLS) sur srv-elk01.
- [dpi/install-openemr.sh](dpi/install-openemr.sh) : DPI OpenEMR 7.0.3 + MariaDB en Docker (srv-dpi01).
- [exemple-export-cyo.yaml](exemple-export-cyo.yaml) : l'export de reference qui a servi a comprendre le format.

La version complete a 20 VM (9 Windows) reste decrite dans [ludus/](../ludus/README.md).

## Machines

| VM | Role | Brick CYO | Reseau | IP (bail fixe) | Memoire / coeurs |
|---|---|---|---|---|---|
| gw-routeur | Routage, DHCP/DNS, filtrage entre zones | `vm-routeur` | lan + les 7 reseaux | 10.0.0.205 (fixe CYO), `.254` ailleurs | 512 Mo / 1 |
| srv-rp01 | Reverse proxy Nginx (DPI + SSO exposes) | `vm-web-nginx` | dmz | 10.0.5.10 | 512 Mo / 1 |
| **pc-inf-01** | Poste infirmier, joint au domaine, **patient zero** | `vm-windows-11` | clinique | 10.0.10.21 | 3 Go / 2 |
| pc-med-01 | Poste medecin (usage legitime du DPI) | `vm-debian-xfce` | clinique | 10.0.10.22 | 1 Go / 1 |
| **srv-ad01** | Samba AD DC : LDAP, Kerberos, DNS du domaine | `vm-debian-generique` | identite | 10.0.20.10 | 1 Go / 1 |
| **srv-idp01** | Keycloak SSO + MFA (comptes AD via LDAP), **pivot** | `vm-keycloak` | identite | 10.0.20.11 | 1,5 Go / 2 |
| srv-mail01 | Messagerie interne + webmail | `vm-mail` | collab | 10.0.30.10 | 768 Mo / 1 |
| **srv-dpi01** | DPI OpenEMR, patients fictifs, **cible** | `vm-lamp` | sante | 10.0.40.10 | 1,5 Go / 2 |
| **ext-atk01** | Attaquant : faux site de MAJ, C2, rejeu de session | `vm-debian-xfce` | internet | 10.0.100.66 | 1 Go / 1 |
| **srv-elk01** | ELK : Elasticsearch + Kibana (sans Logstash) | `vm-debian-generique` | lan | 10.0.0.209 (fixe CYO) | 3,5 Go / 2 |
| **Total** | | | | | **~14,3 Go, 14 vCPU** |

Le reseau `admin` est garde sur le routeur mais n'a plus de machine (pc-sec-01 retire).
La marge memoire est faible (~1 Go) : eteindre `pc-med-01` en dehors des demos.
`PULSE-SRV-COLLAB01` doit rester eteinte.

**Retires par rapport a la version complete** : 7 postes Windows, pc-sec-01, ext-net01, le relais SMTP,
Mattermost/Nextcloud, le PACS, le biomedical, le BYOD, PC-SOC-01 et OpenAEV.

## Chemin d'attaque

1. `ext-atk01` envoie un faux mail a `srv-mail01` (tcp/25) ; l'infirmiere l'ouvre sur `pc-inf-01`
   et lance la « mise a jour » depuis `updates.dpi-editeur.test`.
2. L'infostealer simule envoie les cookies et jetons SSO a `ext-atk01` (sortie 80/443).
3. L'attaquant rejoue la session Keycloak depuis internet, via `srv-rp01` (pivot par l'identite).
4. Il consulte massivement `srv-dpi01` via le reverse proxy.

## Matrice des flux (appliquee par gw-routeur)

Tout le trafic entre zones est refuse, sauf :

| Source | Destination | Port | Pourquoi |
|---|---|---|---|
| Internet simule | srv-rp01 | tcp/443 | Acces externe au DPI et au SSO (teletravail, rejeu etape 3) |
| Internet simule | srv-mail01 | tcp/25 | Faux mail (etape 1) |
| srv-rp01 | srv-dpi01 | tcp/443 | Publication du DPI |
| srv-rp01 | srv-idp01 | tcp/443,8443 | Login OIDC depuis l'exterieur |
| pc-inf-01 | srv-ad01 | tout | Seul poste joint au domaine |
| Postes cliniques | srv-dpi01 | tcp/443 | Consultation du DPI |
| Postes cliniques | srv-idp01 | tcp/443,8443 | Redirection OIDC du navigateur |
| Postes cliniques | srv-mail01 | tcp/443,587,993 | Messagerie (lecture du faux mail) |
| Postes cliniques | Internet simule | tcp/80,443 | Faux update (1) et exfiltration (2) |
| srv-dpi01 | srv-idp01 | tcp/443,8443 | OIDC |
| Tous | lan (internet, srv-elk01) | tout | Mises a jour, envoi des journaux vers ELK (9200) |
| Plage du groupe sur le lan | Tout le jumeau | tout | ELK et poste d'analyse |

## Contraintes de CYO prises en compte

- **IP fixes uniquement dans 10.0.0.205-238.** Seule la patte `lan` de `gw-routeur` a une IP fixe dans
  CYO. Les autres machines sont en DHCP, avec des baux fixes par nom servis par `gw-routeur`.
- **Pas de VLAN ni de pare-feu dans CYO** : chaque reseau est un pont Proxmox, le filtrage est fait en
  nftables sur `gw-routeur`.
- **Ne jamais utiliser `vmbr0`** pour un reseau (consigne du prof : ca bloque le reseau du Proxmox).
- Noms de reseau de 8 caracteres au plus.

## A regler dans CYO apres l'import

1. **Memoire de chaque VM** : la cle YAML de la memoire n'apparait pas dans l'export de reference, donc
   elle n'est pas dans le fichier. Il faut la regler dans *Proprietes → Memoire (Mo)* et *Coeurs* selon le tableau
   (ou l'exporter une fois pour connaitre la cle et l'ajouter au YAML).
2. **Ponts** : *Reseaux → ponts de ce Proxmox*, un pont par reseau, `lan` sur le pont de l'OPNsense.
3. **Verifier** puis **Plan**, avant de **Tester**.

## Apres le deploiement, sur gw-routeur

```bash
./setup-gw-routeur.sh            # verifier la correspondance cartes <-> reseaux (aucune modification)
./setup-gw-routeur.sh --apply
```

Puis redemarrer les autres VM pour qu'elles prennent leur bail fixe. Le script est verifie en syntaxe
et controle sa config (`nft -c`, `dnsmasq --test`) avant de redemarrer les services, mais il n'a pas
encore ete lance sur une vraie VM.
