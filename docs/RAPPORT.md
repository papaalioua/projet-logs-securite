# Rapport — Collecte, centralisation et analyse Big Data des logs de sécurité

ISET Nabeul — Licence RSI 3 — Écosystème Big Data avancé — 2026-2027
Équipe : …………………… · Enseignant : ……………………

> Trame à compléter. Les passages `[CAPTURE …]` indiquent les captures d'écran à insérer.
> Les réponses aux questions du § 14 du cahier des charges sont déjà rédigées en partie 9 : à relire et adapter.

---

## 1. Dossier de conception (L1)

### 1.1 Architecture

```
 srv-web (Nginx, SSH, rsyslog, Filebeat) ─┐
                                          ├─> Logstash :5044 ─> Kafka (topic security-logs, 3 partitions)
 DC01 (AD DS, DNS, Winlogbeat) ───────────┘                               │
                                                             Spark Structured Streaming
                                                         (nettoyage, enrichissement, 4 règles)
                                                               │                       │
                                                  Cassandra (stockage principal)   Elasticsearch ─> Kibana
```

Choix de déploiement : les composants Big Data et le serveur Web Linux sont conteneurisés (Docker Compose),
ce qui est autorisé par le § 10 du cahier des charges ; le contrôleur de domaine est une VM Hyper-V, car AD DS
ne peut pas tourner dans un conteneur Linux. Toute la plateforme démarre avec une seule commande
(`docker compose up -d`), ce qui répond à l'exigence de **reproductibilité**.

### 1.2 Réseau et adressage

| Machine | Adresse | Rôle | Ports exposés |
|---|---|---|---|
| PC hôte (vEthernet LabSwitch) | 192.168.100.1/24 | hôte Docker | 5044 (réservé à 192.168.100.0/24), 5601, 9200, 9042, 4040, 8088, 2222 (localhost) |
| DC01 | 192.168.100.10/24 | AD DS + DNS `lab.local`, Winlogbeat | — |
| srv-web | réseau Docker `seclogs_default` | Nginx, SSH, Filebeat | 80, 22 |
| poste-test | réseau Docker `seclogs_default` | génération des tests | — |

Réseau de labo isolé (switch Hyper-V **interne**, sans accès Internet pour DC01).
Flux autorisés : DC01 → 5044 ; srv-web → logstash:5044 ; logstash → kafka:9092 ;
spark → kafka:9092, cassandra:9042, elasticsearch:9200 ; kibana → elasticsearch:9200.
Horloges : DC01 synchronisé sur l'hôte (service d'intégration Hyper-V), conteneurs = horloge de l'hôte ;
toutes les dates sont stockées en **UTC**.

### 1.3 Ressources et versions réellement utilisées

| Élément | Valeur |
|---|---|
| PC hôte | CPU 12 threads, 16 Go RAM, Windows 10 Pro |
| Ubuntu (srv-web) | 22.04, Nginx 1.18, OpenSSH 8.9, Filebeat 8.15.3 |
| Windows Server | 2022 Evaluation, 2 vCPU, 1-3 Go RAM, Winlogbeat 8.15.3 |
| Logstash / Elasticsearch / Kibana | 8.15.3 |
| Kafka | 3.8.0 (KRaft, sans ZooKeeper) |
| Spark | 3.5.3 (PySpark), mode local[3] |
| Cassandra | 4.1, 1 nœud |

### 1.4 Justification du choix du stockage : Cassandra (Option A)

- Nos besoins d'analyse sont des **recherches ciblées et connues à l'avance** : « que s'est-il passé sur
  telle machine à telle période ? », « tous les échecs SSH du jour », « les alertes du jour ».
  Cassandra répond à ces requêtes en lisant **une seule partition** (latence de quelques ms).
- Écritures très rapides (append-only, LSM-tree), adaptées à un flux continu de logs.
- Écriture **idempotente** : un événement réécrit (même clé primaire) remplace la ligne → gestion naturelle des doublons.
- Montée en charge horizontale (ajout de nœuds) et réplication native.
- Une seule brique à déployer (pas de NameNode/DataNode/YARN), adaptée aux ressources du labo.

Limite assumée : les analyses « tout l'historique » (ex. top IP sur 6 mois) sont moins efficaces qu'avec
HDFS/Parquet ; on les fait avec Spark (`analyse_cassandra.py`), qui lit toute la table.

---

## 2. Serveur Linux / Web (L2)

- Nginx sert 4 pages de test ; journaux `/var/log/nginx/access.log` et `error.log`.
- OpenSSH (authentification par mot de passe pour les tests) ; rsyslog écrit `/var/log/auth.log` et `/var/log/syslog`.
- Filebeat (`web/filebeat.yml`) : 4 entrées `filestream`, chacune marquée par `fields.log_type`.

`[CAPTURE : docker exec srv-web tail /var/log/nginx/access.log et /var/log/auth.log]`

## 3. Windows Server / Active Directory (L2)

- Domaine `lab.local` (NetBIOS `LAB`), OU `LabUsers`, comptes fictifs `alice`, `bob`, `charlie`,
  groupes `GG-Lab-Web`, `GG-Lab-Admins`.
- Verrouillage : 5 échecs → compte verrouillé 10 min.
- Audit avancé activé (succès + échecs) : Ouverture de session, Verrouillage du compte, Validation des
  informations d'identification, Service d'authentification Kerberos, Gestion des comptes d'utilisateur,
  Gestion des groupes de sécurité.

**Événements retenus et distinction réussite / échec**

| ID | Signification | Classé comme |
|---|---|---|
| 4624 | ouverture de session réussie | `ad_logon_success` (réussite) |
| 4625 | échec d'ouverture de session | `ad_logon_failure` (échec) |
| 4771 | échec de pré-authentification Kerberos | `ad_kerberos_failure` (échec) |
| 4776 | validation NTLM : `Status = 0x0` → succès, sinon échec | `ad_ntlm_success` / `ad_ntlm_failure` |
| 4740 | compte verrouillé | `ad_account_lockout` |
| 4720 | compte créé | `ad_user_created` |
| 4728/4732/4756 | membre ajouté à un groupe de sécurité | `ad_group_member_added` |

On distingue une réussite d'un échec **par l'identifiant d'événement** (4624 vs 4625/4771), confirmé par le
mot-clé « Succès de l'audit / Échec de l'audit » et, pour 4776, par le champ `Status`. Les comptes machine
(`DC01$`) et comptes système sont filtrés dans Logstash pour supprimer le bruit.

`[CAPTURE : auditpol /get, Observateur d'événements filtré sur 4625, service Winlogbeat démarré]`

## 4. Logstash et Kafka (L3)

- Entrée `beats` (port 5044) commune aux deux sources ; aiguillage par `[winlog]` ou `[fields][log_type]`.
- Parsing : grok (Nginx access/error, syslog, messages sshd/sudo), filtre `date` (horodatage réel de l'événement, en UTC).
- **Schéma commun** : `timestamp, event_id, source, host, systeme, type_evenement, utilisateur, adresse_ip, message, severite`
  (+ `http_status, http_method, http_path, win_event_id, logon_type` lorsqu'ils existent).
- Différences de format gérées : `TargetUserName`/`IpAddress` côté Windows ↔ grok côté Linux ;
  `::ffff:` retiré des IP Windows ; nom d'hôte FQDN ramené au nom court en minuscules ; champs inutiles supprimés (`prune`).
- `event_id` = empreinte SHA-256 (record_id Windows, ou fichier + offset côté Linux) → identifiant stable pour les doublons.
- Kafka : topic `security-logs`, 3 partitions, clé de message = `host` (ordre conservé par machine), rétention 7 jours.

`[CAPTURE : kafka-topics --describe ; kafka-console-consumer montrant un message Linux et un message Windows]`

## 5. Spark Structured Streaming (L3, L5)

Traitements (`spark/app/security_stream.py`) :

1. lecture Kafka (`startingOffsets=earliest`, checkpoint → reprise exacte après redémarrage) ;
2. parsing JSON avec schéma explicite ; rejet des messages illisibles ;
3. nettoyage : conversion de dates (repli sur l'heure Kafka), valeurs manquantes → `inconnu`, IP invalides →
   `inconnue`, minuscules, troncature du message, suppression des doublons par `event_id` ;
4. enrichissement : `categorie` (authentification / gestion_comptes / web / systeme), `severite_score`,
   sévérité relevée pour les échecs sur comptes privilégiés (`admin`, `administrator`, `root`) ;
5. écriture : Cassandra (2 tables) + Elasticsearch ;
6. détection : agrégation par fenêtre de 5 min avec watermark de 10 min.

| Règle | Condition | Sévérité | Événements déclencheurs | Résultat obtenu |
|---|---|---|---|---|
| R1_AD_BRUTEFORCE | ≥ 5 échecs AD (4625/4771) même compte / 5 min | élevée | `05-tests-ad.ps1 -Scenario bruteforce` (6 échecs de bob) | `[CAPTURE]` |
| R2_SSH_BRUTEFORCE | ≥ 5 échecs SSH même IP / 5 min | élevée | `linux-tests.sh ssh-brute` | `[CAPTURE]` |
| R3_HTTP_ERRORS | ≥ 20 réponses ≥ 400 même IP / 5 min | moyenne | `linux-tests.sh http-burst` | `[CAPTURE]` |
| R4_SUCCESS_AFTER_FAILS | réussite après ≥ 3 échecs du même compte / 5 min | critique | `linux-tests.sh fail-ok`, `-Scenario echecs-succes` | `[CAPTURE]` |

`alert_id = SHA-256(règle | clé | début de fenêtre)` : quand le compteur d'une fenêtre augmente, l'alerte est mise
à jour au lieu d'être dupliquée.

## 6. Stockage Cassandra (L4)

Voir `cassandra/schema.cql` (commenté) et `cassandra/queries.cql`.

| Table | Clé de partition | Clustering | Requête servie |
|---|---|---|---|
| `events_by_host_day` | `(host, day)` | `ts DESC, event_id` | événements d'une machine sur une période |
| `events_by_type_day` | `(type_evenement, day)` | `ts DESC, event_id` | événements d'un type (ex. échecs SSH) |
| `alerts_by_day` | `day` | `window_start DESC, alert_id` | alertes du jour |

- Le **jour dans la clé de partition** borne la taille des partitions (une partition par machine et par jour).
- `ts DESC` permet de lire directement les événements les plus récents et de faire des plages horaires.
- `event_id` en dernière clé rend chaque ligne unique et les écritures idempotentes.

**Limites et conséquences du modèle** : dénormalisation (chaque événement écrit 2 fois → plus d'espace disque) ;
une requête non prévue (ex. par utilisateur) est refusée sans `ALLOW FILTERING` → il faudrait une table
`events_by_user_day` ; pas de jointures ni d'agrégations complexes en CQL → déléguées à Spark ;
`count(*)` sur une grosse partition est coûteux ; RF=1 en labo = aucune tolérance aux pannes.

`[CAPTURE : demo-cql.ps1 (requêtes par hôte+période, par type, alertes) ; docker compose run --rm spark-batch]`

## 7. Elasticsearch et Kibana (L6)

- Index `security-events` et `security-alerts`, mapping explicite (`elastic/template-*.json`) :
  `ts` en `date`, `host/source/utilisateur/severite` en `keyword`, `message` en `text`.
- Les documents utilisent `event_id` / `alert_id` comme `_id` → pas de doublons dans l'index.
- Tableau de bord « Sécurité — Vue d'ensemble » : volume dans le temps par machine, répartition par source,
  échecs d'authentification, top IP en erreur, table des alertes ; filtres sur échecs et alertes.
- Exemple d'investigation : `[à rédiger à partir du README § 8 + captures]`.

## 8. Tests et mesures (L7)

| Test | Action | Résultat attendu | Résultat obtenu |
|---|---|---|---|
| T1 Accès Web | `linux-tests.sh t1` | `http_access` dans Kafka, Cassandra, Kibana | `[CAPTURE]` |
| T2 Erreur HTTP | `linux-tests.sh t2` | `http_client_error`, `http_status = 404` | `[CAPTURE]` |
| T3 Échec SSH | `linux-tests.sh t3` | `ssh_auth_failure` côté Linux | `[CAPTURE]` |
| T4 Échec AD | `05-tests-ad.ps1 -Scenario echec` | `ad_logon_failure` (4625) | `[CAPTURE]` |
| T5 Succès AD | `05-tests-ad.ps1 -Scenario succes` | `ad_logon_success` (4624), distinct des échecs | `[CAPTURE]` |
| T6 Détection | `ssh-brute`, `http-burst`, `bruteforce`, `fail-ok` | alertes R1 à R4 | `[CAPTURE]` |
| T7 Persistance | `docker compose restart spark` puis `demo-cql.ps1` | données toujours présentes, reprise au checkpoint | `[CAPTURE]` |

**Performance** : `spark/output/metrics.jsonl` (lignes/s en entrée et traitées par micro-batch, durée des batchs)
+ Spark UI (http://localhost:4040 → Structured Streaming). Résultat mesuré : `……… événements en ……… s`.

**Fiabilité** : comparer le nombre de messages Kafka (`kafka-get-offsets`) au nombre de lignes Cassandra
pour une même période → pertes / doublons éventuels.

---

## 9. Réponses aux questions du cahier des charges

**1. Pourquoi centraliser les journaux issus de systèmes différents ?**
Chaque serveur ne voit qu'une partie d'une attaque : un attaquant peut scanner le site Web, essayer SSH puis
tenter des comptes AD. Centraliser permet de corréler ces traces sur une même chronologie, de conserver les
logs hors des machines (un attaquant qui compromet un serveur ne peut pas effacer les copies), d'appliquer
des règles de détection communes, d'avoir une seule interface d'investigation et de respecter les durées de
conservation imposées par la réglementation.

**2. Quelles différences entre un log Linux et un événement Windows/Active Directory ?**
Un log Linux est une **ligne de texte libre** dans un fichier (syslog, Nginx) dont le format dépend du programme :
il faut le parser (grok). Un événement Windows est un **enregistrement structuré** (XML/EVTX) dans un journal
(Security, System), identifié par un **ID d'événement** numérique et des champs nommés (`TargetUserName`,
`IpAddress`, `LogonType`, `Status`). Linux horodate souvent sans fuseau ni année ; Windows en UTC précis.
Côté AD, l'authentification d'un compte de domaine est enregistrée sur le **contrôleur de domaine**, pas
seulement sur le poste.

**3. Quel est le rôle de Filebeat/Winlogbeat, Logstash et Kafka ?**
Filebeat/Winlogbeat sont des agents légers qui **collectent** les journaux à la source, mémorisent leur position
(pas de relecture ni de perte au redémarrage) et les envoient. Logstash **reçoit, parse, normalise et enrichit**
les deux formats vers un schéma commun. Kafka est un **bus de messages durable** qui découple producteurs et
consommateurs : il absorbe les pics, conserve les messages (rétention 7 jours) et permet de rejouer le flux ou
d'ajouter d'autres consommateurs sans toucher à la collecte.

**4. Quelles transformations Spark réalise-t-il sur les événements ?**
Parsing JSON avec schéma, conversion des dates, remplacement des valeurs manquantes, validation des IP,
normalisation (minuscules, troncature), dédoublonnage par `event_id`, enrichissement (catégorie, score de
sévérité), puis agrégations par fenêtres temporelles pour les 4 règles de détection, et écriture vers Cassandra
et Elasticsearch.

**5. Pourquoi avoir choisi Cassandra ? Quelles analyses ce choix facilite-t-il ?**
Voir § 1.4. Il facilite les recherches opérationnelles rapides par machine/période, par type d'événement et
la consultation des alertes du jour, avec des écritures massives et idempotentes. Les analyses globales sur
l'historique passent par Spark.

**6. Quelle différence entre le stockage principal et l'indexation Elasticsearch ?**
Cassandra est la **source de vérité** durable : toutes les données, modèle orienté requêtes, réplication,
conservation longue. Elasticsearch est un **index de recherche** : recherche plein texte, filtres libres,
agrégations interactives pour Kibana. Il peut être reconstruit à partir de Cassandra ou de Kafka ; on peut
y appliquer une rétention plus courte.

**7. Comment fonctionne une règle de détection ? Quels faux positifs peut-elle produire ?**
Spark regroupe les événements par fenêtre de 5 min et par clé (compte ou IP), compte les échecs/réussites et
déclenche une alerte quand un seuil est dépassé ; le watermark de 10 min permet d'accepter les événements en
retard. Faux positifs possibles : utilisateur qui a oublié son mot de passe (R1), script mal configuré ou
service avec un ancien mot de passe (R1/R2), plusieurs utilisateurs derrière une même IP NAT (R2/R3), robot
d'indexation ou lien cassé générant des 404 (R3), utilisateur qui retrouve son mot de passe après 3 essais (R4).
Faux négatifs : attaque lente qui reste sous le seuil, attaque répartie sur plusieurs IP, attaque à cheval sur
deux fenêtres (fenêtres fixes).

**8. Limites rencontrées et améliorations proposées**
- Limites : un seul nœud Cassandra/Kafka (pas de haute disponibilité) ; sécurité Elasticsearch désactivée et
  flux non chiffrés en labo ; seuils fixes ; fenêtres fixes ; ressources d'un seul PC (16 Go) ;
  `………` (problèmes rencontrés par l'équipe).
- Améliorations : TLS entre Beats/Logstash/Kafka et authentification ES ; cluster Cassandra 3 nœuds (RF=3) ;
  fenêtres glissantes et seuils adaptatifs (moyenne/écart-type par machine) ; enrichissement GeoIP et listes
  de réputation ; notification des alertes (mail/Slack) ; TTL Cassandra pour la rétention ; table
  `events_by_user_day` ; corrélation multi-sources (même IP sur le Web et SSH puis AD).

---

## 10. Conclusion

`[à rédiger : objectifs atteints, ce que l'équipe a appris]`
