# 01-promouvoir-dc.ps1 - a lancer sur srv-ad01 (Windows Server 2025), en administrateur local.
# Fixe l'IP de srv-ad01, installe AD DS + DNS et cree la foret ch-saintpouls.local.
# La machine redemarre a la fin ; lancer ensuite 02-peupler-ad.ps1.
# (Fichier volontairement sans accents : Windows PowerShell 5.1 lit les scripts en ANSI.)
#Requires -RunAsAdministrator
$ErrorActionPreference = 'Stop'

$Domaine    = 'ch-saintpouls.local'
$NetBIOS    = 'CHSAINTPOULS'
$IP         = '10.0.20.10'      # meme adresse que le bail fixe de gw-routeur
$Prefixe    = 24
$Passerelle = '10.0.20.254'     # gw-routeur (DNS en attendant que l'AD reponde)

# 1. Nom de la machine (normalement deja pose par cloudbase-init)
if ($env:COMPUTERNAME -ne 'SRV-AD01') {
    Rename-Computer -NewName 'SRV-AD01' -Force
    Write-Host 'Machine renommee en SRV-AD01 : elle redemarre, relancez ce script ensuite.'
    Restart-Computer -Force
    return
}

# 2. IP fixe : un controleur de domaine ne doit pas dependre du DHCP
$carte = Get-NetAdapter | Where-Object Status -eq 'Up' | Select-Object -First 1
Write-Host "Carte reseau : $($carte.Name)"
Set-NetIPInterface -InterfaceIndex $carte.ifIndex -Dhcp Disabled
Get-NetIPAddress -InterfaceIndex $carte.ifIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue |
    Remove-NetIPAddress -Confirm:$false
Get-NetRoute -InterfaceIndex $carte.ifIndex -DestinationPrefix '0.0.0.0/0' -ErrorAction SilentlyContinue |
    Remove-NetRoute -Confirm:$false
New-NetIPAddress -InterfaceIndex $carte.ifIndex -IPAddress $IP -PrefixLength $Prefixe -DefaultGateway $Passerelle | Out-Null
Set-DnsClientServerAddress -InterfaceIndex $carte.ifIndex -ServerAddresses $Passerelle
Write-Host "IP fixee : $IP/$Prefixe, passerelle $Passerelle"

# 3. Roles AD DS + DNS
Install-WindowsFeature AD-Domain-Services, DNS -IncludeManagementTools | Out-Null
Write-Host 'Roles AD DS et DNS installes.'

# 4. Nouvelle foret (le mot de passe DSRM sert a restaurer l'AD ; le noter dans un endroit sur)
$dsrm = Read-Host 'Mot de passe DSRM (mode restauration AD)' -AsSecureString
Install-ADDSForest `
    -DomainName $Domaine `
    -DomainNetbiosName $NetBIOS `
    -InstallDns `
    -SafeModeAdministratorPassword $dsrm `
    -Force
# Install-ADDSForest redemarre la machine automatiquement.
