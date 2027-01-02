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
| `VPS-Hermes` | à la main, sur le VPS | `cal.mydomain2.fr`, `status.mydomain2.fr` (Uptime Kuma), `hermes-pc.mydomain.fr`, `metrics-vps.mydomain2.fr` (node_exporter, ajouté le 2026-12-22 via l'API, cf. [VPS Hermès](vps-hermes.md)), `ntfy.mydomain2.fr` (→ `http://127.0.0.1:2586`, repris du tunnel `HAR_K8S` lors du déplacement de ntfy, cf. [VPS Hermès](vps-hermes.md#ntfy)) |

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

### Gateway (réseau privé du portail MCP)

Règles `Block Country` (DNS) et `HTTP Block Country` : bloquent tout ce qui ne vient pas de BE, CA, FR, CH, AD.
Exception (accord de Flo, 2026-12-25) limitée aux noms internes des serveurs MCP, que le portail (sortie US) joint
par le réseau privé : `kubernetes-mcp` / `victoriametrics-mcp` / `victorialogs-mcp.mcp.svc.cluster.local`
(routes hostname → tunnel HAR_K8S) et `mcp-cal` / `mcp-cours.hermes.internal` (routes hostname → tunnel VPS-Hermes, conteneurs sur `10.255.0.1`).
Tout nouveau serveur privé doit y être ajouté. cf. [MCP](apps/mcp.md)

### Blocage géographique (les 3 zones)

```
block si : pays ∉ {BE, CA, FR, CH, AD, DE} et pas cf.client.bot
           et pas (hôte = domaine racine de la zone et chemin = /.well-known/search)
           et pas (mydomain2.fr : hôte = ntfy.mydomain2.fr)
```

- Le portail `mcp.mydomain2.fr` suit la règle de pays commune (+ IP Anthropic via la règle de skip MCP) : le verrou
  « Anthropic seulement » posé le 2026-12-25 bloquait Flo derrière son VPN (sortie CH) ; retiré le même jour avec son accord,
  la connexion authentik (politique `Login`) reste obligatoire.

- Plus aucun serveur MCP public depuis le 2026-12-25 (mcp-cal / mcp-cours retirés du tunnel, du DNS et de `Geo Block`
  avec l'accord de Flo) : la règle `MCP | Anthropic passe Geo Block (portail mcp.mydomain2.fr)` ne laisse plus passer
  qu'Anthropic vers le portail.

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
| mydomain2.fr | (dans `Geo Block`) | hôte `ntfy.mydomain2.fr` exclu | — | l'appli ntfy du téléphone doit recevoir aussi hors de France (choix du 2026-12-24) ; ntfy reste fermé par compte (`deny-all`) |
| mydomain.fr | `PASS \| Github` | IP GitHub + chemin `/api/webhook` | règles perso suivantes, règles gérées | webhooks GitHub |

- **Liste `$bbox`** (compte, type IP) : l'IPv4 du domicile (Free) et son préfixe IPv6 `/64`. Contourne le
  blocage géographique et les règles gérées sur mydomain2.fr. **À mettre à jour si l'IP Free change** (ou
  après un changement de box/FAI : l'ancienne liste pointait encore sur des IP Bouygues réattribuées).
  IP actuelle : `curl -4 ifconfig.me` / `curl -6 ifconfig.me` depuis le domicile.
- **Webhooks n8n** : plus de chemin public (bypass Access supprimé le 2026-12-21, n8n n'avait aucun workflow).
  Pour un webhook appelé par un service externe : recréer une application Access sur le chemin précis
  (`n8n.mydomain.fr/webhook/<chemin>`) avec la politique `Public — webhooks n8n`, activer l'auth (Header Auth)
  sur le nœud Webhook, et, si le service appelle hors des pays autorisés, une exception WAF ciblée (chemin + ASN
  ou IP du service) sur le modèle de Twitch.

## Access (Zero Trust)

Fournisseur d'identité : **authentik** (OIDC, `auth.mydomain2.fr`, jamais derrière Access lui-même).
Sessions de 24 h.

### Politiques

| Politique | Décision | Règle | Applications |
|---|---|---|---|
| `Login` | allow | **include** groupe authentik `cf-admin` (claim OIDC `groups`) ; **require** connexion via authentik **et require** groupe « pays autorisés » (BE, CA, FR, CH, AD, DE) | toutes les apps d'admin (16) |
| `Public — webhooks n8n` | bypass | tout le monde | aucune (conservée pour un futur webhook public) |
| `Hermes-PC-AccessToken` | service auth | jeton de service `Hermes-PC` | `hermes-pc` |
| `Dashboard SSO (mydomain.fr + cf-admin)` | allow | **include** domaine e-mail `mydomain.fr` ; **require** groupe authentik `cf-admin` | `SSO App` |

Les règles `include` se combinent en **OU** : un pays ou un groupe en `include` n'est pas une
restriction. Les restrictions vont en `require`.

Jamais d'e-mail seul en `include` : un compte authentik qui porterait cet e-mail passerait. Les utilisateurs ne
choisissent pas leur e-mail (réglage authentik + formulaires sans champ e-mail) et les invitations refusent un
e-mail déjà pris ou en `mydomain.fr` / `mydomain2.fr`, mais le groupe `cf-admin` reste la seule clé.

### Applications

| Application | Domaine | Politique |
|---|---|---|
| argocd | `argocd.mydomain.fr` | Login |
| grafana | `grafana.mydomain.fr` | Login |
| n8n | `n8n.mydomain.fr` | Login |
| Dev Flo-pro | `dev-pro.mydomain.fr` | Login |
| root | `root.mydomain2.fr` (panel des comptes, puis connexion authentik réservée à `cf-admin`) ; `comptes.mydomain2.fr`, ajouté pendant la bascule depuis root-panel, retiré le 2026-12-22 | Login |
| shlink | `shlink.mydomain2.fr` (client web ; l'API `go.mydomain2.fr` n'est pas derrière Access) | Login |
| uptime-kuma admin | `status.mydomain2.fr` : `/dashboard*`, `/socket.io/*` (login et toute l'admin passent par le WebSocket), `/settings/*`, `/add`, `/add-maintenance`, `/manage-status-page`, `/maintenance`, `/maintenance/*`, `/setup` — la page de statut (`/`, `/api/status-page/*`) reste publique | Login |
| prowlarr / radarr / sonarr / qbit | `*.mydomain2.fr` | Login |
| maintainerr | `maintainerr.mydomain2.fr` (aucun login propre : l'UI affiche les clés API de Jellyfin, Sonarr, Radarr, Seerr) | Login |
| Portail MCP harkesh (type `mcp_portal`) | `mcp.mydomain2.fr` (portail MCP `harkesh`, CNAME `gateway.agents.cloudflare.com`, seul connecteur claude.ai ; **Managed OAuth**, inscription dynamique limitée à `https://claude.ai/api/mcp/auth_callback`) | Login |
| Serveurs MCP (via portail harkesh) (type `mcp`) | les 5 serveurs du portail (`kubernetes`, `metriques`, `logs`, `planning`, `rappels-cours`), destinations `via_mcp_server_portal` ; sans elle le portail répond « No allowed servers available » | Login |
| hermes-pc | `hermes-pc.mydomain.fr` (VPS) | jeton de service |
| metrics-vps | `metrics-vps.mydomain2.fr` (node_exporter du VPS, créée le 2026-12-22, cookies HttpOnly + Lax + binding, hors lanceur) | Service Auth : jeton `vmagent-harkesh` seulement (+ Basic Auth de node_exporter) |
| App Launcher, Warp Login App | `axtazer.cloudflareaccess.com` | Login |
| SSO App | SSO du dashboard Cloudflare (adresses `mydomain.fr`) | Dashboard SSO (mydomain.fr + cf-admin) — modifiable seulement par un Super Admin ; tester (outil de test des politiques) avant tout changement. Le propriétaire se connecte au dashboard par Google, pas par ce SSO : le bouton « Continue with SSO » ne sert pas au quotidien ; son compte authentik n'étant plus en `mydomain.fr`, ce SSO ne lui est de toute façon plus ouvert (ne pas ajouter `mydomain2.fr` sans son accord) |

**Volontairement sans Access** (authentification propre, clients non navigateur ou public) :
`mydomain2.fr`, `mydomain.fr`, `croissante.dev`, `go.mydomain2.fr` (redirections), `auth.mydomain2.fr`,
`stream.mydomain2.fr` (Jellyfin : applis TV/mobile), `jellyseerr.mydomain2.fr`, `nas.mydomain.fr`
(Nextcloud : clients de synchro),
`ntfy.mydomain2.fr` (auth ntfy), `panel.mydomain2.fr` (y compris `/admin` depuis le 2026-12-22 : connexion authentik seule, mot de passe et « mot de passe oublié » coupés ; Access cassait la navigation interne du panel, qui charge `/admin` en arrière-plan), `node01.mydomain2.fr` (Wings),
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

| mydomain2.fr | `authentik : X-Forwarded-For = IP du visiteur seulement` (Transform Rules, en-têtes de requête) | retire l'en-tête `X-Forwarded-For` envoyé par le client sur `auth.mydomain2.fr` ; Cloudflare le recrée avec la seule IP du visiteur. Sans elle, authentik (qui lit la première adresse) voyait une IP choisie par l'attaquant : réputation anti-essais contournable |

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
         maintainerr.mydomain2.fr shlink.mydomain2.fr; do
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
- **2026-12-21 — suite de l'audit** : application Access `n8n webhooks (public)` supprimée (n8n sans workflow,
  tout `n8n.mydomain.fr` repasse derrière `Login`) ; politique réutilisable `Public — webhooks n8n` conservée.
  Vérifiés sans changement : `hermes-call.mydomain.fr` (initData Telegram signé + liste d'utilisateurs + règle WAF
  `hermes-call lockdown`, pas d'Access qui casserait l'ouverture depuis Telegram).
- **2026-12-17 — Search for Agents** : activé sur les 3 zones (réglage de zone + instance AI Search par zone),
  exception `/.well-known/search` sur l'hôte racine ajoutée dans `Geo Block`, agents IA débloqués sur
  croissante.dev. Thread « Activer Search for Agents sur mes domaines ».
- **2026-12-15 — suppression de Kali** : les applications Access `kali-1/2/3` n'existaient déjà plus (aucun DNS
  ni route depuis l'archivage du 2026-11-16) ; restaient les deux politiques réutilisables orphelines
  `Groupe authentik cf-kali-2` / `cf-kali-3` (0 application), à supprimer avec les groupes authentik
  correspondants. `_archived/kali/` retiré du dépôt.
- **2026-12-22 — revue sécurité du SSO** : politique `Login` réduite au groupe `cf-admin` (l'include e-mail du
  propriétaire est retiré : un utilisateur pouvait choisir son e-mail dans le formulaire de première connexion) ;
  SSO App passée sur la politique `Dashboard SSO (mydomain.fr + cf-admin)` (avant : tout e-mail `mydomain.fr`) ;
  règle de réécriture qui retire `X-Forwarded-For` sur `auth.mydomain2.fr` (IP falsifiable, testé avant/après sur
  la réputation authentik).
- **2026-12-22 — Pelican admin sans Access** : application Access `pelican admin` (`panel.mydomain2.fr/admin`,
  `/admin/*`, politique `Login`) supprimée. Le panel charge ses pages en arrière-plan (navigation SPA) : quand la
  session Access de `/admin` avait expiré, la redirection vers Access était bloquée par le navigateur et les
  boutons vers l'admin ne faisaient rien. Vérifié avant : page de connexion sans champ mot de passe (bouton
  authentik seul), `/password-reset/*` en 404 ; après : `/admin` sans session renvoie vers `/login` (authentik).
  Pour la remettre : application self-hosted sur ces deux chemins, IdP authentik, redirection automatique,
  politique `Login`, session 24 h, binding cookie, `HttpOnly`, `SameSite=Lax`.
- **2026-12-22 — Uptime Kuma** : `/maintenance` et `/add-maintenance` ajoutés à l'application Access `uptime-kuma admin`
  (pages de la SPA liées depuis le panel de comptes ; les données passaient déjà par `/socket.io/*`, protégé). Vérifié :
  ces deux chemins redirigent vers Access, la page de statut (`/`, `/api/status-page/*`) reste publique.
- **2026-12-24 — Maintainerr** : application Access `maintainerr` (`maintainerr.mydomain2.fr`, politique `Login`, IdP
  authentik imposé + redirection auto, cookies HttpOnly + Lax + binding, visible dans le lanceur) créée **avant** le merge
  de l'Ingress : Maintainerr n'a aucun login propre.
