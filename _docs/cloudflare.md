[← Sommaire](README.md)

# Cloudflare (zones, WAF, Access)

Configuration **hors dépôt** : tout ce qui suit vit dans le dashboard Cloudflare (compte « Axtazer », forfait
Free sur les 3 zones), pas dans les manifests. Cette page décrit l'état de référence pour pouvoir le
reconstruire ou comprendre un blocage. Le tunnel et ses routes, eux, sont gérés depuis le dépôt :
[Cloudflare Tunnel](cloudflare-tunnel.md).

État relevé le 2026-12-15 (troisième audit Cloudflare ; les précédents datent du 2026-10-21 et du 2026-11-16). Toute modification dans le dashboard doit être
reportée ici.

## Chemin d'une requête

```
Internet → Cloudflare (WAF → Access → cache) → tunnel HAR_K8S → cloudflared → Service K8s
                                             → tunnel VPS-Hermes → services du VPS
```

Aucun port entrant HTTP chez soi : le seul chemin est le tunnel. Exception hors Cloudflare : les ports
de jeu / SFTP (Pelican/Wings) exposés sur l'IP publique du domicile, via deux enregistrements **non proxifiés**
(`game.mydomain2.fr`, `sftp.mydomain2.fr` → IPv4 du domicile, à corriger à la main si elle change) et les `SRV`
`_minecraft._tcp.*` qui pointent dessus. Ces noms révèlent l'IP d'origine : c'est accepté, rien d'autre que les
ports de jeux (45000-45010) et le SFTP (42022) n'y répond ([pare-feu](hote.md#pare-feu-ufw)).

| Tunnel | Géré par | Services |
|---|---|---|
| `HAR_K8S` | `cloudflare-tunnel-ingress-controller` (Ingress du dépôt), 2 réplicas cloudflared | toutes les apps du cluster |
| `VPS-Hermes` | à la main, sur le VPS | `cal.mydomain2.fr`, `status.mydomain2.fr` (Uptime Kuma), `hermes-pc.mydomain.fr` |

Hors tunnel, servis par Cloudflare lui-même : `home.mydomain2.fr` (projet Pages `home-harkesh`, portail public
des liens joueurs/médias ; aussi joignable sur `home-harkesh.pages.dev`, sans WAF ni blocage géographique —
ne rien y mettre de privé) et `cdn.mydomain.fr` (bucket R2 `images-public`, domaine personnalisé en TLS 1.3
minimum, URL `r2.dev` désactivée).

## Réglages communs aux 3 zones

`mydomain2.fr`, `mydomain.fr`, `croissante.dev` sont alignées :

| Réglage | Valeur |
|---|---|
| SSL | Full (strict) |
| TLS minimum | 1.3 |
| HSTS | activé, `max-age` 1 an (`31536000`), `nosniff`, **sans** `includeSubDomains` ni `preload` (`status-backup` et `stats-readme` sont servis hors Cloudflare : vérifier leur HTTPS avant d'ajouter `includeSubDomains`) |
| 0-RTT | **off** (une requête 0-RTT peut être rejouée : formulaire de contact, webhooks) |
| Always Use HTTPS / Automatic HTTPS Rewrites | on |
| DNSSEC | actif (DS de `croissante.dev` publié chez le registrar, hors Cloudflare) |
| Rocket Loader | **off** (casse le JS d'ArgoCD, Grafana, n8n) |
| Hotlink protection | on |
| Bot Fight Mode | on (non contournable en Free : un `skip` de `http_request_sbfm` est sans effet) |
| Robots IA | entraînement IA **bloqué** (`ai_training: block`) sur les 3 zones, `robots.txt` géré par Cloudflare ; agents IA (`ai_user`, `ai_agents`) **non bloqués** sur les 3 zones (croissante.dev les bloquait jusqu'au 2026-12-17) |
| Search for Agents (bêta) | **on** sur les 3 zones depuis le 2026-12-17 : endpoint `/.well-known/search` (GET `?q=`) sur le domaine racine seulement, adossé à l'instance AI Search `search-for-agents-<ZONE_ID>` (namespace `default`, crawler `discover`, sans sous-domaines, resync 24 h). Robot `Cloudflare-AI-Search` = bot vérifié (détection `122933950`), il passe donc `Geo Block`. Quota gratuit : 1 000 requêtes/mois, 500 pages crawlées/jour ; au-delà, facturé (tarifs AI Search). Couper : `PATCH /zones/{id}/settings/search_for_agents` `{"value":"off"}` |
| Détection d'identifiants fuités | on + règle de rate limit `Leaked credential check` (5 req / 10 s par IP et colo) |
| Cache | niveau `aggressive`, Smart Tiered Cache on + règles « pas de cache » ci-dessous |

## WAF : règles personnalisées

Ordre d'évaluation de haut en bas ; un `skip` « ruleset current » saute **les règles personnalisées
suivantes**, dont le blocage géographique.

### Blocage géographique (les 3 zones)

```
block si : pays ∉ {BE, CA, FR, CH, AD, DE} et pas cf.client.bot
           et pas (hôte = domaine racine de la zone et chemin = /.well-known/search)
       ou (mydomain2.fr seulement) : hôte mcp-cal / mcp-cours et IP ∉ plages sortantes Anthropic
```

- Sur mydomain2.fr, le verrou MCP (`mcp-cal`, `mcp-cours` : seules les IP sortantes Anthropic `160.79.104.0/21`,
  `153.61.208.0/20` passent) est fusionné dans `Geo Block` depuis le 2026-12-15, pour garder une règle libre sur 5
  (plan Free) en cas d'urgence (bloquer un pays ou une ASN pendant une attaque). La règle `MCP-CAL/COURS | Anthropic
  passe` reste en tête : elle saute `Geo Block` pour Anthropic. Effet de bord accepté : l'IP du domicile (`$bbox`,
  règle `PASS`) atteint aussi les MCP, qui exigent toujours leur jeton.

- `cf.client.bot` = robots **vérifiés** par Cloudflare (Googlebot, Bingbot…) : nécessaire au référencement
  de `mydomain.fr` (flo-pro), `mydomain2.fr` et `croissante.dev`. Ne jamais remplacer par un test de
  User-Agent : un User-Agent se falsifie (c'était la faille principale de l'audit).
- Exception `/.well-known/search` (Search for Agents, 2026-12-17) : les agents IA qui interrogent l'endpoint
  appellent surtout depuis les US. Limitée à l'hôte racine et au chemin exact, et ajoutée **dans** `Geo Block`
  plutôt qu'en règle `skip`, pour garder la règle libre d'mydomain2.fr.
- Conséquence : depuis un autre pays, plus d'accès aux sites ni aux interfaces d'admin (le dashboard
  Cloudflare reste accessible pour corriger). Pour voyager : ajouter temporairement le pays dans **les 3
  règles** et dans le groupe Access des pays autorisés. `DE` a été ajouté ainsi le 2026-11-09 : à retirer
  des 3 règles et du groupe s'il n'est plus utile.

### Exceptions par zone

| Zone | Règle | Condition | Saute | Pourquoi |
|---|---|---|---|---|
| mydomain2.fr | `PASS \| Wings & Github & Shlink` | IP ∈ liste `$bbox` **ou** IP GitHub + chemin `/api/webhook` **ou** hôte `node01.mydomain2.fr` **ou** `go.mydomain2.fr/rest/v3/*` | règles perso suivantes, règles gérées, BIC | domicile ; webhooks GitHub ; Wings (le navigateur des joueurs et le panel s'y connectent) ; API Shlink (clé API exigée par Shlink) |
| mydomain2.fr | `Twitch Pass` | chemin `/webhook/twitch` et ASN 16509 (AWS) | règles gérées, rate limit, security level… | EventSub Twitch → bot Axtazia ; la signature Twitch est vérifiée par le bot (un POST non signé reçoit 403 du bot) |
| mydomain2.fr | (dans `Geo Block`) | hôte `axtazia.mydomain2.fr` + chemin `/webhook/twitch` exclus | — | Twitch appelle depuis les US |
| mydomain.fr | `PASS \| Github` | IP GitHub + chemin `/api/webhook` | règles perso suivantes, règles gérées | webhooks GitHub |

- **Liste `$bbox`** (compte, type IP) : l'IPv4 du domicile (Free) et son préfixe IPv6 `/64`. Contourne le
  blocage géographique et les règles gérées sur mydomain2.fr. **À mettre à jour si l'IP Free change** (ou
  après un changement de box/FAI : l'ancienne liste pointait encore sur des IP Bouygues réattribuées).
  IP actuelle : `curl -4 ifconfig.me` / `curl -6 ifconfig.me` depuis le domicile.
- **Webhooks n8n** (`n8n.mydomain.fr/webhook/*`) : publics côté Access, mais **soumis au blocage
  géographique**. Un service externe qui appelle depuis un autre pays sera bloqué : ajouter alors une
  exception WAF ciblée (chemin + ASN ou IP du service), sur le modèle de Twitch.

## Access (Zero Trust)

Fournisseur d'identité : **authentik** (OIDC, `auth.mydomain2.fr`, jamais derrière Access lui-même).
Sessions de 24 h.

### Politiques

| Politique | Décision | Règle | Applications |
|---|---|---|---|
| `Login` | allow | **include** e-mail du propriétaire **ou** groupe authentik `cf-admin` ; **require** connexion via authentik **et require** groupe « pays autorisés » (BE, CA, FR, CH, AD, DE) | toutes les apps d'admin (16) |
| `Public — webhooks n8n` | bypass | tout le monde | `n8n webhooks (public)` |
| `Hermes-PC-AccessToken` | service auth | jeton de service `Hermes-PC` | `hermes-pc` |

Les règles `include` se combinent en **OU** : un pays ou un groupe en `include` n'est pas une
restriction. Les restrictions vont en `require`.

### Applications

| Application | Domaine | Politique |
|---|---|---|
| argocd | `argocd.mydomain.fr` | Login |
| grafana | `grafana.mydomain.fr` | Login |
| n8n | `n8n.mydomain.fr` | Login |
| n8n webhooks (public) | `n8n.mydomain.fr/webhook/*` (`/webhook-test/*` retiré : URLs de test réservées à l'éditeur, derrière Access) | bypass |
| Dev Flo-pro | `dev-pro.mydomain.fr` | Login |
| root | `root.mydomain2.fr` | Login |
| shlink | `shlink.mydomain2.fr` (client web ; l'API `go.mydomain2.fr` n'est pas derrière Access) | Login |
| pelican admin | `panel.mydomain2.fr/admin` et `/admin/*` (le reste du panel reste public pour les joueurs) | Login |
| uptime-kuma admin | `status.mydomain2.fr` : `/dashboard*`, `/socket.io/*` (login et toute l'admin passent par le WebSocket), `/settings/*`, `/add`, `/manage-status-page`, `/maintenance/*`, `/setup` — la page de statut (`/`, `/api/status-page/*`) reste publique | Login |
| prowlarr / radarr / sonarr / qbit | `*.mydomain2.fr` | Login |
| hermes-pc | `hermes-pc.mydomain.fr` (VPS) | jeton de service |
| App Launcher, Warp Login App | `axtazer.cloudflareaccess.com` | Login |
| SSO App | SSO du dashboard Cloudflare | ne pas toucher (méthode de connexion au compte) |

**Volontairement sans Access** (authentification propre, clients non navigateur ou public) :
`mydomain2.fr`, `mydomain.fr`, `croissante.dev`, `go.mydomain2.fr` (redirections), `auth.mydomain2.fr`,
`stream.mydomain2.fr` (Jellyfin : applis TV/mobile), `jellyseerr.mydomain2.fr`, `nas.mydomain.fr`
(Nextcloud : clients de synchro),
`ntfy.mydomain2.fr` (auth ntfy), `panel.mydomain2.fr` (joueurs, login Pelican ; sauf `/admin`, derrière Access), `node01.mydomain2.fr` (Wings),
`axtazia.mydomain2.fr` (webhook Twitch).

Toutes les applications navigateur ont le cookie `CF_Authorization` en `HttpOnly` + `SameSite=Lax` + **binding
cookie** (un cookie volé ne se rejoue pas depuis un autre navigateur), l'IdP authentik imposé et la redirection
automatique vers authentik. Si une app casse après connexion (boucle de login, WebSocket refusé), désactiver
d'abord le binding cookie de cette app.

**Nouvelle interface d'admin exposée** → créer une application Access avec la politique `Login` dans la
même opération que l'Ingress.

## Cache et redirections

| Zone | Règle | Effet |
|---|---|---|
| mydomain2.fr | `No panel cache` | pas de cache sur `panel.mydomain2.fr` |
| mydomain2.fr | `Pas de cache — Jellyfin` | pas de cache sur `stream` (vidéo via le CDN interdite par les CGU) |
| mydomain.fr | `Pas de cache — Nextcloud` | pas de cache sur `nas.mydomain.fr` |
| mydomain.fr | `www → apex` | 301 `www.mydomain.fr` → `mydomain.fr` (chemin et paramètres conservés) |
| mydomain.fr | `HTTP/HTTPS Linkedin` | 302 `pro.mydomain.fr` → profil LinkedIn |
| croissante.dev | `www → apex` | 301 `www.croissante.dev` → `croissante.dev` |

`mydomain.fr` applique aussi la normalisation des URL vers l'origine (pas les deux autres zones) :
laissé tel quel, cela changerait les URL reçues par Nextcloud et flo-pro.

## Notifications Cloudflare

Par e-mail : santé des tunnels `HAR_K8S` + `VPS-Hermes`, attaque DDoS HTTP, plus les 3 notifications par
défaut (budget, analytics, image resizing). Les alertes de l'infra elle-même passent par Grafana → ntfy
([Monitoring](monitoring.md)).

## Vérifications

Depuis le domicile (IP dans `$bbox`) ou un réseau français :

```bash
for h in argocd.mydomain.fr grafana.mydomain.fr n8n.mydomain.fr dev-pro.mydomain.fr root.mydomain2.fr \
         prowlarr.mydomain2.fr radarr.mydomain2.fr sonarr.mydomain2.fr qbit.mydomain2.fr \
         shlink.mydomain2.fr; do
  printf "%-24s " $h; curl -s -o /dev/null -w '%{http_code} %{redirect_url}\n' https://$h/
done
```

Chaque ligne doit être un `302` vers `…cloudflareaccess.com/cdn-cgi/access/login/…`. Un `200` ou une
redirection vers la page de login de l'app = application Access manquante.

Depuis un pays hors liste (VPN), tout doit répondre `403`, y compris avec un faux User-Agent :

```bash
curl -s -o /dev/null -w '%{http_code}\n' -A 'Googlebot/2.1 (+http://www.google.com/bot.html)' https://mydomain2.fr/
```

Événements de sécurité : dashboard → zone → Security → Events (24 h en Free).

## Historique

- **2026-10-21 — audit Cloudflare** : suppression du contournement par User-Agent (Googlebot / Better
  Stack ouvraient le blocage géographique et les règles gérées), politique Access `Login` passée en
  e-mail + authentik + pays en `require`, Access ajouté sur Grafana et n8n, panel Pelican soumis au
  blocage géographique et aux règles gérées, liste `$bbox` corrigée (anciennes IP Bouygues), SSL Full
  (strict), HSTS, DNSSEC sur croissante.dev, alignement des 3 zones, Rocket Loader off, cache désactivé
  sur Jellyfin/Matrix/Nextcloud, redirections `www`, `fbx.mydomain.fr` supprimé, certificat d'origine
  `*.mydomain.fr` révoqué (inutile derrière les tunnels), notifications tunnels + DDoS, ménage des règles
  mortes.
- **2026-11-16 — second audit Cloudflare** : HSTS passé à 6 mois sur les 3 zones ; domaine R2 `cdn.mydomain.fr`
  passé de TLS 1.0 à 1.3 minimum (le réglage par hôte de R2 primait sur le TLS 1.3 de la zone) ; cookie Access
  `HttpOnly` sur root, maubot, argocd, qbit, prowlarr, sonarr, radarr, Dev Flo-pro, et IdP authentik +
  redirection automatique sur qbit, maubot, prowlarr ; entraînement IA bloqué sur mydomain2.fr et mydomain.fr
  (n'était que déconseillé par `robots.txt`) ; Smart Tiered Cache activé sur croissante.dev. Page remise à
  jour sur l'état réel (pays `DE`, groupe `cf-admin`, applications `kali-*`, Pages, R2).
- **2026-11-16 — audit de l'hôte** : suppression de deux `SRV` morts créés par le plugin Subdomains de Pelican
  (`_minecraft._tcp.ragna` → 25569, `_minecraft._tcp.starparadise` → 25571 : ports hors de la plage ouverte
  45000-45010, aucun serveur derrière). Restent `bts-sio` (45000) et `zarkinou` (45008). L'ancien DDNS de
  l'hôte (`cf-ddns.sh`) n'existe plus : `game` / `sftp` sont à corriger à la main si l'IP change.
- **2026-12-15 — troisième audit** : 0-RTT désactivé et HSTS passé à 1 an sur les 3 zones (mydomain2.fr y était déjà,
  écart avec cette page) ; cookies Access `SameSite=Lax` + binding cookie sur toutes les apps navigateur ;
  `/webhook-test/*` retiré du bypass Access de n8n ; verrou MCP fusionné dans `Geo Block` (une règle libérée sur
  mydomain2.fr) ; application Access `pelican admin` sur `panel.mydomain2.fr/admin` ; application Access `uptime-kuma admin` sur les chemins d'admin de `status.mydomain2.fr`. Rapport : thread « Auditer la sécurité de mydomain.fr et mydomain2.fr ».
- **2026-12-15 — retrait de Matrix** : application Access `maubot` supprimée (politique réutilisable `Login`
  conservée) ; règle de cache réduite à `stream.mydomain2.fr` et renommée `Pas de cache — Jellyfin`. Les CNAME/TXT
  et routes de `matrix`, `maubot`, `livekit`, `livekit-jwt` sont retirés par le controller du tunnel (archivage, #941).
- **2026-12-17 — Search for Agents** : activé sur les 3 zones (réglage de zone + instance AI Search par zone),
  exception `/.well-known/search` sur l'hôte racine ajoutée dans `Geo Block`, agents IA débloqués sur
  croissante.dev. Thread « Activer Search for Agents sur mes domaines ».
- **2026-12-15 — suppression de Kali** : les applications Access `kali-1/2/3` n'existaient déjà plus (aucun DNS
  ni route depuis l'archivage du 2026-11-16) ; restaient les deux politiques réutilisables orphelines
  `Groupe authentik cf-kali-2` / `cf-kali-3` (0 application), à supprimer avec les groupes authentik
  correspondants. `_archived/kali/` retiré du dépôt.
