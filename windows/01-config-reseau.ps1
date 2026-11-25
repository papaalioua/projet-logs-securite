# =====================================================================
#  DANS LA VM (PowerShell admin) — étape 1/4
#  IP fixe 192.168.100.10, DNS = lui-même, nom DC01, puis redémarrage.
#  Lancer : Set-ExecutionPolicy -Scope Process Bypass -Force ; C:\lab\01-config-reseau.ps1
# =====================================================================
$ErrorActionPreference = "Stop"
$nic = Get-NetAdapter | Where-Object Status -eq "Up" | Select-Object -First 1
Remove-NetIPAddress -InterfaceIndex $nic.ifIndex -AddressFamily IPv4 -Confirm:$false -ErrorAction SilentlyContinue
Remove-NetRoute -InterfaceIndex $nic.ifIndex -DestinationPrefix 0.0.0.0/0 -Confirm:$false -ErrorAction SilentlyContinue
New-NetIPAddress -InterfaceIndex $nic.ifIndex -IPAddress 192.168.100.10 -PrefixLength 24 -DefaultGateway 192.168.100.1 | Out-Null
Set-DnsClientServerAddress -InterfaceIndex $nic.ifIndex -ServerAddresses 127.0.0.1
# Autoriser le ping (diagnostic) depuis le réseau de labo
Enable-NetFirewallRule -Name "FPS-ICMP4-ERQ-In" -ErrorAction SilentlyContinue
Test-NetConnection 192.168.100.1 -Port 5044 | Select-Object ComputerName, RemotePort, TcpTestSucceeded
Write-Host "Redémarrage dans 5 s (nouveau nom : DC01)..." -ForegroundColor Yellow
Start-Sleep 5
Rename-Computer -NewName "DC01" -Restart -Force
