# =====================================================================
#  DANS LA VM — scénarios de test Active Directory (contrôlés, labo uniquement)
#  Les authentifications passent par une connexion réseau NTLM (\\127.0.0.1\IPC$),
#  ce qui génère 4624 (réussite) ou 4625 (échec) sur le contrôleur de domaine.
#
#  .\05-tests-ad.ps1 -Scenario echec          T4 : 1 échec (alice)
#  .\05-tests-ad.ps1 -Scenario succes         T5 : 1 réussite (alice)
#  .\05-tests-ad.ps1 -Scenario bruteforce     T6 : 6 échecs (bob) -> alerte R1 + verrouillage 4740
#  .\05-tests-ad.ps1 -Scenario echecs-succes  3 échecs puis réussite (charlie) -> alerte R4
#  .\05-tests-ad.ps1 -Scenario deverrouiller  déverrouille alice, bob, charlie
# =====================================================================
param(
    [ValidateSet("echec", "succes", "bruteforce", "echecs-succes", "deverrouiller")]
    [string]$Scenario = "echec"
)
$bon = "Test-Lab-2026!"     # mot de passe FICTIF des comptes de test
$cible = "\\127.0.0.1\IPC$"

function Test-Logon([string]$user, [string]$pass) {
    net use $cible /delete /y 2>&1 | Out-Null
    $out = net use $cible /user:"LAB\$user" $pass 2>&1
    $ok = ($LASTEXITCODE -eq 0)
    net use $cible /delete /y 2>&1 | Out-Null
    $etat = if ($ok) { "RÉUSSITE" } else { "ÉCHEC" }
    Write-Host ("{0:HH:mm:ss}  {1,-8} {2}" -f (Get-Date), $user, $etat)
}

switch ($Scenario) {
    "echec"         { Test-Logon "alice" "mauvais-mdp" }
    "succes"        { Test-Logon "alice" $bon }
    "bruteforce"    { 1..6 | ForEach-Object { Test-Logon "bob" "mauvais-$_"; Start-Sleep 1 } }
    "echecs-succes" { 1..3 | ForEach-Object { Test-Logon "charlie" "mauvais-$_"; Start-Sleep 1 }; Test-Logon "charlie" $bon }
    "deverrouiller" { "alice", "bob", "charlie" | ForEach-Object { Unlock-ADAccount $_ }; Write-Host "comptes déverrouillés" }
}

Write-Host "`nDerniers événements de sécurité correspondants :" -ForegroundColor Green
Get-WinEvent -FilterHashtable @{ LogName = "Security"; Id = 4624, 4625, 4740, 4771, 4776; StartTime = (Get-Date).AddMinutes(-2) } -ErrorAction SilentlyContinue |
    Select-Object -First 10 TimeCreated, Id, @{n = "Résultat"; e = { if ($_.Id -in 4625, 4771, 4740) { "échec/alerte" } else { "succès/info" } } } |
    Format-Table -AutoSize
