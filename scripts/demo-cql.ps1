# Exécute les requêtes CQL de démonstration (cassandra\queries.cql) pour la date du jour (UTC)
# Usage : .\scripts\demo-cql.ps1            (aujourd'hui)
#         .\scripts\demo-cql.ps1 2026-12-01 (autre jour)
param([string]$Day = (Get-Date).ToUniversalTime().ToString("yyyy-MM-dd"))
Set-Location (Split-Path $PSScriptRoot -Parent)
$cql = [IO.File]::ReadAllText((Resolve-Path .\cassandra\queries.cql), [Text.Encoding]::UTF8).TrimStart([char]0xFEFF).Replace("__DAY__", $Day)
$tmp = Join-Path $env:TEMP "demo-queries.cql"
[IO.File]::WriteAllText($tmp, $cql, (New-Object Text.UTF8Encoding($false)))
docker cp $tmp cassandra:/tmp/demo-queries.cql | Out-Null
docker exec cassandra cqlsh -f /tmp/demo-queries.cql
