# =====================================================================
#  DANS LA VM (PowerShell admin) — étape 4/4
#  Installe Winlogbeat comme service et l'envoie vers Logstash (192.168.100.1:5044)
#  Prérequis : C:\lab\winlogbeat-<version>-windows-x86_64.zip et C:\lab\winlogbeat.yml
# =====================================================================
$ErrorActionPreference = "Stop"
$zip = Get-ChildItem C:\lab -Filter "winlogbeat-*-windows-x86_64.zip" | Select-Object -First 1
if (-not $zip) { throw "Zip Winlogbeat introuvable dans C:\lab" }
$dest = "C:\Program Files\Winlogbeat"

if (Get-Service winlogbeat -ErrorAction SilentlyContinue) {
    Stop-Service winlogbeat -ErrorAction SilentlyContinue
}
if (Test-Path $dest) { Remove-Item $dest -Recurse -Force }
Expand-Archive $zip.FullName -DestinationPath "C:\Program Files" -Force
Rename-Item ("C:\Program Files\" + $zip.BaseName) $dest
Copy-Item C:\lab\winlogbeat.yml "$dest\winlogbeat.yml" -Force

Set-Location $dest
.\winlogbeat.exe test config -c .\winlogbeat.yml
.\winlogbeat.exe test output -c .\winlogbeat.yml
powershell.exe -ExecutionPolicy Bypass -File .\install-service-winlogbeat.ps1 | Out-Null
Set-Service winlogbeat -StartupType Automatic
Start-Service winlogbeat
Get-Service winlogbeat
Write-Host "Logs Winlogbeat : C:\ProgramData\winlogbeat\logs" -ForegroundColor Green
