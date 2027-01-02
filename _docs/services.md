[← Sommaire](README.md)


# Services

Tous les accès externes passent par le **Cloudflare Tunnel** — aucun port exposé sur le routeur.
`Accès interne K8s` = adresse joignable depuis un autre pod du cluster (`<service>.<namespace>.svc.cluster.local:<port>`).
Les versions déployées sont celles des manifests (tag + digest maintenus par Renovate) — pas de colonne
version ici : maintenue à la main, elle était systématiquement en retard sur les manifests.

| Service | Namespace | Accès externe | Accès interne K8s | Notes |
|---|---|---|---|---|
| Alchimie & Créatures | `alchimie-creatures` | `https://alchimie.mydomain2.fr` | `http://alchimie-creatures.alchimie-creatures.svc.cluster.local:80` | Jeu statique, aucune donnée serveur |
| mydomain2.fr | `axtazer-me` | `https://mydomain2.fr` | `http://axtazer-me.axtazer-me.svc.cluster.local:80` | |
| Shlink (raccourcisseur) | `shlink` | `https://go.mydomain2.fr` | `http://shlink.shlink.svc.cluster.local:80` | |
| Shlink Web Client | `shlink` | `https://shlink.mydomain2.fr` | `http://shlink-web.shlink.svc.cluster.local:80` | |
| PostgreSQL (shlink) | `shlink` | interne uniquement | `http://postgres.shlink.svc.cluster.local:5432` | |
| Flo-pro | `flo-pro` | `https://mydomain.fr` | `http://flo-pro.flo-pro.svc.cluster.local:80` | |
| Dev Flo-pro | `flo-pro` | `https://dev-pro.mydomain.fr` | `http://dev-flo-pro.flo-pro.svc.cluster.local:81` | |
| study.mydomain.fr | `study-castaldo` | `https://study.mydomain.fr` | `http://study-castaldo.study-castaldo.svc.cluster.local:80` | Docs de cours BTS SIO, site statique sans état ni egress |
| Croissanté (french-breakfast) | `french-breakfast` | `https://croissante.dev` | `http://french-breakfast.french-breakfast.svc.cluster.local:80` | Sans état, aucun secret, image GHCR publique (pas de `ghcr-secret`) |
| ArgoCD | `argocd` | `https://argocd.mydomain.fr` | — | |
| Grafana | `monitoring` | `https://grafana.mydomain.fr` | — | config via Helm values victoria-metrics-k8s-stack ; dashboards : [Monitoring](monitoring.md) |
| Pelican Panel | `pelican` | `https://panel.mydomain2.fr` | `http://pelican-panel-svc.pelican.svc.cluster.local:80` | |
| Wings | `wings` | `https://node01.mydomain2.fr` | `http://wings-svc.wings.svc.cluster.local:8443` | |
| Nextcloud | `nextcloud` | `https://nas.mydomain.fr` | `http://nextcloud.nextcloud.svc.cluster.local:80` | |
| MariaDB (nextcloud) | `nextcloud` | interne uniquement | `http://mariadb.nextcloud.svc.cluster.local:3306` | |
| Redis (nextcloud) | `nextcloud` | interne uniquement | `http://redis.nextcloud.svc.cluster.local:6379` | |
| Jellyfin | `media` | `https://stream.mydomain2.fr` | `http://jellyfin.media.svc.cluster.local:8096` | Proxies connus : `10.0.0.0/8` |
| Prowlarr | `media` | `https://prowlarr.mydomain2.fr` | `http://prowlarr.media.svc.cluster.local:9696` | |
| Radarr | `media` | `https://radarr.mydomain2.fr` | `http://radarr.media.svc.cluster.local:7878` | |
| Sonarr | `media` | `https://sonarr.mydomain2.fr` | `http://sonarr.media.svc.cluster.local:8989` | |
| qBittorrent + Gluetun | `media` | `https://qbit.mydomain2.fr` | `http://qbittorrent.media.svc.cluster.local:8080` | VPN Mullvad WireGuard en sidecar |
| Seerr | `media` | `https://jellyseerr.mydomain2.fr` | `http://jellyseerr.media.svc.cluster.local:5055` | Fork Jellyseerr |
| Maintainerr | `media` | `https://maintainerr.mydomain2.fr` | `http://maintainerr.media.svc.cluster.local:6246` | Vu / plus regardé, nettoyage via Sonarr/Radarr/Seerr ; pas de login intégré → Cloudflare Access ; cf. [media stack](apps/media-stack.md#maintainerr) |
| n8n | `n8n` | `https://n8n.mydomain.fr` | `http://n8n.n8n.svc.cluster.local:5678` | |
| PostgreSQL (n8n) | `n8n` | interne uniquement | `http://postgres.n8n.svc.cluster.local:5432` | |
| Axtazia Bot | `bots` | `https://axtazia.mydomain2.fr/webhook/twitch` | `http://axtazia-bot.bots.svc.cluster.local:3000` | Webhook Twitch EventSub sur port 3000 |
| Authentik SSO | `authentik` | `https://auth.mydomain2.fr` | `http://authentik-server.authentik.svc.cluster.local:9000` | Provider SSO OIDC pour les autres apps |
| PostgreSQL (authentik) | `authentik` | interne uniquement | `http://postgresql.authentik.svc.cluster.local:5432` | |
| **[archivé 2026-12-24]** ntfy (déplacé sur le VPS Hermès, cf. [VPS Hermès](vps-hermes.md#ntfy)) | `ntfy` | `https://ntfy.mydomain2.fr` (tunnel `VPS-Hermes`) | — | Manifests dans `_archived/ntfy/` ; namespace et PV gardés sur harkesh (retour arrière) |
| Panel des comptes | `comptes` | `https://root.mydomain2.fr` | `http://comptes-web.comptes.svc.cluster.local:8080` | Gestion des comptes authentik et de leurs accès dans Jellyfin, Jellyseerr, Nextcloud, Pelican ; Cloudflare Access + authentik `cf-admin` ; cf. [comptes](apps/comptes.md) |
| MCP Kubernetes (Claude) | `mcp` | privé (portail `mcp.mydomain2.fr`) | `http://kubernetes-mcp.mcp.svc.cluster.local:8080` | Lecture seule du cluster pour les connecteurs claude.ai, sans Secrets ; Cloudflare Access (OAuth géré) ; cf. [MCP](apps/mcp.md) |
| MCP métriques (Claude) | `mcp` | privé (portail `mcp.mydomain2.fr`) | `http://victoriametrics-mcp.mcp.svc.cluster.local:8080` | Requêtes MetricsQL sur vmsingle ; cf. [MCP](apps/mcp.md) |
| MCP logs (Claude) | `mcp` | privé (portail `mcp.mydomain2.fr`) | `http://victorialogs-mcp.mcp.svc.cluster.local:8081` | Requêtes LogsQL sur VictoriaLogs ; cf. [MCP](apps/mcp.md) |
| **[archivé 2026-12-23]** Photo de profil (« Ma photo », remplacée par le formulaire authentik, cf. [comptes](apps/comptes.md#photo-de-profil)) | `comptes` | `https://photo.mydomain2.fr` | `http://comptes-photos.comptes.svc.cluster.local:8082` | Photo unique gardée dans authentik, reprise par Jellyfin, Jellyseerr, Nextcloud, Pelican ; ouverte à tout compte authentik (pas d'Access) ; cf. [comptes](apps/comptes.md#photo-de-profil) |
| **[archivé 2026-12-22]** Panel admin (root) | — | — (adresse reprise par le panel des comptes) | — | Manifests dans `_archived/root-panel/` ; liens repris dans la page Services du panel des comptes ; dépôt `Axtazer/root-panel` conservé |
| cloudflare-tunnel-ingress-controller | `cloudflare-tunnel-ingress-controller` | — | — | Gère routes Cloudflare via Ingress K8s |
| **[archivé 2026-06-27]** AlterTrack | — | `https://altertrack.mydomain.fr` | — | Manifests dans `_archived/altertrack/` |
| **[archivé 2026-06-27]** PageBleue | — | `https://pagebleue.mydomain.fr` | — | Manifests dans `_archived/etudes/` |
| **[archivé 2026-07-05]** BetterStack collector | — | — | — | Manifests dans `_archived/betterstack-collector/` |
| **[archivé 2026-10-11]** media-share | — | — | — | Manifests et doc dans `_archived/media-share/` |
| **[supprimé 2026-12-15]** Kali Linux ×3 (VM KubeVirt) + KubeVirt | — | — | — | Archivé le 2026-11-16, puis retiré du dépôt le 2026-12-15 (manifests récupérables dans l'historique git) ; plus d'application Access, de politique ni de DNS |
| **[archivé 2026-12-15]** Matrix (Synapse, PostgreSQL, well-known, Draupnir, Maubot) + LiveKit / lk-jwt-service (Element Call) | — | `https://matrix.mydomain2.fr`, `https://maubot.mydomain2.fr`, `wss://livekit.mydomain2.fr`, `https://livekit-jwt.mydomain2.fr` | — | Manifests dans `_archived/matrix/` et `_archived/livekit/` (README : sauvegarde finale, effacement des données, nettoyage hors dépôt) ; procédures dans `_docs/archives/` |
