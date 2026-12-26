#!/usr/bin/env bash
# Installation (ou mise à jour) de ntfy sur le VPS Hermès, EN TANT QUE flo, dans Docker. cf. _docs/vps-hermes.md#ntfy
# Le VPS n'a pas le dépôt : copier ce fichier dans /tmp/ntfy-setup.sh et server.yml dans /tmp/ntfy-server.yml,
# puis « bash /tmp/ntfy-setup.sh /tmp/ntfy-server.yml ». Relancer le même script pour une mise à jour d'image ou
# un changement de server.yml : secrets.env est gardé (ajouter --secrets pour le refaire).
# N'expose rien sur Internet : ntfy écoute sur 127.0.0.1:2586 ; le nom public passe par le tunnel VPS-Hermes.
set -euo pipefail
IMAGE="binwiederhier/ntfy:v2.38.4@sha256:921f9adcb8687d2e72904519b572f7dafdcba51fc37984d0df5466c88ec15559"
KUMA_CONTAINER="${KUMA_CONTAINER:-uptime-kuma}"
CONF="${1:?usage : bash ntfy-setup.sh /chemin/vers/server.yml [--secrets]}"
[ "$(id -un)" = flo ] || { echo "À lancer en tant que flo, pas root"; exit 1; }
docker info >/dev/null 2>&1 || { echo "flo ne peut pas utiliser docker : arrête-toi et dis-le-moi"; exit 1; }
grep -q '^auth-default-access: "deny-all"' "$CONF" || { echo "$CONF ne ressemble pas au server.yml du dépôt"; exit 1; }
D=~/ntfy
install -dm700 "$D" "$D/etc" "$D/data"
install -m600 "$CONF" "$D/etc/server.yml"

ask() { local v; read -rsp "$1 : " v </dev/tty; echo >&2; [ -n "$v" ] || { echo "valeur vide" >&2; exit 1; }; printf '%s' "$v"; }
token_ok() { [[ "$1" =~ ^tk_[a-z0-9]{29}$ ]] || { echo "jeton invalide (tk_ + 29 caractères)" >&2; exit 1; }; }

if [ ! -s "$D/secrets.env" ] || [ "${2:-}" = --secrets ]; then
  read -rp "Nom du compte admin (celui de ton téléphone) : " ADMIN </dev/tty
  [[ "$ADMIN" =~ ^[a-zA-Z0-9_-]+$ ]] || { echo "nom invalide"; exit 1; }
  P=$(ask "Mot de passe de $ADMIN (1Password)")
  # hachage bcrypt par ntfy lui-même ; le mot de passe passe par l'entrée standard, jamais en argument
  H=$(printf '%s\n%s\n' "$P" "$P" | docker run --rm -i "$IMAGE" user hash 2>/dev/null | grep -o '\$2[aby]\$[^[:space:]]*' | tail -1)
  unset P
  case "$H" in '$2'*) ;; *) echo "hachage raté"; exit 1 ;; esac
  # Comptes techniques : mot de passe aléatoire jamais utilisé (ils ne se servent que de leur jeton)
  rnd() { docker run --rm -i "$IMAGE" user hash < <(x=$(head -c 24 /dev/urandom | base64); printf '%s\n%s\n' "$x" "$x") 2>/dev/null | grep -o '\$2[aby]\$[^[:space:]]*' | tail -1; }
  # Jetons repris tels quels : Grafana et la sauvegarde n'ont rien à changer
  TG=$(ask "Jeton Grafana (1Password k8s-home/grafana-admin, champ ntfy-token)"); token_ok "$TG"
  TS=$(ask "Jeton sauvegarde (NTFY_TOKEN de /etc/harkesh-backup/env sur harkesh)"); token_ok "$TS"
  USERS="$ADMIN:$H:admin,grafana:$(rnd):user,sauvegarde:$(rnd):user"
  TOKENS="grafana:$TG:Grafana harkesh,sauvegarde:$TS:Script de sauvegarde"
  # Applis réglées dans leur interface : jeton neuf chacune, affiché UNE fois (à ranger dans 1Password
  # « ntfy – <compte> » puis à coller dans l'appli : serveur https://ntfy.mydomain2.fr, champ jeton d'accès)
  echo "Jetons neufs (compte → sujet : jeton) :"
  for pair in kuma:uptime radarr:radarr sonarr:sonarr prowlarr:prowlarr seerr:Seer; do
    u=${pair%%:*}; t=${pair#*:}
    tk=$(docker run --rm "$IMAGE" token generate 2>/dev/null | grep -o 'tk_[a-z0-9]*' | head -1); token_ok "$tk"
    USERS="$USERS,$u:$(rnd):user"; TOKENS="$TOKENS,$u:$tk:$u"
    echo "  $u → $t : $tk"
  done
  # docker --env-file : valeurs prises telles quelles (ni guillemets ni interpolation de $)
  umask 077
  printf 'NTFY_AUTH_USERS=%s\nNTFY_AUTH_TOKENS=%s\n' "$USERS" "$TOKENS" > "$D/secrets.env"
  unset TG TS H USERS TOKENS tk
fi
grep -c '\$2' "$D/secrets.env" >/dev/null || { echo "secrets.env incomplet"; exit 1; }

docker network inspect notifs >/dev/null 2>&1 || docker network create notifs >/dev/null
docker pull -q "$IMAGE" >/dev/null
docker rm -f ntfy >/dev/null 2>&1 || true
docker run -d --name ntfy --restart unless-stopped \
  --network notifs -p 127.0.0.1:2586:2586 \
  --user "$(id -u):$(id -g)" --read-only --tmpfs /tmp \
  --cap-drop ALL --security-opt no-new-privileges \
  --memory 256m --cpus 0.5 \
  --env-file "$D/secrets.env" -e TZ=Europe/Paris \
  -v "$D/etc:/etc/ntfy:ro" -v "$D/data:/var/lib/ntfy" \
  "$IMAGE" serve >/dev/null
# Uptime Kuma publie alors sur http://ntfy:2586 (sujet uptime) sans passer par Internet ni Cloudflare
if docker inspect "$KUMA_CONTAINER" >/dev/null 2>&1; then
  docker network connect notifs "$KUMA_CONTAINER" 2>/dev/null || true
else
  echo "Conteneur $KUMA_CONTAINER introuvable : Kuma devra publier sur https://ntfy.mydomain2.fr"
fi
for i in $(seq 1 20); do curl -fsS -m 2 http://127.0.0.1:2586/v1/health >/dev/null 2>&1 && break; sleep 1; done
echo "Santé : $(curl -fsS -m 5 http://127.0.0.1:2586/v1/health || echo 'KO, voir docker logs ntfy')"
ANON=$(curl -s -o /dev/null -w '%{http_code}' -m 5 'http://127.0.0.1:2586/grafana/json?poll=1')
echo "Lecture anonyme du sujet grafana : $ANON (403 attendu)"
echo "Comptes et droits (aucun jeton affiché) :"
docker exec ntfy ntfy access
