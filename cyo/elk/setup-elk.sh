#!/usr/bin/env bash
# setup-elk.sh - installe ELK mono-noeud sur srv-elk01 (Debian 13, 3,5 Go)
# Elasticsearch + Kibana en Docker, memoire bornee pour tenir a cote du
# jumeau. Pas de Logstash : les agents ecrivent directement dans
# Elasticsearch (port 9200), Kibana ecoute sur le port 5601.
#
# Usage (en root sur srv-elk01) : bash setup-elk.sh
# Les mots de passe sont demandes au lancement, jamais ecrits ici.
# Lignes courtes : le terminal web du portail coupe mal les longues.
set -euo pipefail

VERSION=8.15.3
DOSSIER=/opt/elk

[[ $EUID -eq 0 ]] || { echo "A lancer en root." >&2; exit 1; }

read -r -s -p "Mot de passe du compte elastic : " MDP_ELASTIC
echo
read -r -s -p "Mot de passe du compte kibana_system : " MDP_KIBANA
echo

# ------------------------------------------------------------ Docker
export DEBIAN_FRONTEND=noninteractive
apt-get update -q
apt-get install -y -q docker.io docker-compose curl
systemctl enable --now docker

# Elasticsearch exige ce reglage du noyau.
echo 'vm.max_map_count=262144' > /etc/sysctl.d/90-elk.conf
sysctl -q -p /etc/sysctl.d/90-elk.conf

# ------------------------------------------------------------ compose
mkdir -p "$DOSSIER"
umask 077
cat > "$DOSSIER/.env" <<EOF
ELASTIC_PASSWORD=$MDP_ELASTIC
KIBANA_PASSWORD=$MDP_KIBANA
VERSION=$VERSION
EOF
umask 022

cat > "$DOSSIER/docker-compose.yml" <<'EOF'
services:
  elasticsearch:
    image: docker.elastic.co/elasticsearch/elasticsearch:${VERSION}
    container_name: elasticsearch
    restart: unless-stopped
    environment:
      - discovery.type=single-node
      - ES_JAVA_OPTS=-Xms1g -Xmx1g
      - xpack.security.enabled=true
      - xpack.security.http.ssl.enabled=false
      - ELASTIC_PASSWORD=${ELASTIC_PASSWORD}
    mem_limit: 1800m
    ports:
      - "9200:9200"
    volumes:
      - esdata:/usr/share/elasticsearch/data

  kibana:
    image: docker.elastic.co/kibana/kibana:${VERSION}
    container_name: kibana
    restart: unless-stopped
    depends_on:
      - elasticsearch
    environment:
      - ELASTICSEARCH_HOSTS=http://elasticsearch:9200
      - ELASTICSEARCH_USERNAME=kibana_system
      - ELASTICSEARCH_PASSWORD=${KIBANA_PASSWORD}
      - NODE_OPTIONS=--max-old-space-size=700
    mem_limit: 1100m
    ports:
      - "5601:5601"

volumes:
  esdata:
EOF

cd "$DOSSIER"
docker-compose pull
docker-compose up -d elasticsearch

# ------------------------------------------------------------ kibana_system
echo "Attente d'Elasticsearch (1 a 3 minutes)..."
for i in $(seq 1 60); do
  if curl -s -u "elastic:$MDP_ELASTIC" \
      http://localhost:9200/_cluster/health >/dev/null; then
    break
  fi
  sleep 5
done
curl -s -u "elastic:$MDP_ELASTIC" \
  -H 'Content-Type: application/json' \
  -X POST http://localhost:9200/_security/user/kibana_system/_password \
  -d "{\"password\":\"$MDP_KIBANA\"}" >/dev/null
echo "Mot de passe de kibana_system defini."

docker-compose up -d kibana

# ------------------------------------------------------------ controle
echo
echo "Verifications :"
curl -s -u "elastic:$MDP_ELASTIC" \
  "http://localhost:9200/_cluster/health?pretty" | grep -E 'status|nodes'
docker-compose ps
free -m | head -2
echo
echo "Elasticsearch : http://10.0.0.209:9200 (compte elastic)"
echo "Kibana        : http://10.0.0.209:5601 (pret dans 1 a 2 minutes)"
