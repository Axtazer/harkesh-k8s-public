#!/usr/bin/env bash
# Installation de node_exporter sur le VPS Hermès, EN TANT QUE flo (unité systemd --user). cf. _docs/vps-hermes.md
# Le VPS n'a pas le dépôt : coller ce fichier dans /tmp/ne-setup.sh puis « bash /tmp/ne-setup.sh ».
set -euo pipefail
[ "$(id -un)" = flo ] || { echo "À lancer en tant que flo, pas root"; exit 1; }
# après « su - flo », systemctl --user ne trouve pas la session sans ces deux variables
export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
export DBUS_SESSION_BUS_ADDRESS="${DBUS_SESSION_BUS_ADDRESS:-unix:path=$XDG_RUNTIME_DIR/bus}"
[ -S "$XDG_RUNTIME_DIR/bus" ] || { echo "Pas de session systemd --user pour flo (linger ?)"; exit 1; }
docker info >/dev/null 2>&1 || { echo "flo ne peut pas utiliser docker : arrête-toi et dis-le-moi"; exit 1; }
V=$(curl -fsS https://api.github.com/repos/prometheus/node_exporter/releases/latest | sed -n 's/.*"tag_name": "v\([^"]*\)".*/\1/p')
[ -n "$V" ]
T=$(mktemp -d); cd "$T"
curl -fsSLO "https://github.com/prometheus/node_exporter/releases/download/v$V/node_exporter-$V.linux-amd64.tar.gz"
curl -fsSLO "https://github.com/prometheus/node_exporter/releases/download/v$V/sha256sums.txt"
grep " node_exporter-$V.linux-amd64.tar.gz\$" sha256sums.txt | sha256sum -c -
tar xzf "node_exporter-$V.linux-amd64.tar.gz"
install -Dm755 "node_exporter-$V.linux-amd64/node_exporter" ~/.local/bin/node_exporter
read -rsp "Mot de passe (1Password k8s-home/vps-node-exporter, champ password) : " P </dev/tty; echo
[ -n "$P" ] || { echo "mot de passe vide"; exit 1; }
H=$(printf '%s\n' "$P" | docker run --rm -i httpd:2.4-alpine@sha256:5f1037c652aeef1cba075073b478cccb3427c3926acf939f838f3eba33425b34 htpasswd -niBC 12 vmagent | cut -d: -f2-)
case "$H" in '$2y$'*) ;; *) echo "hachage raté"; exit 1 ;; esac
install -dm700 ~/.config/node-exporter
(umask 077; printf 'basic_auth_users:\n  vmagent: %s\n' "$H" > ~/.config/node-exporter/web.yml)
mkdir -p ~/.config/systemd/user
cat > ~/.config/systemd/user/node-exporter.service <<'UNIT'
[Unit]
Description=node_exporter (métriques du VPS pour harkesh)
After=network-online.target

[Service]
ExecStart=%h/.local/bin/node_exporter --web.listen-address=127.0.0.1:9100 --web.config.file=%h/.config/node-exporter/web.yml --collector.systemd --no-collector.wifi --no-collector.infiniband --no-collector.nfs --no-collector.nfsd
Restart=on-failure
NoNewPrivileges=yes

[Install]
WantedBy=default.target
UNIT
systemctl --user daemon-reload
systemctl --user enable --now node-exporter
sleep 3
SANS=$(curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:9100/metrics)
# en-tête lu sur l'entrée standard : le mot de passe ne passe ni en argument ni par une invite de curl
AVEC=$(printf 'Authorization: Basic %s\n' "$(printf 'vmagent:%s' "$P" | base64 -w0)" | curl -s -o /dev/null -w '%{http_code}' -H @- http://127.0.0.1:9100/metrics)
unset P
cd /; rm -rf "$T"
echo "Sans mot de passe : $SANS (401 attendu). Avec : $AVEC (200 attendu)."
