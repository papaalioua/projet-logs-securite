"""
analyse_cassandra.py — relecture du stockage principal (Cassandra) avec Spark
et agrégations analytiques (livrable L4 / question 5 du rapport).

Lancement :  docker compose run --rm spark-batch
Résultats  :  affichés + CSV dans spark/output/analyse/
"""
import os

from pyspark.sql import SparkSession
from pyspark.sql import functions as F

OUT = os.path.join(os.getenv("OUTPUT_DIR", "/data/output"), "analyse")

spark = (
    SparkSession.builder.appName("analyse-cassandra")
    .config("spark.cassandra.connection.host", os.getenv("CASSANDRA_HOST", "cassandra"))
    .config("spark.sql.session.timeZone", "UTC")
    .getOrCreate()
)
spark.sparkContext.setLogLevel("WARN")


def table(name):
    return spark.read.format("org.apache.spark.sql.cassandra").options(keyspace="security", table=name).load()


events = table("events_by_host_day").cache()
alerts = table("alerts_by_day").cache()

print(f"\nTotal événements stockés : {events.count()}   |   Total alertes : {alerts.count()}\n")


def show_and_save(df, name, title):
    print(f"=== {title} ===")
    df.show(30, truncate=False)
    df.coalesce(1).write.mode("overwrite").option("header", True).csv(os.path.join(OUT, name))


show_and_save(
    events.groupBy("systeme", "host", "source").count().orderBy(F.desc("count")),
    "volume_par_machine_source", "Volume par machine / source")

show_and_save(
    events.groupBy("categorie", "type_evenement").count().orderBy(F.desc("count")),
    "volume_par_type", "Répartition par type d'événement")

show_and_save(
    events.groupBy(F.date_trunc("hour", "ts").alias("heure"), "host").count().orderBy("heure", "host"),
    "volume_par_heure", "Volume par heure et par machine")

show_and_save(
    events.filter(F.col("categorie") == "authentification")
    .groupBy("utilisateur")
    .agg(F.sum(F.col("type_evenement").rlike("failure").cast("int")).alias("echecs"),
         F.sum(F.col("type_evenement").rlike("success").cast("int")).alias("reussites"))
    .orderBy(F.desc("echecs")),
    "auth_par_utilisateur", "Authentifications par utilisateur (échecs / réussites)")

show_and_save(
    events.filter(F.col("type_evenement").isin("ssh_auth_failure", "http_client_error", "http_server_error"))
    .groupBy("adresse_ip", "type_evenement").count().orderBy(F.desc("count")),
    "top_ip_suspectes", "Top adresses IP suspectes")

show_and_save(
    events.filter(F.col("http_status").isNotNull()).groupBy("http_status").count().orderBy("http_status"),
    "codes_http", "Codes HTTP")

show_and_save(
    alerts.groupBy("rule", "severite").agg(F.count(F.lit(1)).alias("nb_alertes"), F.sum("nb_events").alias("nb_evenements"))
    .orderBy("rule"),
    "alertes_par_regle", "Alertes par règle")

spark.stop()
