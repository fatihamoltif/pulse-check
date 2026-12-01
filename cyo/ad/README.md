# Active Directory - ch-saintpouls.local

> **Mise a jour du 26/11/2026 : `srv-ad01` est desormais un controleur de domaine Samba AD sur
> Debian** (meme nom, meme adresse 10.0.20.10), pour liberer la memoire d'ELK. Il se configure en
> une fois avec [samba-ad-dc.sh](samba-ad-dc.sh), lance en root par SSH (copier-coller possible) :
> domaine `ch-saintpouls.local`, NetBIOS **`CHSP`**, OU `CHSP` (`Personnel`, `Comptes de service`),
> groupes `GRP-*`, comptes fictifs `i.dupont`, `m.leroy`, `s.moreau` et compte `svc-keycloak`.
> Avec Samba, utiliser `CHSP\Administrator` pour joindre le poste et `CHSP\i.dupont` pour s'y connecter
> (les noms `CHSAINTPOULS\...` et `c.morel` plus bas concernent la version Windows).
> Les scripts PowerShell `01` et `02` ci-dessous sont conserves pour une eventuelle version
> Windows Server ; `03-joindre-domaine.ps1` et l'amorce servent toujours a joindre `pc-inf-01`.

Mise en place de l'AD du CH Saint-Pouls sur `srv-ad01` (version Windows Server 2025, 10.0.20.10) et
jonction du poste infirmier `pc-inf-01` (Windows 11, 10.0.10.21).

| Script | Ou | Ce qu'il fait |
|---|---|---|
| [01-promouvoir-dc.ps1](01-promouvoir-dc.ps1) | srv-ad01 | IP fixe 10.0.20.10, roles AD DS + DNS, foret `ch-saintpouls.local` (NetBIOS `CHSAINTPOULS`), redemarrage |
| [02-peupler-ad.ps1](02-peupler-ad.ps1) | srv-ad01 | Forwarder DNS vers gw-routeur, OU, groupes, comptes fictifs, compte de service `svc-keycloak` |
| [03-joindre-domaine.ps1](03-joindre-domaine.ps1) | pc-inf-01 | Verifie que le DNS trouve le DC, puis jonction au domaine (le poste arrive dans `OU=Postes`) |

Les scripts sont sans accents (Windows PowerShell 5.1 les lit en ANSI) et leur syntaxe a ete verifiee
avec le parseur PowerShell. Aucun mot de passe n'est ecrit dedans : ils sont demandes a l'execution.

## Contenu de l'annuaire

```
CH-Saint-Pouls
├── Utilisateurs
│   ├── Soins          c.morel (infirmiere, utilise pc-inf-01 : patient zero), j.petit
│   ├── Medecins       s.laurent, m.garnier
│   ├── Administratif  n.roux (secretaire medicale)
│   └── Informatique   t.lefevre (technicien IT)
├── Comptes-de-service svc-keycloak (lecture LDAP pour srv-idp01)
├── Postes             pc-inf-01 apres jonction
└── Groupes            GG-Infirmiers, GG-Medecins, GG-Secretariat, GG-DPI-Utilisateurs, GG-Admins-IT
```

Toutes ces personnes sont **fictives**. `GG-DPI-Utilisateurs` servira a autoriser l'acces au DPI via Keycloak.

## Procedure

### 1. Servir les scripts depuis gw-routeur

Les consoles Windows de Proxmox ne permettent pas le copier-coller : on depose les scripts sur gw-routeur
(SSH, ou le copier-coller marche) et les machines Windows les telechargent.

Sur gw-routeur, en root (`su -`) :

```bash
mkdir -p /root/ad && cd /root/ad
cat > 01-promouvoir-dc.ps1 <<'FIN'
# coller le contenu du script, puis Entree, FIN, Entree
```

Faire de meme pour `02-peupler-ad.ps1` et `03-joindre-domaine.ps1`, puis :

```bash
sed -i 's/\x1b\[20[01]~//g' *.ps1    # retire les caracteres parasites du collage
python3 -m http.server 8000          # laisser tourner pendant les etapes 2 a 4
```

### 2. Promouvoir srv-ad01

Proxmox → VM **4004 (srv-ad01)** → **Console**. Se connecter avec le compte administrateur local, ouvrir
**PowerShell** puis :

```powershell
iwr http://10.0.20.254:8000/01-promouvoir-dc.ps1 -OutFile C:\01.ps1 -UseBasicParsing
powershell -ExecutionPolicy Bypass -File C:\01.ps1
```

Le script demande un mot de passe **DSRM** (restauration de l'AD) puis redemarre (5 a 10 minutes).

### 3. Peupler l'AD

Se reconnecter en `CHSAINTPOULS\Administrateur` (meme mot de passe que l'administrateur local avant la
promotion), puis :

```powershell
iwr http://10.0.20.254:8000/02-peupler-ad.ps1 -OutFile C:\02.ps1 -UseBasicParsing
powershell -ExecutionPolicy Bypass -File C:\02.ps1
```

Il demande le mot de passe commun des comptes fictifs et celui de `svc-keycloak` (a reutiliser dans Keycloak).

### 4. Joindre pc-inf-01

Proxmox → VM **4002 (pc-inf-01)** → **Console**, PowerShell **en administrateur** :

```powershell
iwr http://10.0.10.254:8000/03-joindre-domaine.ps1 -OutFile C:\03.ps1 -UseBasicParsing
powershell -ExecutionPolicy Bypass -File C:\03.ps1
```

Apres le redemarrage, se connecter en `CHSAINTPOULS\c.morel`.

### 5. Arreter le serveur de fichiers

Sur gw-routeur : `Ctrl+C` dans la fenetre de `python3 -m http.server`.

## Verifications

Sur srv-ad01 :

```powershell
Get-ADDomain | Select-Object DNSRoot, NetBIOSName, PDCEmulator
Get-ADUser -Filter * -SearchBase 'OU=CH-Saint-Pouls,DC=ch-saintpouls,DC=local' | Select-Object SamAccountName
Get-ADComputer pc-inf-01 | Select-Object DistinguishedName
Resolve-DnsName deb.debian.org      # le forwarder vers gw-routeur fonctionne
```

Sur pc-inf-01, `Resolve-DnsName _ldap._tcp.dc._msdcs.ch-saintpouls.local -Type SRV` doit renvoyer
`srv-ad01.ch-saintpouls.local` : c'est gw-routeur (dnsmasq) qui transmet la zone a l'AD.
