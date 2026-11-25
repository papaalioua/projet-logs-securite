# Projet — Collecte, centralisation et analyse Big Data des logs de sécurité

ISET Nabeul — Licence RSI 3 — Écosystème Big Data avancé

**Stockage principal retenu : Option A — Apache Cassandra.**
Elasticsearch + Kibana servent uniquement à la recherche et au tableau de bord.

```
 srv-web (conteneur Ubuntu : Nginx + SSH + Filebeat) ──┐
                                                       ├──> Logstash :5044 ──> Kafka (security-logs)
 DC01 (VM Hyper-V Windows Server 2022 : AD DS +        │                              │
       Winlogbeat) ── 192.168.100.10 → 192.168.100.1 ──┘                              v
                                                                    Spark Structured Streaming
                                                                    (nettoyage + 4 règles)
                                                                      │                    │
                                                                      v                    v
                                                            Cassandra (principal)   Elasticsearch ──> Kibana
```

## Contenu

| Dossier | Rôle | Livrable |
|---|---|---|
| `docker-compose.yml`, `.env` | toute la chaîne Big Data + serveur Web + poste de test | L2, L3 |
| `web/` | Machine 1 : Ubuntu 22.04, Nginx, OpenSSH, rsyslog, **Filebeat** | L2, L3 |
| `windows/` | Machine 2 : scripts de création de la VM, AD DS, audit, **Winlogbeat**, tests AD | L2, L3 |
| `logstash/pipeline/security.conf` | parsing + normalisation des 2 sources vers un schéma commun | L3 |
| `spark/app/security_stream.py` | Spark Structured Streaming : nettoyage, enrichissement, 4 règles, écriture | L3, L5 |
| `spark/app/analyse_cassandra.py` | relecture de Cassandra par Spark + agrégations | L4 |
| `cassandra/schema.cql`, `queries.cql` | keyspace, tables, requêtes CQL | L4 |
| `elastic/` | mapping des index + data views + tableau de bord Kibana | L6 |
| `tests/linux-tests.sh`, `windows/05-tests-ad.ps1` | scénarios T1 à T7 | L5, L8 |
| `scripts/verifier.ps1`, `scripts/demo-cql.ps1` | vérification de chaque maillon / démo CQL | L7, L8 |
| `docs/RAPPORT.md` | trame du rapport (réponses aux 8 questions déjà rédigées) | L1, L7 |

## Ressources (PC 16 Go)

| Élément | RAM |
|---|---|
| Stack Docker (limites cumulées) | ~7,5 Go |
| VM DC01 (mémoire dynamique 1 à 3 Go) | ~2 Go |
| Windows hôte | le reste |

Docker Desktop (WSL2) prend par défaut 50 % de la RAM (≈ 8 Go), ce qui suffit.

---

## 0. Prérequis (une seule fois)

- Docker Desktop installé.
- Si Docker Desktop reste bloqué sur « Starting » ou affiche `HCS_E_HYPERV_NOT_INSTALLED` :
  PowerShell **administrateur** → `.\scripts\activer-virtualisation.ps1` → **redémarrer le PC**.

## 1. Démarrer la chaîne Big Data (≈ 10 min la 1re fois)

Prérequis : Docker Desktop lancé.

```powershell
cd projet-logs-securite
docker compose up -d --build
docker compose ps          # attendre que tout soit "running"/"healthy"
docker logs -f spark       # "Streaming démarré" puis des lignes "[events] batch ..."
```

- Kibana : http://localhost:5601 (data views « Evenements de securite » et « Alertes de securite » déjà créées ; tableau de bord : voir § 8)
- Spark UI : http://localhost:4040
- Site Web : http://localhost:8088

La 1re fois, Spark télécharge ses connecteurs (Kafka, Cassandra, Elasticsearch) : 1 à 2 min.

## 2. Tests côté Linux (T1, T2, T3, T6)

```powershell
docker compose exec attacker bash /tests/linux-tests.sh all
docker logs spark --tail 40          # tableau "ALERTES DÉCLENCHÉES" (R2, R3, R4)
.\scripts\verifier.ps1               # chaque maillon : Kafka, Cassandra, Elasticsearch
.\scripts\demo-cql.ps1               # requêtes CQL de démonstration
```

## 3. Machine 2 — Windows Server / Active Directory (≈ 1 h, surtout l'installation de Windows)

1. Télécharger l'ISO **Windows Server 2022 Evaluation** (gratuit) sur le site Microsoft Evaluation Center.
2. Sur le PC, PowerShell **administrateur** :
   ```powershell
   cd projet-logs-securite\windows
   Set-ExecutionPolicy -Scope Process Bypass -Force
   .\00-hote-creer-vm.ps1 -IsoPath "C:\chemin\vers\SERVER_EVAL.iso"
   ```
   (la 1re fois il active Hyper-V → redémarrer le PC → relancer la commande)
3. `Start-VM DC01 ; vmconnect localhost DC01` → installer **Windows Server 2022 Standard (Expérience de bureau)**.
4. Une fois Windows installé, sur le PC : `.\copier-vers-vm.ps1` (copie scripts + Winlogbeat dans `C:\lab`).
5. Dans la VM, PowerShell admin, dans l'ordre :
   ```powershell
   Set-ExecutionPolicy -Scope Process Bypass -Force
   C:\lab\01-config-reseau.ps1        # IP 192.168.100.10, nom DC01 -> redémarre
   C:\lab\02-installer-adds.ps1       # domaine lab.local -> redémarre
   C:\lab\03-config-ad-audit.ps1      # comptes alice/bob/charlie, verrouillage, audit
   C:\lab\04-installer-winlogbeat.ps1 # Winlogbeat -> 192.168.100.1:5044
   ```
6. Tests AD (T4, T5, T6) dans la VM :
   ```powershell
   C:\lab\05-tests-ad.ps1 -Scenario echec          # T4
   C:\lab\05-tests-ad.ps1 -Scenario succes         # T5
   C:\lab\05-tests-ad.ps1 -Scenario bruteforce     # T6 -> alerte R1 + verrouillage (4740)
   C:\lab\05-tests-ad.ps1 -Scenario echecs-succes  # alerte R4
   C:\lab\05-tests-ad.ps1 -Scenario deverrouiller
   ```

Plan d'adressage :

| Machine | IP | Rôle |
|---|---|---|
| PC hôte (vEthernet LabSwitch) | 192.168.100.1 | Docker : Logstash 5044, Kafka, Spark, Cassandra, ES, Kibana |
| DC01 | 192.168.100.10 | AD DS + DNS `lab.local`, Winlogbeat |
| srv-web | réseau Docker `seclogs_default` | Nginx :80 (→ 8088), SSH :22 (→ 2222), Filebeat |
| poste-test | réseau Docker `seclogs_default` | génération des tests |

Flux autorisés : DC01 → 192.168.100.1:5044 (règle de pare-feu limitée à 192.168.100.0/24) ; srv-web → logstash:5044 ;
logstash → kafka:9092 ; spark → kafka:9092, cassandra:9042, elasticsearch:9200 ; kibana → elasticsearch:9200.

## 4. Les 4 règles de détection (Spark)

| Règle | Condition (fenêtre de 5 min) | Sévérité | Test déclencheur |
|---|---|---|---|
| R1_AD_BRUTEFORCE | ≥ 5 échecs AD (4625/4771) pour un même compte | élevée | `05-tests-ad.ps1 -Scenario bruteforce` |
| R2_SSH_BRUTEFORCE | ≥ 5 échecs SSH depuis une même IP | élevée | `linux-tests.sh ssh-brute` |
| R3_HTTP_ERRORS | ≥ 20 réponses HTTP ≥ 400 depuis une même IP | moyenne | `linux-tests.sh http-burst` |
| R4_SUCCESS_AFTER_FAILS | connexion réussie (AD ou SSH) après ≥ 3 échecs du même compte | critique | `linux-tests.sh fail-ok` / `-Scenario echecs-succes` |

Les seuils se modifient en haut de `spark/app/security_stream.py`.

## 5. Test T7 — persistance

```powershell
docker compose restart spark       # ou : docker compose down ; docker compose up -d
.\scripts\demo-cql.ps1             # les données écrites avant sont toujours là
```
Spark reprend au dernier offset Kafka grâce au *checkpoint* (pas de retraitement complet).

## 6. Analyses batch sur Cassandra

```powershell
docker compose run --rm spark-batch     # résultats affichés + CSV dans spark\output\analyse\
```

## 7. Démonstration orale (L8) — un événement de bout en bout (3 min)

1. `docker compose exec attacker bash /tests/linux-tests.sh t2` → une requête 404
2. `docker exec srv-web tail -n 2 /var/log/nginx/access.log` → **log brut**
3. Message dans Kafka : `docker exec kafka /opt/kafka/bin/kafka-console-consumer.sh --bootstrap-server localhost:9092 --topic security-logs --from-beginning | findstr page-inexistante`
4. `docker logs spark --tail 5` → batch traité
5. `.\scripts\demo-cql.ps1` → ligne dans Cassandra (`http_client_error`)
6. Kibana → Discover → `http_status : 404` → **visualisation**

Puis la même chose avec une alerte : `linux-tests.sh ssh-brute` → R2 dans Spark, Cassandra et Kibana.

## 8. Tableau de bord Kibana (L6) — 10 min, à faire une fois les tests lancés

Kibana → **Dashboards → Create dashboard**, puis pour chaque panneau **Create visualization** (Lens) :

| # | Panneau | Data view | Réglage Lens |
|---|---|---|---|
| 1 | Volume d'événements dans le temps | Evenements de securite | Bar vertical stacked — X : `ts` (date histogram), Y : Count, Breakdown : `host` |
| 2 | Répartition par machine / source | Evenements de securite | Donut — Slice by : `host` puis `source` |
| 3 | Types d'événements | Evenements de securite | Bar horizontal — Y : top 10 `type_evenement` |
| 4 | Échecs d'authentification | Evenements de securite | Bar — X : `ts`, Breakdown : `utilisateur`, filtre KQL : `type_evenement : (ssh_auth_failure or ad_logon_failure or ad_kerberos_failure)` |
| 5 | Top IP en erreur HTTP | Evenements de securite | Table — Rows : `adresse_ip`, Metric : Count, filtre : `http_status >= 400` |
| 6 | Alertes | Alertes de securite | Table — Rows : `rule`, `rule_key`, `severite` ; Metrics : Max `nb_events`, Last value `window_start` |

Ajouter en haut du dashboard deux **filtres enregistrés** (« Add filter ») :
`categorie : authentification and type_evenement : *failure*` et `severite : (elevee or critique)`.
Sauvegarder sous **« Sécurité — Vue d'ensemble »**, puis *Stack Management → Saved objects → Export* pour le livrer.

**Exemple d'investigation (rapport) :** alerte R2 dans le panneau 6 → clic sur l'IP → Discover filtré
`adresse_ip : "<ip>"` → on voit la suite d'échecs SSH, les utilisateurs essayés (`admin`, `testuser`, `webadmin`),
puis la connexion réussie de `webadmin` (alerte R4) → conclusion : compte compromis, action = changer le mot de passe / bloquer l'IP.

## 9. Dépannage

| Symptôme | Solution |
|---|---|
| `docker compose ps` : un service redémarre en boucle | `docker logs <nom>` ; souvent un manque de RAM → fermer des applications |
| Rien dans Kafka | `docker logs logstash` et `docker logs srv-web` (Filebeat) |
| DC01 n'envoie rien | dans la VM : `Test-NetConnection 192.168.100.1 -Port 5044` ; logs dans `C:\ProgramData\winlogbeat\logs` ; sur le PC vérifier la règle de pare-feu |
| Heures incohérentes | tout est stocké en UTC ; Kibana affiche l'heure locale du navigateur |
| Tout remettre à zéro | `docker compose down -v` puis `docker compose up -d --build` |

Sécurité : tous les comptes et mots de passe sont **fictifs** et réservés au labo ; les tests visent uniquement
srv-web et DC01. La sécurité d'Elasticsearch est désactivée **uniquement** pour la maquette (voir le rapport).
