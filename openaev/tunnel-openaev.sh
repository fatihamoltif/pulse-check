#!/usr/bin/env bash
# tunnel-openaev.sh - relie l'OpenAEV de ce PC au jumeau (Cyberfarm).
#
# Le PC ouvre une connexion SSH vers gw-routeur via la redirection NAT du projet
# (OPNsense WAN 172.16.210.127:2222 -> gw-routeur 10.0.0.205:22) et publie, sur
# gw-routeur, 10.0.10.254:8080 -> OpenAEV local (127.0.0.1:8080).
# Les agents du jumeau joignent donc OpenAEV a http://10.0.10.254:8080.
#
# Pre-requis :
#  - PC sur le reseau de l'INSA (Wi-Fi/cable du campus) : 172.16.210.127 n'est pas
#    joignable ailleurs ;
#  - cle ~/.ssh/pulse_tunnel_openaev installee sur gw-routeur (compte user), limitee
#    a ce seul tunnel : restrict,port-forwarding,permitlisten="10.0.10.254:8080" ;
#  - "GatewayPorts clientspecified" dans /etc/ssh/sshd_config.d/90-tunnel-openaev.conf ;
#  - OpenAEV demarre (docker compose up -d) avec OPENAEV_AGENT-URL=http://10.0.10.254:8080.
#
# Usage : bash tunnel-openaev.sh   (Ctrl+C pour fermer ; le PC doit rester allume)
exec ssh -N \
  -i ~/.ssh/pulse_tunnel_openaev \
  -p 2222 \
  -o ExitOnForwardFailure=yes \
  -o ServerAliveInterval=30 -o ServerAliveCountMax=3 \
  -o StrictHostKeyChecking=accept-new \
  -R 10.0.10.254:8080:127.0.0.1:8080 -R 10.0.10.254:8025:127.0.0.1:8025 \
  user@172.16.210.127
