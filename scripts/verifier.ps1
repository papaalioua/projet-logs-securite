# =====================================================================
#  Vérifie chaque maillon de la chaîne (captures d'écran pour le rapport)
#  Usage : .\scripts\verifier.ps1
# =====================================================================
Set-Location (Split-Path $PSScriptRoot -Parent)
$day = (Get-Date).ToUniversalTime().ToString("yyyy-MM-dd")

function Titre($t) { Write-Host "`n==================== $t ====================" -ForegroundColor Cyan }

Titre "1. Conteneurs"
docker compose ps --format "table {{.Name}}\t{{.Status}}\t{{.Ports}}"

Titre "2. Kafka : topic security-logs"
docker exec kafka /opt/kafka/bin/kafka-topics.sh --bootstrap-server localhost:9092 --describe --topic security-logs

Titre "3. Kafka : 3 derniers messages (format normalisé)"
docker exec kafka /opt/kafka/bin/kafka-console-consumer.sh --bootstrap-server localhost:9092 `
    --topic security-logs --from-beginning --max-messages 3 --timeout-ms 10000 2>$null

Titre "4. Kafka : offsets (nombre de messages publiés par partition)"
docker exec kafka /opt/kafka/bin/kafka-get-offsets.sh --bootstrap-server localhost:9092 --topic security-logs

Titre "5. Cassandra : volumes du jour ($day)"
docker exec cassandra cqlsh -e "SELECT count(*) FROM security.events_by_host_day WHERE host='srv-web' AND day='$day'; SELECT count(*) FROM security.events_by_host_day WHERE host='dc01' AND day='$day'; SELECT window_start, rule, rule_key, nb_events, severite FROM security.alerts_by_day WHERE day='$day';"

Titre "6. Elasticsearch : nombre de documents"
foreach ($i in "security-events", "security-alerts") {
    $c = (Invoke-RestMethod "http://localhost:9200/$i/_count").count
    Write-Host ("{0,-16} {1} documents" -f $i, $c)
}

Titre "7. Spark : dernières mesures de performance"
if (Test-Path .\spark\output\metrics.jsonl) { Get-Content .\spark\output\metrics.jsonl -Tail 4 }

Write-Host "`nKibana : http://localhost:5601   |   Spark UI : http://localhost:4040" -ForegroundColor Green
