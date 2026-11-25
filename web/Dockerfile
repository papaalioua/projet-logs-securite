# Machine 1 — Serveur Web Linux : Nginx + OpenSSH + rsyslog + Filebeat
FROM ubuntu:22.04

ARG ELASTIC_VERSION=8.15.3
ENV DEBIAN_FRONTEND=noninteractive TZ=UTC

RUN apt-get update \
 && apt-get install -y --no-install-recommends \
      nginx openssh-server rsyslog supervisor sudo curl ca-certificates tzdata \
 && curl -fsSL -o /tmp/filebeat.deb \
      "https://artifacts.elastic.co/downloads/beats/filebeat/filebeat-${ELASTIC_VERSION}-amd64.deb" \
 && dpkg -i /tmp/filebeat.deb \
 && rm -f /tmp/filebeat.deb \
 && rm -rf /var/lib/apt/lists/*

# rsyslog : pas d'accès au noyau dans un conteneur -> désactiver imklog
#           et pas de changement d'utilisateur (droits d'écriture sur /var/log)
RUN sed -i -e '/imklog/s/^/#/' -e '/^\$PrivDropTo/s/^/#/' /etc/rsyslog.conf \
 # SSH : authentification par mot de passe (comptes de test fictifs)
 && mkdir -p /run/sshd \
 && sed -i 's/^#\?PasswordAuthentication.*/PasswordAuthentication yes/' /etc/ssh/sshd_config \
 && sed -i 's/^#\?PermitRootLogin.*/PermitRootLogin no/' /etc/ssh/sshd_config \
 && sed -i 's/^#\?MaxAuthTries.*/MaxAuthTries 3/' /etc/ssh/sshd_config \
 # compte de test (fictif)
 && useradd -m -s /bin/bash webadmin \
 && echo 'webadmin:Lab-Web-2026!' | chpasswd \
 && usermod -aG sudo webadmin

COPY site/ /var/www/html/
COPY filebeat.yml /etc/filebeat/filebeat.yml
COPY supervisord.conf /etc/supervisor/conf.d/lab.conf
RUN chmod 644 /etc/filebeat/filebeat.yml && chown root:root /etc/filebeat/filebeat.yml

EXPOSE 80 22
CMD ["/usr/bin/supervisord", "-n", "-c", "/etc/supervisor/supervisord.conf"]
