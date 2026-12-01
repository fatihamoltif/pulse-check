# 03-joindre-domaine.ps1 - a lancer sur pc-inf-01 (Windows 11), en administrateur local.
# Joint le poste infirmier au domaine ch-saintpouls.local. Il arrive dans OU=Postes et redemarre.
# Le DNS du poste (gw-routeur, 10.0.10.254) transmet ch-saintpouls.local a srv-ad01.
# (Fichier volontairement sans accents : Windows PowerShell 5.1 lit les scripts en ANSI.)
#Requires -RunAsAdministrator
$ErrorActionPreference = 'Stop'
$Domaine = 'ch-saintpouls.local'

if ($env:COMPUTERNAME -ne 'PC-INF-01') {
    Rename-Computer -NewName 'PC-INF-01' -Force
    Write-Host 'Machine renommee en PC-INF-01 : elle redemarre, relancez ce script ensuite.'
    Restart-Computer -Force
    return
}

# Verifie que le poste trouve le controleur de domaine avant de tenter la jonction.
try {
    $srv = Resolve-DnsName "_ldap._tcp.dc._msdcs.$Domaine" -Type SRV
    Write-Host "Controleur de domaine trouve : $(($srv | Where-Object Type -eq 'SRV').NameTarget)"
} catch {
    Write-Host "Le DNS ne trouve pas le domaine $Domaine. Verifier srv-ad01 (02-peupler-ad.ps1 lance ?) et gw-routeur." -ForegroundColor Red
    return
}

$cred = Get-Credential -Message 'Compte autorise a joindre le domaine (ex. CHSAINTPOULS\Administrateur)'
Add-Computer -DomainName $Domaine -Credential $cred -Restart -Force
