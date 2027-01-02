[← Sommaire](../README.md)

# Serveurs MCP pour Claude (lecture seule)

But : Claude lit l'état du cluster, les métriques et les logs lui-même (connecteurs claude.ai), au lieu de
recevoir des sorties de `kubectl` collées à la main. **Lecture seule, sans les Secrets.**

**Un seul connecteur claude.ai : le portail MCP Cloudflare `https://mcp.mydomain2.fr/mcp`** (depuis le 2026-12-25).
Il regroupe les serveurs ci-dessous ; les outils apparaissent préfixés par l'id du serveur (`kubernetes_pods_list`…).
Les 3 serveurs harkesh n'ont **aucune adresse publique** (depuis le 2026-12-25) : le portail les appelle en réseau privé
par le tunnel HAR_K8S (routes hostname `*.mcp.svc.cluster.local`, option « Route traffic through Cloudflare Gateway »).

| Serveur (id portail) | Adresse appelée par le portail | Serveur | Lit |
|---|---|---|---|
| `kubernetes` | `http://kubernetes-mcp.mcp.svc.cluster.local:8080/mcp` (privé) | [kubernetes-mcp-server](https://github.com/containers/kubernetes-mcp-server) | objets K8s, événements, logs de pods, conso (metrics-server) |
| `metriques` | `http://victoriametrics-mcp.mcp.svc.cluster.local:8080/mcp` (privé) | [mcp-victoriametrics](https://github.com/VictoriaMetrics/mcp-victoriametrics) | vmsingle (MetricsQL) |
| `logs` | `http://victorialogs-mcp.mcp.svc.cluster.local:8081/mcp` (privé) | [mcp-victorialogs](https://github.com/VictoriaMetrics/mcp-victorialogs) | VictoriaLogs (LogsQL) |
| `planning` | `http://mcp-cal.hermes.internal:3010/mcp` (privé) | caldav-mcp sur le VPS ([VPS Hermès](../vps-hermes.md)) | calendrier et rappels partagés |
| `rappels-cours` | `http://mcp-cours.hermes.internal:3012/mcp` (privé) | caldav-mcp-cours sur le VPS | rappels de cours (lecture) |

Pourquoi pas un MCP Grafana : la base de Grafana est en `emptyDir`, un compte de service créé dans l'UI
disparaît au redémarrage, et le compte admin est trop large. Les données sont dans vmsingle et VictoriaLogs,
les dashboards et règles d'alerte sont dans ce dépôt.

## Verrous

Du plus extérieur au plus intérieur ; chacun suffit à bloquer ce qu'il couvre.

1. **Réseau** : les 5 serveurs n'ont aucune adresse publique (depuis le 2026-12-25) : le portail les joint par le
   réseau privé Cloudflare (Gateway → tunnel HAR_K8S ou VPS-Hermes, routes hostname). Les règles Gateway
   `Block Country` (DNS et HTTP) ont une exception limitée à ces 5 noms internes : le portail appelle depuis les US.
   Sur le VPS, caldav-mcp n'accepte que l'en-tête Host `localhost` s'il écoute en loopback : les deux conteneurs
   écoutent donc sur `10.255.0.1` (interface dummy `mcp0`, unité systemd `mcp0.service`, `MCP_HOST` dans leur
   `.env`), et `/etc/hosts` du VPS donne `mcp-cal` / `mcp-cours.hermes.internal` → `10.255.0.1` pour cloudflared.
   WAF (zone mydomain2.fr) : le portail `mcp.mydomain2.fr` suit la règle de pays commune, plus les IP sortantes
   d'Anthropic (`160.79.104.0/21`, `153.61.208.0/20`).
2. **Cloudflare Access** : le portail (application `Portail MCP harkesh`, type `mcp_portal`) exige la politique
   `Login` (authentik `cf-admin`) avec **Managed OAuth** (inscription dynamique limitée à
   `https://claude.ai/api/mcp/auth_callback`). L'application de type `mcp`
   « Serveurs MCP (via portail harkesh) » autorise l'utilisateur sur chaque serveur (politique `Login`). `planning` et
   `rappels-cours` exigent leur propre jeton Bearer (`MCP_AUTH_TOKEN` du VPS).
3. **Tunnel seul chemin d'entrée** : ni Ingress ni HTTPRoute, NetworkPolicy `mcp-allow-ingress-cloudflared`. Les
   serveurs eux-mêmes n'authentifient rien : un appareil WARP du compte qui passerait par Gateway les joindrait aussi.
4. **RBAC** (`mcp/rbac.yaml`) : ClusterRole `view` + `mcp-lecture-cluster`. Aucun verbe sur `secrets`, ni
   `pods/exec`, `pods/portforward`, `nodes/proxy`, ni écriture. C'est le vrai verrou : même un serveur
   compromis ne lit pas un Secret.
5. **Serveur** : `read_only = true` (outils d'écriture non exposés), `denied_resources` (Secret, RBAC),
   toolset `core` seul (`helm` lirait les releases, stockées en Secrets).
6. **MCP VictoriaMetrics/Logs** : API de requête seulement (`export` et outils de debug désactivés par défaut),
   aucun accès à l'API Kubernetes (`automountServiceAccountToken: false`), aucun egress hors monitoring.

Ce qui reste lisible et qu'il faut savoir : les **ConfigMaps** (aucun secret dedans par convention : secrets
via 1Password), les **logs** des pods et de VictoriaLogs (ce que les applis y écrivent), les
`OnePasswordItem` (chemin de l'élément, pas la valeur), les specs des Applications ArgoCD.

## Mise en service

Fait le 2026-12-25 par l'API Cloudflare (à refaire ainsi après une réinstallation du compte) :
routes hostname `*.mcp.svc.cluster.local` → tunnel HAR_K8S (`/zerotrust/routes/hostname`), serveurs MCP
(`/accounts/{id}/access/ai-controls/mcp/servers`, `secure_web_gateway: true`, `auth_type: unauthenticated` ;
l'adresse d'un serveur ne se modifie pas : en créer un autre), application Access de type `mcp`, portail `harkesh`
(`…/mcp/portals`) + CNAME `mcp` → `gateway.agents.cloudflare.com` (proxifié, à créer soi-même par l'API),
application Access `mcp_portal`, règles WAF ci-dessus. Les jetons de `planning` / `rappels-cours` se collent dans le
dashboard (Zero Trust → Access controls → AI controls → MCP servers → modifier), jamais dans le dépôt.

Vérifications côté cluster :

```bash
kubectl -n mcp get pods
kubectl auth can-i --as=system:serviceaccount:mcp:kubernetes-mcp get secrets -A        # no
kubectl auth can-i --as=system:serviceaccount:mcp:kubernetes-mcp create pods/exec -A   # no
kubectl auth can-i --as=system:serviceaccount:mcp:kubernetes-mcp list pods -A          # yes
```

Puis, **depuis le domicile**, claude.ai → Paramètres → Connecteurs → *Ajouter un connecteur personnalisé* →
`https://mcp.mydomain2.fr/mcp`, connexion authentik. État des serveurs : Zero Trust → AI controls → MCP servers
(`ready` attendu) ; un serveur en erreur 403 = WAF (Security → Events, filtre User-Agent `Cloudflare-MCP-Portal`).

## Dépannage

- **« No allowed servers available, check your Zero trust policies »** : il manque l'application Access de type `mcp`
  (destinations `via_mcp_server_portal`, politique `Login`) qui autorise l'utilisateur sur chaque serveur du portail ;
  un nouveau serveur doit y être ajouté.
- **Le connecteur ne se connecte pas** : vérifier `Managed OAuth` sur l'application du portail et que le WAF laisse
  passer les IP d'Anthropic vers `mcp.mydomain2.fr` (Security → Events, filtre sur l'hôte).
- **Connexion acceptée puis appels refusés (403)** : la politique `Login` exige un pays autorisé ; si Access la
  réévalue à chaque appel, les serveurs d'Anthropic (hors liste) sont refusés. Créer alors une politique dédiée
  `MCP` (groupe `cf-admin` + IdP authentik, sans condition de pays : le WAF filtre déjà par IP Anthropic).
- **Outil refusé « forbidden »** : c'est le RBAC. N'ajouter un droit qu'en lecture, ressource par ressource ;
  jamais `resources: ["*"]` (RBAC n'a pas de refus : cela redonnerait les Secrets).
- **Flux coupés** : `kubectl exec -n kube-system ds/cilium -- hubble observe -n mcp --verdict DROPPED --follow`.
- **Serveur en erreur `destination_ip_prohibited`** : nom absent de l'exception des règles Gateway `Block Country`,
  ou route hostname manquante (Networking → Tunnels → Routes).
- **Couper l'accès tout de suite** : désactiver l'application Access du portail ou retirer le serveur du portail ; `kubectl -n mcp scale deploy --all --replicas=0` le temps de la PR (selfHeal le remettra).
