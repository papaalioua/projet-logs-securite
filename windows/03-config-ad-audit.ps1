# =====================================================================
#  DANS LA VM (PowerShell admin, connecté en LAB\Administrateur) — étape 3/4
#  - OU, comptes et groupes de test (fictifs)
#  - stratégie de verrouillage : 5 échecs -> verrouillage 10 min
#  - stratégie d'audit avancée (succès + échecs)
# =====================================================================
$ErrorActionPreference = "Stop"
Import-Module ActiveDirectory
$domain = Get-ADDomain
$dn = $domain.DistinguishedName

# --- OU / comptes / groupes ---------------------------------------------
if (-not (Get-ADOrganizationalUnit -Filter "Name -eq 'LabUsers'")) {
    New-ADOrganizationalUnit -Name "LabUsers" -Path $dn -ProtectedFromAccidentalDeletion $false
}
$ou = "OU=LabUsers,$dn"
$motDePasse = ConvertTo-SecureString "Test-Lab-2026!" -AsPlainText -Force   # mot de passe FICTIF

foreach ($u in "alice", "bob", "charlie") {
    if (-not (Get-ADUser -Filter "SamAccountName -eq '$u'")) {
        New-ADUser -Name $u -SamAccountName $u -UserPrincipalName "$u@lab.local" -Path $ou `
            -AccountPassword $motDePasse -Enabled $true -PasswordNeverExpires $true
        Write-Host "utilisateur créé : $u"
    }
}
foreach ($g in "GG-Lab-Web", "GG-Lab-Admins") {
    if (-not (Get-ADGroup -Filter "Name -eq '$g'")) { New-ADGroup -Name $g -GroupScope Global -Path $ou }
}
Add-ADGroupMember -Identity "GG-Lab-Web" -Members alice, bob
Add-ADGroupMember -Identity "GG-Lab-Admins" -Members charlie

# --- Verrouillage de compte ---------------------------------------------
Set-ADDefaultDomainPasswordPolicy -Identity $domain.DNSRoot -LockoutThreshold 5 `
    -LockoutDuration "00:10:00" -LockoutObservationWindow "00:10:00"

# --- Audit avancé -------------------------------------------------------
# Forcer les sous-catégories d'audit avancé (ignore l'ancienne stratégie)
reg add "HKLM\SYSTEM\CurrentControlSet\Control\Lsa" /v SCENoApplyLegacyAuditPolicy /t REG_DWORD /d 1 /f | Out-Null

# GUID = indépendants de la langue de Windows
$sousCategories = [ordered]@{
    "{0CCE9215-69AE-11D9-BED3-505054503030}" = "Ouverture de session (4624/4625)"
    "{0CCE9217-69AE-11D9-BED3-505054503030}" = "Verrouillage du compte"
    "{0CCE923F-69AE-11D9-BED3-505054503030}" = "Validation des informations d'identification (4776)"
    "{0CCE9242-69AE-11D9-BED3-505054503030}" = "Service d'authentification Kerberos (4768/4771)"
    "{0CCE9235-69AE-11D9-BED3-505054503030}" = "Gestion des comptes d'utilisateur (4720/4740)"
    "{0CCE9237-69AE-11D9-BED3-505054503030}" = "Gestion des groupes de sécurité (4728/4732/4756)"
}
foreach ($guid in $sousCategories.Keys) {
    auditpol /set /subcategory:"$guid" /success:enable /failure:enable | Out-Null
    Write-Host ("audit activé : " + $sousCategories[$guid])
}
gpupdate /force | Out-Null

Write-Host "`nVérification :" -ForegroundColor Green
foreach ($guid in $sousCategories.Keys) { auditpol /get /subcategory:"$guid" | Select-Object -Last 1 }
Get-ADDefaultDomainPasswordPolicy | Select-Object LockoutThreshold, LockoutDuration
Get-ADUser -Filter * -SearchBase $ou | Select-Object SamAccountName, Enabled
