#!/bin/sh
# Crée les templates d'index (mapping explicite) puis les index.
set -e
ES=http://elasticsearch:9200

until curl -s "$ES/_cluster/health" | grep -Eq '"status":"(green|yellow)"'; do
  echo "attente d'Elasticsearch..."; sleep 5
done

for name in security-events security-alerts; do
  echo "--> template $name"
  curl -s -f -X PUT "$ES/_index_template/$name" -H 'Content-Type: application/json' \
       --data-binary "@/init/template-$name.json"
  echo
  if [ "$(curl -s -o /dev/null -w '%{http_code}' "$ES/$name")" != "200" ]; then
    echo "--> création de l'index $name"
    curl -s -f -X PUT "$ES/$name"; echo
  fi
done

echo "--> mapping security-events :"
curl -s "$ES/security-events/_mapping?pretty" | head -n 60
echo "Elasticsearch prêt."
