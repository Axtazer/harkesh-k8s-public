# Matrix (archivé 2026-12-15)

Synapse + PostgreSQL + well-known, bots Draupnir et Maubot (namespace `matrix`), et LiveKit +
lk-jwt-service pour Element Call (namespace `livekit`, manifests dans [`../livekit/`](../livekit/)).
Retirés du cluster le 2026-12-15 : plus d'usage. Anciennes procédures :
[`_docs/archives/matrix.md`](../../_docs/archives/matrix.md), [`_docs/archives/livekit.md`](../../_docs/archives/livekit.md).

## Ce que fait l'archivage (merge de la PR)

ArgoCD supprime les Applications `matrix` et `livekit` : Deployments, Services, ConfigMaps,
NetworkPolicies, OnePasswordItems (le Secret K8s, **pas** l'item 1Password) et Ingress.
Le controller du tunnel retire alors seul les routes et les CNAME/TXT `_ctic_managed` de
`matrix`, `maubot`, `livekit` et `livekit-jwt.mydomain2.fr`.

**Gardés** (annotation `Prune=false,Delete=false`) : namespace `matrix`, PV/PVC et données sur
disque. Le namespace `livekit` n'a pas de données et part en entier.

## Avant le merge : sauvegarde finale (sur harkesh, en root)

Le pod postgres disparaît au merge : faire le dump avant. Le tag `matrix-final` n'est pas touché
par la rotation (`forget --tag nightly`) : ce snapshot reste tant qu'on ne l'efface pas.

```bash
set -a; . /etc/harkesh-backup/env; set +a; export KUBECONFIG=/etc/kubernetes/admin.conf
kubectl -n matrix exec deploy/postgres -- sh -c 'pg_dump -U "$POSTGRES_USER" -d "$POSTGRES_DB" --no-owner' > /var/backups/harkesh/matrix-final.sql && ls -lh /var/backups/harkesh/matrix-final.sql
restic backup --tag matrix-final -o sftp.connections=10 /var/backups/harkesh/matrix-final.sql /srv/appdata/matrix --exclude /srv/appdata/matrix/postgres
restic snapshots --tag matrix-final
```

Optionnel : exporter ses salons/clés depuis Element (Paramètres → Sécurité → Exporter les clés
de salon) si l'historique chiffré doit rester lisible.

## Après le merge : effacer les données (irréversible)

```bash
kubectl delete ns matrix   # supprime les PVC (hostPath : les fichiers restent)
kubectl delete pv matrix-postgres-data-pv matrix-synapse-data-pv draupnir-data-pv maubot-data-pv
rm -rf /srv/appdata/matrix /var/backups/harkesh/matrix.sql /var/backups/harkesh/matrix-final.sql
```

## Hors dépôt (à faire à la main)

- 1Password, vault `k8s-home` : items `matrix`, `draupnir`, `maubot`, `livekit` (archiver).
- Cloudflare : application Access `maubot` ; règle de cache mydomain2.fr « Pas de cache — Jellyfin et
  Matrix » → ne garder que `stream.mydomain2.fr` ; vérifier que les 4 CNAME ont bien disparu.
- VPS relais `203.0.113.10` : peer `# pod livekit` de `/etc/wireguard/wg0.conf`, DNAT/forward
  7881/tcp + 7882/udp dans `/etc/ufw/before.rules` et ufw, ports personnalisés 7881/7882 du
  filtre anti-DDoS VexCloud. Garder `wg0` s'il sert à autre chose.
- `Axtazer/root-panel` : liens Matrix/Maubot dans `site/app.js`.
