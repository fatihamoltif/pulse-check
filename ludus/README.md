# Jumeau numerique Ludus - CH Saint-Pouls (range PULSE)

Deploiement du jumeau numerique de l'hopital fictif CH Saint-Pouls sur le Proxmox du projet
(groupe 10), avec Ludus. Fichier : [range-config.yml](range-config.yml), valide contre le schema
officiel `https://docs.ludus.cloud/schemas/range-config.json`.

## Plan d'adressage

Adresses : `10.<numero du range>.<VLAN>.<octet>` ; passerelle et DNS Ludus en `.254`.
Domaine AD : `ch-saintpouls.local`.

| VLAN | Zone | VM | Octet | Template | RAM (min-max) | Role |
|---|---|---|---|---|---|---|
| 5 | DMZ | SRV-RP01 | .10 | debian13 | 1 Go | Reverse proxy Nginx (acces externe au DPI) |
| 5 | DMZ | SRV-SMTP01 | .11 | debian13 | 1 Go | Relais mail entrant |
| 10 | Postes cliniques | PC-URG-01 | .11 | win11 | 2-4 Go | Urgences, accueil / tri (session partagee) |
| 10 | Postes cliniques | PC-URG-02 | .12 | win11 | 2-4 Go | Urgences, poste urgentiste |
| 10 | Postes cliniques | **PC-INF-01** | .21 | win11 | 2-4 Go | Poste infirmier, **patient zero (1)** |
| 10 | Postes cliniques | PC-MED-01 | .22 | win11 | 2-4 Go | Poste medecin |
| 10 | Postes cliniques | PC-RAD-01 | .31 | win11 | 2-4 Go | Console du radiologue |
| 15 | Postes administratifs | PC-SEC-01 | .11 | win11 | 2-4 Go | Secretariat medical |
| 15 | Postes administratifs | PC-BDE-01 | .12 | win11 | 2-4 Go | Bureau des entrees |
| 20 | Identite (pivot) | SRV-AD01 | .10 | win2022 | 4 Go | Active Directory + DNS |
| 20 | Identite (pivot) | **SRV-IDP01** | .11 | debian13 | 2-4 Go | Keycloak SSO + MFA (**pivot (3)**) |
| 30 | Collaboratif | SRV-MAIL01 | .10 | debian13 | 2 Go | Messagerie interne |
| 30 | Collaboratif | SRV-COLLAB01 | .11 | debian13 | 2-4 Go | Mattermost + Nextcloud (**existe deja**) |
| 40 | Sante (joyau) | **SRV-DPI01** | .10 | debian13 | 2-4 Go | OpenEMR, patients fictifs (**(4)**) |
| 40 | Sante (joyau) | SRV-IMG01 | .11 | debian13 | 2-4 Go | PACS Orthanc + OHIF + RIS |
| 50 | Wi-Fi BYOD | BYOD-01 | .11 | win11 | 2-4 Go | PC de garde perso, non gere |
| 60 | Biomedical (isole) | BIO-IRM01 | .11 | debian13 | 1 Go | IRM salle 1, modalite DICOM simulee |
| 60 | Biomedical (isole) | BIO-SCAN01 | .12 | debian13 | 1 Go | Scanner des urgences, modalite DICOM simulee |
| 100 | Internet simule | EXT-NET01 | .11 | debian13-xfce | 2 Go | Teletravailleur legitime |
| 100 | Internet simule | **EXT-ATK01** | .66 | debian13 | 2 Go | Attaquant : C2 + faux site de MAJ (**(2)**) |

Total : 20 VM (dont 9 Windows), **38 a 62 Go de RAM** (ballooning), 36 vCPU, plus le routeur Ludus.

**Hors range** (VM permanentes, qui survivent a une remise a zero de l'hopital, non gerees par ce fichier) :
OPNsense (pare-feu et sortie internet du lab), ELK, OpenAEV, PC-SOC-01.

## Matrice des flux

Le trafic entre VLAN est **refuse par defaut**. Les flux marques *hors schema* ne sont pas dessines
sur le schema d'architecture, mais il faut les ouvrir pour que les services et le scenario fonctionnent.
Ils ont ete valides le 20/11/2026 ; il reste a les ajouter au schema.

| Source | Destination | Port | Pourquoi |
|---|---|---|---|
| BYOD (50), Internet simule (100) | SRV-RP01 | tcp/443 | Acces externe au DPI ; rejeu SSO depuis internet (3) |
| Internet simule (100) | SRV-SMTP01 | tcp/25 | Faux mail de l'attaquant |
| SRV-RP01 | SRV-DPI01 | tcp/443 | Publication du DPI |
| SRV-RP01 | SRV-IDP01 | tcp/443,8443 | *hors schema* : login OIDC depuis l'exterieur |
| SRV-SMTP01 | SRV-MAIL01 | tcp/25 | Remise du courrier entrant |
| Postes cliniques (10) | SRV-AD01 | tout | Kerberos, LDAP, DNS, GPO |
| Postes cliniques (10) | SRV-DPI01 | tcp/443 | Consultation du DPI |
| Postes cliniques (10) | SRV-IDP01 | tcp/443,8443 | *hors schema* : redirection OIDC du navigateur |
| PC-RAD-01 | SRV-IMG01 | tcp/443,8042 | *hors schema* : visionneuse OHIF / Orthanc |
| Postes cliniques (10) | SRV-MAIL01 | tcp/443,587,993 | *hors schema* : lecture du faux mail (1) |
| Postes cliniques (10) | Internet simule (100) | tcp/80,443 | *hors schema* : faux update (1) et exfiltration (2) |
| Postes admin (15) | SRV-COLLAB01 | tcp/443 | Mattermost / Nextcloud |
| Postes admin (15) | SRV-AD01 | tout | *hors schema* : postes joints au domaine |
| Postes admin (15) | SRV-MAIL01 | tcp/443,587,993 | *hors schema* : messagerie |
| SRV-DPI01 | SRV-IDP01 | tcp/443,8443 | OIDC |
| Collaboratif (30) | SRV-AD01 | tout | *hors schema* : LDAP, DNS |
| Biomedical (60) | SRV-IMG01 | tcp/4242 | DICOM |
| Biomedical (60) | internet | refuse | Zone isolee |

Pas de regle pour SRV-IDP01 → SRV-AD01 (LDAP) ni pour SRV-DPI01 → SRV-IMG01 (HL7) : ces flux restent dans le meme VLAN.

La sortie vers l'exterieur du range (`external_default: ACCEPT`) passe par OPNsense. C'est aussi
le chemin des journaux vers ELK et des agents vers OpenAEV, qui sont hors range.

## Deploiement (sur le serveur Ludus)

### 1. Etat des lieux, avant de toucher a quoi que ce soit

```bash
ludus version
ludus templates list
ludus range status
ludus range config get > range-config.backup.yml
```

> `PULSE-SRV-COLLAB01` existe deja. Comparer son VLAN et son IP avec la sauvegarde : ce fichier
> le place en VLAN 30, `.11`.

### 2. Construire les templates Windows (environ 1 h ; Ludus telecharge les ISO)

```bash
ludus templates build -n win2022-server-x64-template
ludus templates build -n win11-22h2-x64-enterprise-template
ludus templates status
```

Si les noms Debian different de `ludus-debian13-template` / `ludus-debian13-xfce-template`
dans `ludus templates list`, corriger `template:` dans `range-config.yml`.

### 3. Deployer

```bash
ludus range config set -f range-config.yml
ludus range deploy
ludus range logs -f
```

### 4. Mode exercice

`ludus testing start` prend un snapshot des VM et coupe internet aux postes. ELK et OpenAEV sont
hors range : pour les garder joignables, utiliser `ludus testing allow -i <IP ELK>`, et faire de meme
pour l'IP d'OpenAEV. `ludus testing stop` remet l'hopital a zero.

## Reste a faire apres le deploiement

- **Supervision :** installer l'agent Elastic sur chaque VM (role `badsectorlabs.ludus_elastic_agent`,
  avec `ludus_elastic_fleet_server` et `ludus_elastic_enrollment_token`, une fois l'IP d'ELK connue),
  ainsi que les agents OpenAEV.
- **Services :** Nginx (SRV-RP01), Postfix (SRV-SMTP01), Keycloak + MFA (SRV-IDP01), messagerie
  (SRV-MAIL01), OpenEMR (SRV-DPI01), Orthanc + OHIF (SRV-IMG01), emetteurs DICOM (BIO-*),
  C2 et faux site de MAJ (EXT-ATK01).
- **AD :** comptes soignants fictifs et groupes par service (urgences, hospitalisation, radiologie, administration).
