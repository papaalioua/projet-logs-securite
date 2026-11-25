#!/bin/bash
# =====================================================================
#  Scénarios de test côté Linux (exécutés depuis le conteneur "attacker")
#  Usage : docker compose exec attacker bash /tests/linux-tests.sh <test>
#    t1          T1 — accès Web normaux
#    t2          T2 — erreur HTTP 404
#    t3          T3 — 3 échecs SSH
#    ssh-brute   T6 — 6 échecs SSH depuis la même IP      -> alerte R2
#    http-burst  T6 — 25 requêtes vers des pages absentes -> alerte R3
#    ssh-ok      connexion SSH réussie (compte webadmin)
#    fail-ok     3 échecs SSH puis succès (webadmin)      -> alerte R4
#    ad-fail     (optionnel) échecs SMB vers le DC 192.168.100.10 -> R1
#    all         t1 + t2 + t3 + ssh-brute + http-burst + fail-ok
#  Tous les tests visent uniquement les machines du laboratoire.
# =====================================================================
WEB=${WEB:-srv-web}
DC=${DC:-192.168.100.10}
SSH_OPTS="-o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o PubkeyAuthentication=no -o PreferredAuthentications=password -o NumberOfPasswordPrompts=1 -o ConnectTimeout=5 -o LogLevel=ERROR"

t1() {
  echo "== T1 : accès Web =="
  for p in / /index.html /about.html /contact.html /login.html "/login.html?user=alice"; do
    curl -s -o /dev/null -w "  %{http_code}  $p\n" "http://$WEB$p"
  done
}

t2() {
  echo "== T2 : erreur HTTP 404 =="
  curl -s -o /dev/null -w "  %{http_code}  /page-inexistante-test\n" "http://$WEB/page-inexistante-test"
}

ssh_fail() {
  local user=$1 n=$2
  for i in $(seq 1 "$n"); do
    sshpass -p "mauvais-mdp-$i" ssh $SSH_OPTS "$user@$WEB" exit 2>/dev/null
    echo "  tentative SSH $i ($user, mauvais mot de passe) -> échec"
    sleep 1
  done
}

t3() { echo "== T3 : échecs SSH =="; ssh_fail testuser 3; }

ssh_brute() { echo "== T6 / R2 : 6 échecs SSH depuis la même IP =="; ssh_fail admin 6; }

http_burst() {
  echo "== T6 / R3 : rafale d'erreurs HTTP =="
  for i in $(seq 1 25); do
    curl -s -o /dev/null "http://$WEB/admin/backup-$i.php"
  done
  echo "  25 requêtes 404 envoyées"
}

ssh_ok() {
  echo "== Connexion SSH réussie (webadmin) =="
  sshpass -p 'Lab-Web-2026!' ssh $SSH_OPTS "webadmin@$WEB" 'echo "  connecté sur $(hostname) en tant que $(whoami)"'
}

fail_ok() { echo "== R4 : 3 échecs puis succès (webadmin) =="; ssh_fail webadmin 3; ssh_ok; }

ad_fail() {
  echo "== (optionnel) échecs d'authentification SMB vers le DC $DC =="
  for i in $(seq 1 6); do
    smbclient -L "//$DC" -U "LAB\\bob%mauvais-$i" -m SMB3 >/dev/null 2>&1
    echo "  tentative $i (bob) -> échec"
  done
}

case "$1" in
  t1) t1 ;;
  t2) t2 ;;
  t3) t3 ;;
  ssh-brute) ssh_brute ;;
  http-burst) http_burst ;;
  ssh-ok) ssh_ok ;;
  fail-ok) fail_ok ;;
  ad-fail) ad_fail ;;
  all) t1; t2; t3; ssh_brute; http_burst; fail_ok ;;
  *) grep '^#  ' "$0"; exit 1 ;;
esac
echo "Terminé. Les alertes apparaissent ~10-20 s plus tard (docker logs -f spark)."
