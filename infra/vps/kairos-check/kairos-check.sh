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
