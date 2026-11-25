#!/bin/sh
# Crée les data views Kibana et importe le tableau de bord.
set -e
KB=http://kibana:5601

until curl -s "$KB/api/status" | grep -q '"level":"available"'; do
  echo "attente de Kibana..."; sleep 5
done

echo "--> data view security-events"
curl -s -f -X POST "$KB/api/data_views/data_view" -H 'kbn-xsrf: true' -H 'Content-Type: application/json' \
  -d '{"override":true,"data_view":{"id":"security-events","title":"security-events*","name":"Evenements de securite","timeFieldName":"ts"}}' > /dev/null

echo "--> data view security-alerts"
curl -s -f -X POST "$KB/api/data_views/data_view" -H 'kbn-xsrf: true' -H 'Content-Type: application/json' \
  -d '{"override":true,"data_view":{"id":"security-alerts","title":"security-alerts*","name":"Alertes de securite","timeFieldName":"window_start"}}' > /dev/null

curl -s -X POST "$KB/api/data_views/default" -H 'kbn-xsrf: true' -H 'Content-Type: application/json' \
  -d '{"data_view_id":"security-events","force":true}' > /dev/null

if [ -f /init/kibana-dashboard.ndjson ]; then
  echo "--> import du tableau de bord"
  curl -s -X POST "$KB/api/saved_objects/_import?overwrite=true" -H 'kbn-xsrf: true' \
       --form file=@/init/kibana-dashboard.ndjson
  echo
fi
echo "Kibana prêt : http://localhost:5601"
