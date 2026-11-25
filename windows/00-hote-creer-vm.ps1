# =====================================================================
#  À exécuter sur le PC HÔTE (PowerShell en ADMINISTRATEUR)
#  - active Hyper-V (redémarrage nécessaire la 1re fois)
#  - crée le réseau de labo 192.168.100.0/24 (switch interne "LabSwitch")
#    PC hôte = 192.168.100.1  |  DC01 = 192.168.100.10
#  - ouvre le port 5044 (Logstash) uniquement pour le réseau de labo
#  - crée la VM Windows Server "DC01" (2 vCPU, 2-3 Go RAM, 40 Go)
#  - télécharge Winlogbeat
#
#  ISO : Windows Server 2022 Evaluation (gratuit 180 jours)
#        https://www.microsoft.com/evalcenter/download-windows-server-2022
#  Usage : .\00-hote-creer-vm.ps1 -IsoPath "C:\Users\...\Downloads\SERVER_EVAL_x64FRE_fr-fr.iso"
# =====================================================================
#Requires -RunAsAdministrator
param(
    [Parameter(Mandatory = $true)][string]$IsoPath,
    [string]$VmName = "DC01",
    [string]$VmDir = "C:\HyperV",
    [string]$ElasticVersion = "8.15.3"
)
$ErrorActionPreference = "Stop"

# 1) Hyper-V
$hv = Get-WindowsOptionalFeature -Online -FeatureName Microsoft-Hyper-V-All
if ($hv.State -ne "Enabled") {
    Enable-WindowsOptionalFeature -Online -FeatureName Microsoft-Hyper-V-All -All -NoRestart | Out-Null
    Write-Host "Hyper-V activé. REDÉMARREZ le PC puis relancez ce script." -ForegroundColor Yellow
    exit
}

# 2) Réseau de laboratoire
if (-not (Get-VMSwitch -Name "LabSwitch" -ErrorAction SilentlyContinue)) {
    New-VMSwitch -Name "LabSwitch" -SwitchType Internal | Out-Null
}
$nic = Get-NetAdapter | Where-Object { $_.Name -eq "vEthernet (LabSwitch)" }
if (-not (Get-NetIPAddress -InterfaceIndex $nic.ifIndex -IPAddress 192.168.100.1 -ErrorAction SilentlyContinue)) {
    New-NetIPAddress -InterfaceIndex $nic.ifIndex -IPAddress 192.168.100.1 -PrefixLength 24 | Out-Null
}

# 3) Pare-feu : seul le réseau de labo peut joindre Logstash
if (-not (Get-NetFirewallRule -DisplayName "Lab - Logstash Beats 5044" -ErrorAction SilentlyContinue)) {
    New-NetFirewallRule -DisplayName "Lab - Logstash Beats 5044" -Direction Inbound -Protocol TCP `
        -LocalPort 5044 -RemoteAddress 192.168.100.0/24 -Action Allow -Profile Any | Out-Null
}

# 4) VM
if (-not (Get-VM -Name $VmName -ErrorAction SilentlyContinue)) {
    New-Item -ItemType Directory -Force -Path $VmDir | Out-Null
    New-VM -Name $VmName -Generation 2 -MemoryStartupBytes 2GB -Path $VmDir `
        -NewVHDPath "$VmDir\$VmName.vhdx" -NewVHDSizeBytes 40GB -SwitchName "LabSwitch" | Out-Null
    Set-VMProcessor -VMName $VmName -Count 2
    Set-VMMemory -VMName $VmName -DynamicMemoryEnabled $true -MinimumBytes 1GB -StartupBytes 2GB -MaximumBytes 3GB
    Add-VMDvdDrive -VMName $VmName -Path $IsoPath
    Set-VMFirmware -VMName $VmName -FirstBootDevice (Get-VMDvdDrive -VMName $VmName)
    Set-VM -Name $VmName -AutomaticCheckpointsEnabled $false
    # services d'intégration (dont copie de fichiers hôte -> VM)
    Get-VMIntegrationService -VMName $VmName | Enable-VMIntegrationService
}

# 5) Winlogbeat (même version que la stack Elastic)
$zip = Join-Path $PSScriptRoot "winlogbeat-$ElasticVersion-windows-x86_64.zip"
if (-not (Test-Path $zip)) {
    Write-Host "Téléchargement de Winlogbeat $ElasticVersion..."
    Invoke-WebRequest -UseBasicParsing -OutFile $zip `
        "https://artifacts.elastic.co/downloads/beats/winlogbeat/winlogbeat-$ElasticVersion-windows-x86_64.zip"
}

Write-Host ""
Write-Host "OK. Étapes suivantes :" -ForegroundColor Green
Write-Host " 1. Start-VM $VmName ; vmconnect localhost $VmName   -> installer Windows Server (Expérience de bureau)"
Write-Host " 2. Après l'installation : .\copier-vers-vm.ps1   (copie les scripts dans C:\lab de la VM)"
Write-Host " 3. Dans la VM : exécuter 01, 02, 03, 04 dans l'ordre (PowerShell admin)"
