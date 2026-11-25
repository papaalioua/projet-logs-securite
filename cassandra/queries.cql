-- =====================================================================
--  Requêtes CQL de démonstration (livrable L4)
--  Lancer :  .\scripts\demo-cql.ps1   (remplace automatiquement __DAY__ par la date du jour UTC)
--  ou      :  docker exec -it cassandra cqlsh   puis copier/coller
-- =====================================================================

-- 1) Volume par machine pour aujourd'hui
SELECT count(*) AS nb_evenements_srv_web FROM security.events_by_host_day WHERE host = 'srv-web' AND day = '__DAY__';
SELECT count(*) AS nb_evenements_dc01    FROM security.events_by_host_day WHERE host = 'dc01'    AND day = '__DAY__';

-- 2) Recherche par HÔTE + PÉRIODE (plage horaire sur la clé de clustering ts)
SELECT ts, type_evenement, utilisateur, adresse_ip, severite
FROM security.events_by_host_day
WHERE host = 'srv-web' AND day = '__DAY__'
  AND ts >= '__DAY__ 00:00:00+0000' AND ts < '__DAY__ 23:59:59+0000'
LIMIT 15;

-- 3) Recherche par TYPE D'ÉVÉNEMENT : échecs SSH du jour
SELECT ts, host, utilisateur, adresse_ip, message
FROM security.events_by_type_day
WHERE type_evenement = 'ssh_auth_failure' AND day = '__DAY__'
LIMIT 15;

-- 4) Échecs d'authentification Active Directory du jour
SELECT ts, host, utilisateur, adresse_ip, win_event_id
FROM security.events_by_type_day
WHERE type_evenement = 'ad_logon_failure' AND day = '__DAY__'
LIMIT 15;

-- 5) Réussites AD (différenciées des échecs par type_evenement / win_event_id)
SELECT ts, host, utilisateur, adresse_ip, win_event_id
FROM security.events_by_type_day
WHERE type_evenement = 'ad_logon_success' AND day = '__DAY__'
LIMIT 15;

-- 6) Erreurs HTTP 4xx (dont les 404 du test T2)
SELECT ts, host, adresse_ip, http_status, message
FROM security.events_by_type_day
WHERE type_evenement = 'http_client_error' AND day = '__DAY__'
LIMIT 15;

-- 7) Alertes produites par Spark aujourd'hui
SELECT window_start, rule, rule_key, nb_events, severite, description
FROM security.alerts_by_day
WHERE day = '__DAY__';

-- 8) LIMITE du modèle : recherche par utilisateur sans connaître la partition
--    => refusée par Cassandra sans ALLOW FILTERING (scan de tout le cluster).
--    Il faudrait une table dédiée events_by_user_day.
-- SELECT * FROM security.events_by_host_day WHERE utilisateur = 'bob';
