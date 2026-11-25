-- =====================================================================
--  Cassandra — stockage principal (Option A)
--  Modélisation "orientée requêtes" : une table par type de recherche.
--  Les mêmes événements sont écrits dans 2 tables (dénormalisation assumée).
-- =====================================================================

-- 1 seul nœud en laboratoire => facteur de réplication 1
-- (en production : NetworkTopologyStrategy, RF=3)
CREATE KEYSPACE IF NOT EXISTS security
  WITH replication = {'class': 'SimpleStrategy', 'replication_factor': 1};

USE security;

-- ---------------------------------------------------------------------
-- Q1 : "les événements d'une machine sur une période (un jour donné),
--       du plus récent au plus ancien"
-- Clé de partition (host, day) : une partition = une machine x un jour
--   -> partitions de taille bornée (pas de partition qui grossit à l'infini)
--   -> la requête par machine + jour lit une seule partition (très rapide)
-- Clés de clustering (ts DESC, event_id) : tri chronologique inverse,
--   recherche par plage horaire (ts >= ... AND ts < ...), event_id rend la
--   ligne unique (2 événements à la même milliseconde) et rend l'écriture
--   idempotente (un doublon réécrit la même ligne).
-- ---------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS events_by_host_day (
  host            text,
  day             date,
  ts              timestamp,
  event_id        text,
  source          text,
  systeme         text,
  type_evenement  text,
  categorie       text,
  utilisateur     text,
  adresse_ip      text,
  severite        text,
  severite_score  int,
  http_status     int,
  http_method     text,
  http_path       text,
  win_event_id    int,
  logon_type      int,
  message         text,
  ingest_ts       timestamp,
  PRIMARY KEY ((host, day), ts, event_id)
) WITH CLUSTERING ORDER BY (ts DESC, event_id ASC);

-- ---------------------------------------------------------------------
-- Q2 : "les événements d'un type donné (ex. ssh_auth_failure,
--       ad_logon_failure) sur un jour donné"
-- ---------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS events_by_type_day (
  type_evenement  text,
  day             date,
  ts              timestamp,
  event_id        text,
  host            text,
  source          text,
  systeme         text,
  categorie       text,
  utilisateur     text,
  adresse_ip      text,
  severite        text,
  http_status     int,
  win_event_id    int,
  message         text,
  PRIMARY KEY ((type_evenement, day), ts, event_id)
) WITH CLUSTERING ORDER BY (ts DESC, event_id ASC);

-- ---------------------------------------------------------------------
-- Q3 : "les alertes d'un jour, les plus récentes d'abord"
-- alert_id = hash(règle, clé, début de fenêtre) => une alerte mise à jour
-- (compteur qui augmente) écrase la précédente au lieu de se dupliquer.
-- ---------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS alerts_by_day (
  day           date,
  window_start  timestamp,
  alert_id      text,
  window_end    timestamp,
  rule          text,
  rule_key      text,
  severite      text,
  nb_events     int,
  nb_echecs     int,
  nb_succes     int,
  first_seen    timestamp,
  last_seen     timestamp,
  hosts         text,
  ips           text,
  description   text,
  detected_at   timestamp,
  PRIMARY KEY ((day), window_start, alert_id)
) WITH CLUSTERING ORDER BY (window_start DESC, alert_id ASC);
