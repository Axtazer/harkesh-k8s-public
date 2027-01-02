[← Sommaire](README.md)

# VPS Hermès : métriques, surveillance de Kairos, ntfy

Le VPS Hermès (Kairos, Radicale, Uptime Kuma, ntfy) est hors du cluster. Deux choses le relient à harkesh, sans aucun
port ouvert sur Internet : ses **métriques** remontent dans VictoriaMetrics par son tunnel Cloudflare, et
l'**état des services de Kairos** est poussé en local vers Uptime Kuma. Tout tourne en unités `systemd --user`
(linger actif), sans sudo. Fichiers : `infra/vps/`. Coût mesuré le 2026-12-22 : le VPS a 4,3 Go de RAM disponibles
sur 7,8 et 54 Go de disque libres ; node_exporter prend ~20 Mo de RAM, <1 % d'un cœur, ~1 Go/mois de trafic.

```
VPS : node_exporter 127.0.0.1:9100 (Basic Auth) ← cloudflared (tunnel VPS-Hermes) ← metrics-vps.mydomain2.fr
      (Access « metrics-vps » : jeton de service seulement) ← vmagent harkesh (job vps-hermes)
```

Côté harkesh : `monitoring/vps-hermes.yaml` (`OnePasswordItem` + `CiliumNetworkPolicy`) et le job `vps-hermes` dans
les valeurs de vmagent (`argocd/victoria-metrics-k8s-stack.yaml`). Les variables sont facultatives : si le Secret
`vps-node-exporter` ou l'un de ses 4 champs manque, vmagent démarre quand même et seule la cible `vps-hermes` échoue.
Les valeurs sont lues au démarrage du conteneur : si le Secret arrive après vmagent (délai de l'opérateur 1Password au
premier déploiement) ou change, relancer vmagent : `kubectl -n monitoring rollout restart deploy/vmagent-victoria-metrics-k8s-stack`.

## Mise en place des métriques

1. **Cloudflare, jeton de service** : Zero Trust > Access > Service Auth > créer `vmagent-harkesh` (durée 1 an).
   Copier l'ID et le secret (affiché une seule fois) dans l'étape 2.
2. **1Password** : item `k8s-home/vps-node-exporter`, champs `username` (`vmagent`), `password` (long, aléatoire),
   `cf-access-client-id`, `cf-access-client-secret`.
3. **VPS**, en tant que **flo** (`ssh flo@…` ou `su - flo` : le script règle lui-même `XDG_RUNTIME_DIR`) (pas root : ce sont des unités `systemd --user`). Le VPS n'a pas le dépôt : copier le
   contenu de `infra/vps/node-exporter/install.sh` dans `/tmp/ne-setup.sh`, puis `bash /tmp/ne-setup.sh; rm -f /tmp/ne-setup.sh`.
   Le script s'arrête à la première erreur, vérifie que flo peut utiliser Docker (hachage bcrypt par l'image `httpd`
   épinglée), demande le mot de passe sans l'afficher, écrit l'unité, la démarre, puis affiche le résultat des deux
   tests : **401** sans mot de passe, **200** avec.
   Si le script a été lancé en root par erreur : `rm -f /root/.local/bin/node_exporter && rm -rf /root/.config/node-exporter`.

4. **Cloudflare, nom et Access** (à reporter dans [cloudflare.md](cloudflare.md)) : sur le tunnel `VPS-Hermes`, nom
   public `metrics-vps.mydomain2.fr` → `http://127.0.0.1:9100`. Puis application Access `metrics-vps` sur ce nom, avec
   une seule politique **Service Auth** qui inclut le jeton `vmagent-harkesh`. Sans le jeton : page Access, rien d'autre.
5. **Contrôle** : la cible `vps-hermes` doit être `up` dans vmagent (`/targets`), et la page Supervision du panel
   affiche le VPS.
   Vérifier aussi que `/config` de vmagent (port 8429) montre `%{VPS_…}` et non les valeurs, et que seuls vmsingle et
   Grafana joignent ce port (NetworkPolicy de `monitoring/`).

## Surveillance de Kairos (Uptime Kuma, sondes Push)

`kairos-check.sh` tourne toutes les 2 minutes et envoie l'état de chaque service à sa sonde **Push** d'Uptime Kuma,
sur `127.0.0.1:3002` (même VPS, rien ne sort). Un service arrêté passe sa sonde en panne ; un VPS arrêté aussi, faute
de signal. Pour un service lancé par un timer (`kairos-cours`, `kairos-devoirs-push`), « up » = timer actif **et**
dernier passage réussi. Les alertes partent par les notifications déjà configurées dans Kuma.

1. **Uptime Kuma** : une sonde *Push* par ligne de `kairos-check/push.env.example` (intervalle 300 s), groupe
   « Kairos ». La publier sur la page de statut pour la voir dans le panel. Le jeton est la fin de `/api/push/…`.
2. **VPS**, en tant que **flo** : copier `infra/vps/kairos-check/install.sh` dans `/tmp/kc-setup.sh`, puis
   `bash /tmp/kc-setup.sh; rm -f /tmp/kc-setup.sh`. Il installe le script et ses unités, demande le jeton de chaque
   sonde, puis lance un premier passage. `install.sh` reprend `kairos-check.sh` et ses unités : les modifier ensemble.

Les tâches planifiées de Hermès (`~/.hermes/cron/jobs.json`) ne sont pas couvertes. Pour en suivre une, ajouter à la
fin de son script un `curl -fsS -m 10 "http://127.0.0.1:3002/api/push/<jeton>?status=up&msg=OK"` vers une sonde dédiée.

## Sondes HTTP manquantes (pastilles du panel)

Le panel colore une tuile de la page Services quand une sonde publiée sur la page de statut porte le même nom. Sans
sonde : rond vide « pas surveillé ». Les admins derrière Access répondent toujours 200 (page de connexion Access) :
une sonde HTTP n'y vérifie que Cloudflare. Mieux vaut une sonde sur un chemin public de santé quand il existe :

| Sonde (nom) | URL | Remarque |
|---|---|---|
| Authentik | `https://auth.mydomain2.fr/-/health/live/` | public |
| Grafana | `https://grafana.mydomain.fr/api/health` | derrière Access → sonde *mot-clé* inutile ; garder en HTTP simple |
| ArgoCD | `https://argocd.mydomain.fr/healthz` | idem (Access) |
| n8n | `https://n8n.mydomain.fr/healthz` | idem (Access) |
| Radarr, Sonarr, Prowlarr, qBittorrent | leurs URL `*.mydomain2.fr` | idem (Access) |

## ntfy

ntfy (notifications push) tourne sur le VPS depuis le 2026-12, dans Docker, à côté d'Uptime Kuma : les alertes
de Kuma partent même si harkesh tombe. Adresse inchangée, `https://ntfy.mydomain2.fr` (nom public du tunnel
`VPS-Hermes` → `http://127.0.0.1:2586`) : le téléphone et les expéditeurs n'ont rien à changer. Fichiers :
`infra/vps/ntfy/` (`server.yml`, `install.sh`). Les anciens manifests sont dans `_archived/ntfy/` ; le namespace et
le volume restent sur harkesh pour un retour arrière.

| Compte | Rôle | Droits (déclarés dans `server.yml`) | Jeton |
|---|---|---|---|
| (le tien) | admin | lit et écrit partout (téléphone) | — |
| `grafana` | user | écriture seule sur `grafana` | 1Password `k8s-home/grafana-admin`, champ `ntfy-token` |
| `sauvegarde` | user | écriture seule sur `harkesh-backup` | `/etc/harkesh-backup/env` sur harkesh (`NTFY_TOKEN`) |
| `kuma` | user | écriture seule sur `uptime` | 1Password « ntfy – kuma » ; dans Kuma, serveur `http://ntfy:2586` |
| `radarr`, `sonarr`, `prowlarr` | user | écriture seule sur le sujet du même nom | 1Password « ntfy – <compte> » ; dans l'appli : Paramètres → Connect → ntfy, serveur `https://ntfy.mydomain2.fr`, jeton d'accès |
| `seerr` | user | écriture seule sur `Seer` (majuscule) | 1Password « ntfy – seerr » ; dans Jellyseerr : Paramètres → Notifications → ntfy |
| `hetrixtools` | user | écriture seule sur `uptime` | réglé chez HetrixTools (supervision externe de secours) |

- Bascule du 2026-12-24 : le compte `flo` (téléphone) a été repris avec son mot de passe haché, et chaque
  expéditeur a gardé le jeton qu'il avait déjà (libellés de l'ancienne base : grafana, harkesh-backup, Uptime,
  Radarr, sonarr, Prowlarr, JellySeer, hetrixtools), mais rattaché à son propre compte en écriture seule au lieu du
  compte admin : aucune appli n'a eu à changer de réglage. `install.sh` ne fait de jetons neufs que pour une
  installation sans `secrets.env` existant. Jeton sans libellé de l'ancienne base (inutilisé depuis le 12/10) : abandonné.
- Anonyme : rien (`deny-all`, pas d'inscription). Les droits sont recréés à chaque démarrage à partir de
  `server.yml` : un `ntfy access` fait à la main disparaît au redémarrage, il faut l'écrire dans le fichier.
- Comptes et jetons (secrets) : `~/ntfy/secrets.env` (600), variables `NTFY_AUTH_USERS` / `NTFY_AUTH_TOKENS`,
  écrites par `install.sh` (mot de passe haché par ntfy, jetons Grafana et sauvegarde recopiés, jetons neufs pour Kuma,
  Radarr, Sonarr, Prowlarr et Jellyseerr, affichés une fois). Noms de sujets = abonnements existants du téléphone.
- Notifications instantanées sur iPhone : `upstream-base-url: https://ntfy.sh` (relais APNs, ne reçoit qu'un
  identifiant haché du sujet).
- Kuma publie par le réseau Docker `notifs` (`http://ntfy:2586`), sans passer par Internet.
- Priorités : 5 = agir tout de suite, 3 = dans la journée, 2 = résolu. Grafana les pose selon `severity` ;
  le script de sauvegarde envoie en 5.
- `ntfy.mydomain2.fr` est exclu du `Geo Block` d'mydomain2.fr (cf. [Cloudflare](cloudflare.md)) : l'appli reçoit aussi
  à l'étranger. La protection reste le compte.
- Si le VPS ou ntfy tombe, Grafana prévient par **mail** (cf. [Monitoring](monitoring.md)).
- Mise à jour : Renovate ouvre une PR sur `install.sh` (pas d'automerge) ; après merge, relancer le script.

**Installation / mise à jour**, en tant que **flo** : copier `infra/vps/ntfy/install.sh` dans `/tmp/ntfy-setup.sh`
et `server.yml` dans `/tmp/ntfy-server.yml`, puis `bash /tmp/ntfy-setup.sh /tmp/ntfy-server.yml; rm -f /tmp/ntfy-*`.
Le script demande les secrets la première fois seulement (`--secrets` en 2ᵉ argument pour les refaire), démarre
le conteneur, puis affiche la santé, le refus de lecture anonyme (403) et la liste des droits (sans jeton).

**Retour sur harkesh** : revert de la PR qui a archivé `ntfy/` (ArgoCD recrée ntfy avec son ancien volume,
comptes compris), retirer le nom public `ntfy.mydomain2.fr` du tunnel `VPS-Hermes` (le contrôleur du cluster
recrée le sien), `docker stop ntfy` sur le VPS, remettre l'URL interne dans `monitoring/grafana-alerting.yaml`.

## Serveurs MCP caldav (planning, rappels de cours)

Deux conteneurs Docker (utilisateur flo, `--network host`, `--restart unless-stopped`, `--env-file`) :
`caldav-mcp` (`~/caldav-mcp/.env`, port 3010) et `caldav-mcp-cours` (`~/caldav-mcp-cours/.env`, port 3012, lecture seule).
Ils n'ont pas d'adresse publique : ils écoutent sur `10.255.0.1` (`MCP_HOST`), une interface dummy `mcp0` créée par
`/etc/systemd/system/mcp0.service`, et le portail MCP Cloudflare les joint par le réseau privé du tunnel VPS-Hermes
(`mcp-cal` / `mcp-cours.hermes.internal` dans `/etc/hosts`). Le `.env` n'est relu qu'à la création du conteneur :
après une modification, le recréer (`docker run` avec les mêmes options). cf. [MCP](apps/mcp.md)
