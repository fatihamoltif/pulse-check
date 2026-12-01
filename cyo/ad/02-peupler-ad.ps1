# 02-peupler-ad.ps1 - a lancer sur srv-ad01 apres la promotion,
# connecte en CHSAINTPOULS\Administrateur.
# DNS (forwarder vers gw-routeur), OU, groupes, comptes soignants FICTIFS
# et compte de service Keycloak. Relancable : ce qui existe deja est ignore.
# Sans accents et lignes courtes : PowerShell 5.1 lit en ANSI, et le
# terminal web du portail coupe mal les lignes longues au collage.
#Requires -RunAsAdministrator
$ErrorActionPreference = 'Stop'
Import-Module ActiveDirectory

$Domaine = Get-ADDomain
$Base    = $Domaine.DistinguishedName
$Upn     = $Domaine.DNSRoot

# ------------------------------------------------------------ DNS
# Le DC se resout lui-meme ; le reste part vers gw-routeur -> OPNsense.
$carte = Get-NetAdapter | Where-Object Status -eq 'Up' |
    Select-Object -First 1
Set-DnsClientServerAddress -InterfaceIndex $carte.ifIndex `
    -ServerAddresses '127.0.0.1'
Set-DnsServerForwarder -IPAddress '10.0.20.254' | Out-Null
Write-Host 'DNS : resolveur local + forwarder 10.0.20.254 (gw-routeur).'

# ------------------------------------------------------------ OU
function Assurer-OU([string]$Nom, [string]$Parent) {
    $dn = "OU=$Nom,$Parent"
    try {
        Get-ADOrganizationalUnit -Identity $dn | Out-Null
    } catch {
        New-ADOrganizationalUnit -Name $Nom -Path $Parent `
            -ProtectedFromAccidentalDeletion $false
        Write-Host "OU creee : $dn"
    }
    return $dn
}
$ouRacine  = Assurer-OU 'CH-Saint-Pouls' $Base
$ouUtil    = Assurer-OU 'Utilisateurs' $ouRacine
foreach ($service in 'Soins', 'Medecins', 'Administratif', 'Informatique') {
    Assurer-OU $service $ouUtil | Out-Null
}
$ouService = Assurer-OU 'Comptes-de-service' $ouRacine
$ouPostes  = Assurer-OU 'Postes' $ouRacine
$ouGroupes = Assurer-OU 'Groupes' $ouRacine

# Les ordinateurs joints au domaine (pc-inf-01) arrivent dans OU=Postes.
redircmp $ouPostes | Out-Null

# ------------------------------------------------------------ groupes
$groupes = @{
    'GG-Infirmiers'       = 'Personnel infirmier'
    'GG-Medecins'         = 'Medecins'
    'GG-Secretariat'      = 'Secretariat medical'
    'GG-DPI-Utilisateurs' = 'Acces au dossier patient (DPI) via le SSO'
    'GG-Admins-IT'        = 'Equipe informatique'
}
foreach ($g in $groupes.Keys) {
    if (-not (Get-ADGroup -Filter "Name -eq '$g'")) {
        New-ADGroup -Name $g -GroupScope Global `
            -GroupCategory Security -Path $ouGroupes `
            -Description $groupes[$g]
        Write-Host "Groupe cree : $g"
    }
}

# ------------------------------------------------------------ comptes fictifs
# Personnes inventees pour la simulation.
# c.morel est l'infirmiere qui utilise pc-inf-01 (patient zero).
# Format : identifiant;prenom;nom;OU;fonction;groupe metier
$personnes = @(
    'c.morel;Claire;Morel;Soins;Infirmiere - Hospitalisation;GG-Infirmiers',
    'j.petit;Julien;Petit;Soins;Infirmier - Urgences;GG-Infirmiers',
    's.laurent;Sophie;Laurent;Medecins;Medecin interne;GG-Medecins',
    'm.garnier;Marc;Garnier;Medecins;Medecin urgentiste;GG-Medecins',
    'n.roux;Nadia;Roux;Administratif;Secretaire medicale;GG-Secretariat',
    't.lefevre;Thomas;Lefevre;Informatique;Technicien IT;GG-Admins-IT'
)

$invite = 'Mot de passe commun des comptes fictifs (complexite Windows)'
$mdpUtilisateurs = Read-Host $invite -AsSecureString
foreach ($ligne in $personnes) {
    $sam, $prenom, $nom, $ou, $titre, $groupe = $ligne.Split(';')
    $complet = "$prenom $nom"
    if (-not (Get-ADUser -Filter "SamAccountName -eq '$sam'")) {
        $params = @{
            SamAccountName        = $sam
            UserPrincipalName     = "$sam@$Upn"
            GivenName             = $prenom
            Surname               = $nom
            Name                  = $complet
            DisplayName           = $complet
            Title                 = $titre
            Department            = 'CH Saint-Pouls'
            EmailAddress          = "$sam@$Upn"
            Path                  = "OU=$ou,$ouUtil"
            AccountPassword       = $mdpUtilisateurs
            Enabled               = $true
            ChangePasswordAtLogon = $false
        }
        New-ADUser @params
        Write-Host "Utilisateur cree : $sam ($titre)"
    }
    Add-ADGroupMember -Identity $groupe -Members $sam
    # Personnel soignant et administratif : acces au DPI (pas l'IT).
    if ($groupe -ne 'GG-Admins-IT') {
        Add-ADGroupMember -Identity 'GG-DPI-Utilisateurs' -Members $sam
    }
}

# ------------------------------------------------------------ compte Keycloak
# Lu par srv-idp01 pour la federation LDAP. Lecture seule.
if (-not (Get-ADUser -Filter "SamAccountName -eq 'svc-keycloak'")) {
    $invite = 'Mot de passe du compte de service svc-keycloak'
    $mdpService = Read-Host $invite -AsSecureString
    $svc = @{
        SamAccountName       = 'svc-keycloak'
        UserPrincipalName    = "svc-keycloak@$Upn"
        Name                 = 'svc-keycloak'
        Description          = 'Compte LDAP de Keycloak (srv-idp01)'
        Path                 = $ouService
        AccountPassword      = $mdpService
        Enabled              = $true
        PasswordNeverExpires = $true
        CannotChangePassword = $true
    }
    New-ADUser @svc
    Write-Host 'Compte de service cree : svc-keycloak'
}

Write-Host ''
Write-Host "Termine. Base LDAP pour Keycloak : $ouUtil"
Write-Host 'Etape suivante : joindre pc-inf-01 (03-joindre-domaine.ps1).'
