# =====================================================================
#  DANS LA VM (PowerShell admin) — étape 2/4
#  Installe AD DS + DNS et crée la forêt lab.local (redémarre tout seul).
# =====================================================================
$ErrorActionPreference = "Stop"
Install-WindowsFeature AD-Domain-Services -IncludeManagementTools | Out-Null
Import-Module ADDSDeployment
# Mot de passe DSRM FICTIF, réservé au laboratoire
$dsrm = ConvertTo-SecureString "Dsrm-Lab-2026!" -AsPlainText -Force
Install-ADDSForest -DomainName "lab.local" -DomainNetbiosName "LAB" -InstallDns `
    -SafeModeAdministratorPassword $dsrm -Force
