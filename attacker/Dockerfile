# Poste de test (équivalent Kali minimal) — tests contrôlés, confinés au labo
FROM debian:bookworm-slim
RUN apt-get update \
 && apt-get install -y --no-install-recommends curl openssh-client sshpass smbclient iputils-ping netcat-openbsd ca-certificates \
 && rm -rf /var/lib/apt/lists/*
