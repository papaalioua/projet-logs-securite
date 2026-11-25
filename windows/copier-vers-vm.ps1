# À exécuter sur le PC HÔTE (admin), VM démarrée et Windows installé.
# Copie les scripts, winlogbeat.yml et le zip Winlogbeat dans C:\lab de la VM.
#Requires -RunAsAdministrator
param([string]$VmName = "DC01")
$ErrorActionPreference = "Stop"
$files = Get-ChildItem -Path $PSScriptRoot -File | Where-Object { $_.Name -match '^0[1-5].*\.ps1$|winlogbeat' }
foreach ($f in $files) {
    Copy-VMFile -Name $VmName -SourcePath $f.FullName -DestinationPath "C:\lab\$($f.Name)" `
        -CreateFullPath -FileSource Host -Force
    Write-Host "copié : $($f.Name)"
}
Write-Host "Fichiers disponibles dans C:\lab sur $VmName" -ForegroundColor Green
