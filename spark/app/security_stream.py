"""
security_stream.py — Spark Structured Streaming

Kafka (topic security-logs)
   -> parsing JSON + nettoyage (dates, champs manquants, formats, doublons)
   -> enrichissement (catégorie, score de sévérité)
   -> 4 règles de détection (fenêtres temporelles + watermark)
   -> Cassandra (stockage principal) + Elasticsearch (indexation pour Kibana)

Deux requêtes de streaming tournent en parallèle :
  * "events" : chaque événement normalisé  -> events_by_host_day, events_by_type_day, index security-events
  * "alerts" : agrégats par fenêtre       -> alerts_by_day, index security-alerts
"""
import json
import os
import time

from pyspark.sql import SparkSession, DataFrame
from pyspark.sql import functions as F
from pyspark.sql import types as T

KAFKA = os.getenv("KAFKA_BOOTSTRAP", "kafka:9092")
TOPIC = os.getenv("KAFKA_TOPIC", "security-logs")
CASSANDRA_HOST = os.getenv("CASSANDRA_HOST", "cassandra")
ES_NODES = os.getenv("ES_NODES", "elasticsearch")
CHECKPOINT = os.getenv("CHECKPOINT_DIR", "/data/checkpoints")
OUTPUT_DIR = os.getenv("OUTPUT_DIR", "/data/output")
KEYSPACE = "security"
TRIGGER = "10 seconds"

# --------------------------------------------------------------------------
# Paramètres des règles de détection
# --------------------------------------------------------------------------
WINDOW = "5 minutes"         # fenêtre d'analyse (tumbling window)
WATERMARK = "10 minutes"     # tolérance de retard des événements
R1_SEUIL = 5                 # R1 : échecs AD pour un même compte
R2_SEUIL = 5                 # R2 : échecs SSH depuis une même IP
R3_SEUIL = 20                # R3 : erreurs HTTP (>=400) depuis une même IP
R4_MIN_ECHECS = 3            # R4 : connexion réussie après au moins N échecs

AD_FAIL = ["ad_logon_failure", "ad_kerberos_failure"]
AUTH_FAIL = AD_FAIL + ["ssh_auth_failure"]
AUTH_OK = ["ad_logon_success", "ssh_auth_success"]

SEVERITE_SCORE = {"info": 0, "faible": 1, "moyenne": 2, "elevee": 3, "critique": 4}

spark = (
    SparkSession.builder.appName("security-logs-stream")
    .config("spark.cassandra.connection.host", CASSANDRA_HOST)
    .config("spark.sql.shuffle.partitions", "4")
    .config("spark.sql.session.timeZone", "UTC")
    .getOrCreate()
)
spark.sparkContext.setLogLevel("WARN")

# --------------------------------------------------------------------------
# 1) Lecture Kafka
# --------------------------------------------------------------------------
schema = T.StructType([
    T.StructField("event_id", T.StringType()),
    T.StructField("timestamp", T.StringType()),
    T.StructField("source", T.StringType()),
    T.StructField("host", T.StringType()),
    T.StructField("systeme", T.StringType()),
    T.StructField("type_evenement", T.StringType()),
    T.StructField("utilisateur", T.StringType()),
    T.StructField("adresse_ip", T.StringType()),
    T.StructField("message", T.StringType()),
    T.StructField("severite", T.StringType()),
    T.StructField("http_status", T.IntegerType()),
    T.StructField("http_method", T.StringType()),
    T.StructField("http_path", T.StringType()),
    T.StructField("win_event_id", T.IntegerType()),
    T.StructField("logon_type", T.IntegerType()),
])

raw = (
    spark.readStream.format("kafka")
    .option("kafka.bootstrap.servers", KAFKA)
    .option("subscribe", TOPIC)
    .option("startingOffsets", "earliest")
    .option("failOnDataLoss", "false")
    .option("maxOffsetsPerTrigger", 20000)
    .load()
)

parsed = raw.select(
    F.from_json(F.col("value").cast("string"), schema).alias("e"),
    F.col("timestamp").alias("kafka_ts"),
).select("e.*", "kafka_ts")


# --------------------------------------------------------------------------
# 2) Nettoyage + enrichissement
# --------------------------------------------------------------------------
def vide(c):
    """Vrai si la colonne est nulle, vide ou '-'."""
    return F.col(c).isNull() | (F.trim(F.col(c)) == "") | (F.trim(F.col(c)) == "-")


ip_regex = r"^(\d{1,3}\.){3}\d{1,3}$|^[0-9a-fA-F:]+$"

sev_map = F.create_map(*[x for k, v in SEVERITE_SCORE.items() for x in (F.lit(k), F.lit(v))])

events = (
    parsed
    # message illisible (JSON invalide) -> pas d'event_id -> rejeté
    .filter(F.col("event_id").isNotNull())
    # dates : timestamp ISO8601 de Logstash, sinon heure d'arrivée dans Kafka
    .withColumn("ts", F.coalesce(F.to_timestamp("timestamp"), F.col("kafka_ts")))
    .withColumn("day", F.to_date("ts"))
    # champs manquants / formats incohérents
    .withColumn("host", F.when(vide("host"), "inconnu").otherwise(F.lower(F.trim("host"))))
    .withColumn("source", F.when(vide("source"), "inconnue").otherwise(F.lower(F.trim("source"))))
    .withColumn("systeme", F.when(vide("systeme"), "inconnu").otherwise(F.lower("systeme")))
    .withColumn("type_evenement", F.when(vide("type_evenement"), "autre").otherwise(F.col("type_evenement")))
    .withColumn("utilisateur", F.when(vide("utilisateur"), "inconnu").otherwise(F.lower(F.trim("utilisateur"))))
    .withColumn(
        "adresse_ip",
        F.when(F.trim("adresse_ip").rlike(ip_regex), F.trim("adresse_ip")).otherwise(F.lit("inconnue")),
    )
    .withColumn("message", F.substring(F.coalesce("message", F.lit("")), 1, 1000))
    .withColumn("severite", F.when(vide("severite"), "info").otherwise(F.lower("severite")))
    # enrichissement : catégorie
    .withColumn(
        "categorie",
        F.when(F.col("type_evenement").rlike("^(ssh_auth|ssh_invalid|ad_logon|ad_kerberos|ad_ntlm|sudo_failure)"), "authentification")
        .when(F.col("type_evenement").rlike("^(ad_account|ad_user|ad_group)"), "gestion_comptes")
        .when(F.col("type_evenement").startswith("http_"), "web")
        .otherwise("systeme"),
    )
    # enrichissement : un échec sur un compte privilégié est plus grave
    .withColumn(
        "severite",
        F.when(
            F.col("type_evenement").isin(AUTH_FAIL)
            & F.col("utilisateur").isin("administrator", "administrateur", "admin", "root"),
            F.lit("elevee"),
        ).otherwise(F.col("severite")),
    )
    .withColumn("severite_score", F.coalesce(sev_map[F.col("severite")], F.lit(0)).cast("int"))
    .withColumn("ingest_ts", F.current_timestamp())
    .drop("timestamp", "kafka_ts")
)

COLS_HOST = ["host", "day", "ts", "event_id", "source", "systeme", "type_evenement", "categorie",
             "utilisateur", "adresse_ip", "severite", "severite_score", "http_status", "http_method",
             "http_path", "win_event_id", "logon_type", "message", "ingest_ts"]
COLS_TYPE = ["type_evenement", "day", "ts", "event_id", "host", "source", "systeme", "categorie",
             "utilisateur", "adresse_ip", "severite", "http_status", "win_event_id", "message"]


def to_cassandra(df: DataFrame, table: str):
    (df.write.format("org.apache.spark.sql.cassandra")
       .options(keyspace=KEYSPACE, table=table)
       .mode("append").save())


def to_elastic(df: DataFrame, index: str, id_col: str):
    # dates envoyées en ISO8601 UTC (mapping "date" côté Elasticsearch)
    for c, t in df.dtypes:
        if t == "timestamp":
            df = df.withColumn(c, F.date_format(c, "yyyy-MM-dd'T'HH:mm:ss.SSS'Z'"))
        elif t == "date":
            df = df.withColumn(c, F.date_format(c, "yyyy-MM-dd"))
    (df.write.format("org.elasticsearch.spark.sql")
       .option("es.nodes", ES_NODES)
       .option("es.port", "9200")
       .option("es.nodes.wan.only", "true")
       .option("es.mapping.id", id_col)        # même id => pas de doublon dans l'index
       .mode("append").save(index))


def write_events(df: DataFrame, batch_id: int):
    # doublons : même event_id (fingerprint Logstash) => une seule ligne
    df = df.dropDuplicates(["event_id"]).persist()
    n = df.count()
    if n > 0:
        to_cassandra(df.select(COLS_HOST), "events_by_host_day")
        to_cassandra(df.select(COLS_TYPE), "events_by_type_day")
        to_elastic(df.select(COLS_HOST), "security-events", "event_id")
        print(f"[events] batch {batch_id} : {n} événements écrits (Cassandra + Elasticsearch)", flush=True)
    df.unpersist()


# --------------------------------------------------------------------------
# 3) Règles de détection
#   R1_AD_BRUTEFORCE       : >= 5 échecs AD (4625/4771) pour un même compte en 5 min
#   R2_SSH_BRUTEFORCE      : >= 5 échecs SSH depuis une même IP en 5 min
#   R3_HTTP_ERRORS         : >= 20 réponses HTTP >= 400 depuis une même IP en 5 min
#   R4_SUCCESS_AFTER_FAILS : connexion réussie (AD ou SSH) après >= 3 échecs
#                            pour un même compte dans la même fenêtre
# Un même événement peut alimenter plusieurs règles (explode).
# --------------------------------------------------------------------------
is_fail = F.col("type_evenement").isin(AUTH_FAIL)
is_ok = F.col("type_evenement").isin(AUTH_OK)

matches = (
    events.withWatermark("ts", WATERMARK)
    .withColumn("is_fail", is_fail)
    .withColumn("is_ok", is_ok)
    .withColumn(
        "rules",
        F.filter(
            F.array(
                F.when(F.col("type_evenement").isin(AD_FAIL), F.lit("R1_AD_BRUTEFORCE")),
                F.when(F.col("type_evenement") == "ssh_auth_failure", F.lit("R2_SSH_BRUTEFORCE")),
                F.when(F.col("http_status") >= 400, F.lit("R3_HTTP_ERRORS")),
                F.when(is_fail | is_ok, F.lit("R4_SUCCESS_AFTER_FAILS")),
            ),
            lambda x: x.isNotNull(),
        ),
    )
    .filter(F.size("rules") > 0)
    .withColumn("rule", F.explode("rules"))
    .withColumn(
        "rule_key",
        F.when(F.col("rule").isin("R1_AD_BRUTEFORCE", "R4_SUCCESS_AFTER_FAILS"), F.col("utilisateur"))
        .otherwise(F.col("adresse_ip")),
    )
)

aggregats = (
    matches.groupBy(F.window("ts", WINDOW), "rule", "rule_key")
    .agg(
        F.count(F.lit(1)).alias("nb_events"),
        F.sum(F.col("is_fail").cast("int")).alias("nb_echecs"),
        F.sum(F.col("is_ok").cast("int")).alias("nb_succes"),
        F.min(F.when(F.col("is_fail"), F.col("ts"))).alias("first_fail"),
        F.max(F.when(F.col("is_ok"), F.col("ts"))).alias("last_success"),
        F.min("ts").alias("first_seen"),
        F.max("ts").alias("last_seen"),
        F.collect_set("host").alias("hosts"),
        F.collect_set("adresse_ip").alias("ips"),
    )
)

declenchee = (
    ((F.col("rule") == "R1_AD_BRUTEFORCE") & (F.col("nb_echecs") >= R1_SEUIL))
    | ((F.col("rule") == "R2_SSH_BRUTEFORCE") & (F.col("nb_events") >= R2_SEUIL))
    | ((F.col("rule") == "R3_HTTP_ERRORS") & (F.col("nb_events") >= R3_SEUIL))
    | ((F.col("rule") == "R4_SUCCESS_AFTER_FAILS")
       & (F.col("nb_echecs") >= R4_MIN_ECHECS)
       & (F.col("nb_succes") >= 1)
       & (F.col("last_success") > F.col("first_fail")))
)

description = (
    F.when(F.col("rule") == "R1_AD_BRUTEFORCE",
           F.format_string("%d échecs d'authentification AD pour le compte '%s' en %s",
                           F.col("nb_echecs"), F.col("rule_key"), F.lit(WINDOW)))
    .when(F.col("rule") == "R2_SSH_BRUTEFORCE",
          F.format_string("%d échecs SSH depuis l'adresse %s en %s",
                          F.col("nb_events"), F.col("rule_key"), F.lit(WINDOW)))
    .when(F.col("rule") == "R3_HTTP_ERRORS",
          F.format_string("%d erreurs HTTP (>=400) provoquées par %s en %s",
                          F.col("nb_events"), F.col("rule_key"), F.lit(WINDOW)))
    .otherwise(F.format_string("Connexion réussie du compte '%s' après %d échecs",
                               F.col("rule_key"), F.col("nb_echecs")))
)

severite_alerte = (
    F.when(F.col("rule") == "R4_SUCCESS_AFTER_FAILS", "critique")
    .when(F.col("rule").isin("R1_AD_BRUTEFORCE", "R2_SSH_BRUTEFORCE"), "elevee")
    .otherwise("moyenne")
)


def write_alerts(df: DataFrame, batch_id: int):
    alerts = (
        df.filter(declenchee)
        .select(
            F.sha2(F.concat_ws("|", "rule", "rule_key", F.col("window.start").cast("string")), 256).alias("alert_id"),
            F.to_date(F.col("window.start")).alias("day"),
            F.col("window.start").alias("window_start"),
            F.col("window.end").alias("window_end"),
            "rule", "rule_key",
            severite_alerte.alias("severite"),
            F.col("nb_events").cast("int").alias("nb_events"),
            F.col("nb_echecs").cast("int").alias("nb_echecs"),
            F.col("nb_succes").cast("int").alias("nb_succes"),
            "first_seen", "last_seen",
            F.concat_ws(",", "hosts").alias("hosts"),
            F.concat_ws(",", "ips").alias("ips"),
            description.alias("description"),
            F.current_timestamp().alias("detected_at"),
        )
        .persist()
    )
    if alerts.count() > 0:
        to_cassandra(alerts, "alerts_by_day")
        to_elastic(alerts, "security-alerts", "alert_id")
        print(f"[alerts] batch {batch_id} : ALERTES DÉCLENCHÉES", flush=True)
        alerts.select("window_start", "rule", "rule_key", "nb_events", "severite", "description") \
              .show(truncate=False)
    alerts.unpersist()


# --------------------------------------------------------------------------
# 4) Lancement des deux requêtes
# --------------------------------------------------------------------------
q_events = (
    events.writeStream.queryName("events")
    .foreachBatch(write_events)
    .option("checkpointLocation", f"{CHECKPOINT}/events")
    .trigger(processingTime=TRIGGER)
    .start()
)

q_alerts = (
    aggregats.writeStream.queryName("alerts")
    .outputMode("update")
    .foreachBatch(write_alerts)
    .option("checkpointLocation", f"{CHECKPOINT}/alerts")
    .trigger(processingTime=TRIGGER)
    .start()
)

print("=== Streaming démarré : Kafka -> Spark -> Cassandra + Elasticsearch ===", flush=True)

# --------------------------------------------------------------------------
# 5) Mesures de performance (exigence non fonctionnelle) -> output/metrics.jsonl
# --------------------------------------------------------------------------
os.makedirs(OUTPUT_DIR, exist_ok=True)
metrics_file = os.path.join(OUTPUT_DIR, "metrics.jsonl")
while True:
    if spark.streams.awaitAnyTermination(30):
        break
    for q in (q_events, q_alerts):
        p = q.lastProgress
        if not p:
            continue
        m = {
            "time": p.get("timestamp"),
            "query": q.name,
            "batch": p.get("batchId"),
            "numInputRows": p.get("numInputRows"),
            "inputRowsPerSecond": round(p.get("inputRowsPerSecond") or 0, 2),
            "processedRowsPerSecond": round(p.get("processedRowsPerSecond") or 0, 2),
            "batchDurationMs": (p.get("durationMs") or {}).get("triggerExecution"),
        }
        with open(metrics_file, "a", encoding="utf-8") as f:
            f.write(json.dumps(m) + "\n")
