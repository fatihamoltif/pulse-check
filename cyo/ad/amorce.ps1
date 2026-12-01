# amorce.ps1 - servie comme index.html par gw-routeur (python3 -m http.server 80).
# La console noVNC ne transmet ni Shift ni AltGr : impossible d'y taper
# chiffres, points ou barres obliques. On tape seulement :
#   $g = select -inp (get-dnsclientserveraddress -interfacealias e* `
#        -addressfamily ($true -shl $true)) -exp serveraddresses
#   iex (irm $g)
# $g contient l'adresse du routeur (DNS du poste). Cette amorce copie
# les scripts AD dans $env:PUBLIC sous des noms sans chiffre ni point.
$base = "http://$g"
$dest = $env:PUBLIC
$fichiers = @{
    'promouvoir' = '01-promouvoir-dc.ps1'
    'peupler'    = '02-peupler-ad.ps1'
    'joindre'    = '03-joindre-domaine.ps1'
}
foreach ($nom in $fichiers.Keys) {
    $url = "$base/$($fichiers[$nom])"
    Invoke-WebRequest $url -OutFile "$dest\$nom" -UseBasicParsing
    Write-Host "Copie : $dest\$nom"
}
Write-Host 'Lancer ensuite : cd $env:public ; iex (get-content NOM -raw)'
