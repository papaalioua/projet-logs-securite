# =====================================================================
#  À lancer UNE FOIS sur le PC (PowerShell en ADMINISTRATEUR), puis REDÉMARRER.
#  Corrige l'erreur Docker Desktop :
#    "WSL2 is not supported ... HCS_E_HYPERV_NOT_INSTALLED"
#  (la virtualisation est activée dans le BIOS mais l'hyperviseur Windows ne démarre pas)
#  Hyper-V sert aussi à la VM Windows Server DC01.
# =====================================================================
#Requires -RunAsAdministrator
bcdedit /set hypervisorlaunchtype auto
dism.exe /online /enable-feature /featurename:VirtualMachinePlatform /all /norestart
dism.exe /online /enable-feature /featurename:Microsoft-Windows-Subsystem-Linux /all /norestart
dism.exe /online /enable-feature /featurename:Microsoft-Hyper-V-All /all /norestart
wsl --update
Write-Host "`nTerminé. REDÉMARREZ le PC, puis lancez Docker Desktop." -ForegroundColor Yellow
Write-Host "Vérification après redémarrage : (Get-CimInstance Win32_ComputerSystem).HypervisorPresent  -> doit afficher True"
