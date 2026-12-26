#!/usr/bin/env bash
# Installation de kairos-check sur le VPS Hermès, EN TANT QUE flo (unités systemd --user). cf. _docs/vps-hermes.md
# Le VPS n'a pas le dépôt : coller ce fichier dans /tmp/kc-setup.sh puis « bash /tmp/kc-setup.sh ».
# Avant : créer dans Uptime Kuma une sonde Push par unité ci-dessous ; le script demande chaque jeton (fin de l'URL).
set -euo pipefail
[ "$(id -un)" = flo ] || { echo "À lancer en tant que flo, pas root"; exit 1; }
# après « su - flo », systemctl --user ne trouve pas la session sans ces deux variables
export XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
export DBUS_SESSION_BUS_ADDRESS="${DBUS_SESSION_BUS_ADDRESS:-unix:path=$XDG_RUNTIME_DIR/bus}"
[ -S "$XDG_RUNTIME_DIR/bus" ] || { echo "Pas de session systemd --user pour flo (linger ?)"; exit 1; }
mkdir -p ~/.local/bin ~/.config/systemd/user
install -dm700 ~/.config/kairos-check
cat > ~/.local/bin/kairos-check.sh <<'SCRIPT'
#!/usr/bin/env bash
# Surveillance de Kairos sur le VPS Hermès (cf. _docs/vps-hermes.md) : pour chaque unité systemd --user
# listée dans ~/.config/kairos-check/push.env (lignes « unité=jeton »), envoie son état à la sonde
# « Push » correspondante d'Uptime Kuma, en local (127.0.0.1:3002, rien ne sort sur Internet).
# Service actif (ou dernier passage réussi pour un service lancé par un timer) = up, sinon down.
# Une sonde qui ne reçoit plus rien passe aussi en panne côté Kuma : un VPS arrêté est donc vu.
set -u
CONF="${KAIROS_CHECK_CONF:-$HOME/.config/kairos-check/push.env}"
KUMA="${KUMA_URL:-http://127.0.0.1:3002}"
[ -r "$CONF" ] || { echo "kairos-check: $CONF illisible" >&2; exit 1; }

while IFS='=' read -r unit token; do
  case "$unit" in ''|\#*) continue ;; esac
  [[ "$token" =~ ^[A-Za-z0-9]{6,64}$ ]] || { echo "kairos-check: jeton invalide pour $unit" >&2; continue; }
  if [ "$(systemctl --user show "$unit" -p Type --value 2>/dev/null)" = "oneshot" ]; then
    # service lancé par un timer : timer actif ET dernier passage réussi
    result=$(systemctl --user show "$unit" -p Result --value 2>/dev/null)
    if ! systemctl --user is-active --quiet "${unit%.service}.timer"; then status=down; msg="timer arrêté"
    elif [ "$result" = "success" ]; then status=up; msg="dernier passage OK"
    else status=down; msg="dernier passage : ${result:-inconnu}"; fi
  elif systemctl --user is-active --quiet "$unit"; then
    status=up; msg="actif"
  else
    status=down; msg="$(systemctl --user is-active "$unit" 2>/dev/null || true)"
  fi
  curl -fsS -m 10 -o /dev/null -G "$KUMA/api/push/$token" \
    --data-urlencode "status=$status" --data-urlencode "msg=$msg" --data-urlencode "ping=" \
    || echo "kairos-check: envoi impossible pour $unit" >&2
done < "$CONF"
SCRIPT
chmod 755 ~/.local/bin/kairos-check.sh
cat > ~/.config/systemd/user/kairos-check.service <<'UNIT'
# cf. _docs/vps-hermes.md
[Unit]
Description=Kairos : état des services vers Uptime Kuma (sondes Push)

[Service]
Type=oneshot
ExecStart=%h/.local/bin/kairos-check.sh
UNIT
cat > ~/.config/systemd/user/kairos-check.timer <<'UNIT'
# cf. _docs/vps-hermes.md — toutes les 2 min ; les sondes Push de Kuma attendent un signal toutes les 5 min.
[Unit]
Description=Kairos : état des services vers Uptime Kuma

[Timer]
OnBootSec=1min
OnUnitActiveSec=2min

[Install]
WantedBy=timers.target
UNIT
CONF=~/.config/kairos-check/push.env
(umask 077; : > "$CONF.new")
for u in hermes-gateway.service hermes-call-web.service radicale.service kairos-tunnel.service kairos-cours.service kairos-devoirs-push.service; do
  read -rp "Jeton de la sonde Push pour $u (fin de …/api/push/<jeton>) : " t </dev/tty
  [[ "$t" =~ ^[A-Za-z0-9]{6,64}$ ]] || { echo "jeton invalide"; rm -f "$CONF.new"; exit 1; }
  printf '%s=%s\n' "$u" "$t" >> "$CONF.new"
done
mv "$CONF.new" "$CONF"
systemctl --user daemon-reload
systemctl --user enable --now kairos-check.timer
systemctl --user start kairos-check.service
journalctl --user -u kairos-check -n 10 --no-pager
echo "Fini : les sondes Kairos doivent passer au vert dans Uptime Kuma d'ici 2 minutes."
