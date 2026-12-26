[← Sommaire](README.md)


# Secrets

Tous les secrets sont dans le vault `k8s-home` sur 1Password et injectés automatiquement par le **1Password Connect Operator** via les `OnePasswordItem` définis dans chaque manifest. Connect + operator sont déployés par ArgoCD (`argocd/onepassword-connect.yaml`) ; seuls leurs deux Secrets d'accès sont créés à la main (cf. [reinstallation.md](reinstallation.md), étape 3).

| Item 1Password | Secret K8s | Namespace |
|---|---|---|
| `nextcloud-db` | `nextcloud-db-secret` (base + `client-secret` OIDC + `smtp-password` = clé API Resend de Nextcloud) | `nextcloud` |
| `axtazia-bot` | `axtazia-secrets` | `bots` |
| `cloudflare-tunnel-controller` | `cloudflare-tunnel-controller` | `cloudflare-tunnel-ingress-controller` |
| `flo-pro-env` | `flo-pro-env` | `flo-pro` |
| `dev-flo-pro-env` | `dev-flo-pro-env` | `flo-pro` (dev uniquement) |
| `shlink` | `shlink-secrets` (appli + base : `DB_NAME`, `DB_USER`, `DB_PASSWORD`) | `shlink` |
| `axtazer-me` | `axtazer-secrets` | `axtazer-me` |
| `grafana-admin` | `grafana-admin` (`username`, `password`, `client-secret`, `ntfy-token`, `smtp-password`, `cloudflare-token`) | `monitoring` |
| `vps-node-exporter` | `vps-node-exporter` | `monitoring` |
| `argocd-oidc` | `argocd-oidc` (champ `client-secret`, label `app.kubernetes.io/part-of: argocd`) | `argocd` |
| `n8n` | `n8n-secrets` (appli + base : `N8N_ENCRYPTION_KEY`, `DB_NAME`, `DB_USER`, `DB_PASSWORD`) | `n8n` |
| `mullvad-credentials` | `mullvad-credentials` | `media` |
| `radarr-oidc` | `radarr-oidc` (champ `client-secret`) | `media` |
| `pelican-oidc` | `pelican-oidc` (champs `client-secret`, `authentik-token` : jeton d'API du compte de service authentik `pelican-sync`, et `smtp-password` : clé Resend saisie à la main dans le Panel, lue par aucun pod) | `pelican` |
| `authentik` | `authentik-secret` | `authentik` |
| `authentik-smtp` | `authentik-smtp` (champ `password` = clé API Resend) | `authentik` |
| `authentik-ldap` | `authentik-ldap` (champ `token` = jeton de l'outpost LDAP, Admin > Outposts > ldap) | `authentik` |

## Redémarrage après modification d'un item

Un pod qui lit un Secret en variables d'environnement (`env`/`envFrom`) ne voit pas une modification de l'item
1Password tant qu'il n'a pas redémarré. Un Deployment qui porte l'annotation
`operator.1password.io/auto-restart: "true"` est redémarré par l'opérateur dès qu'il resynchronise le Secret
(polling : 10 min par défaut). Elle est posée sur `axtazia-bot` (`bots/axtazia.yaml`). Pour les autres, ou pour
ne pas attendre : `kubectl rollout restart -n <ns> deploy/<nom>`.

### `axtazia-bot` : champs Jellyfin

- `JELLYFIN_API_KEY` : clé API admin, utilisée seulement pour la recherche (`/stream`), jamais partagée.
- `JELLYFIN_STREAM_TOKEN` : token de l'utilisateur Jellyfin restreint `axtazia-stream` (masqué, Films/Séries/Animes,
  sans téléchargement), mis dans les liens collés dans VRChat. Sans lui, le bot refuse de générer des liens.
  Révocation si un lien fuite : Jellyfin → Tableau de bord → Appareils → supprimer « Axtazia bot », puis
  `POST /Users/AuthenticateByName` (en-tête `Authorization: MediaBrowser Client="Axtazia", Device="Axtazia bot",
  DeviceId="axtazia-stream", Version="1.0"`) pour en obtenir un nouveau.

# Secrets gérés manuellement

Certains secrets ne peuvent pas être gérés via 1Password Connect Operator
car celui-ci ne supporte pas le type `kubernetes.io/dockerconfigjson` (bug #95).

## ghcr-secret

À recréer manuellement après chaque réinstallation dans chaque namespace qui utilise des images GHCR privées :

```bash
for ns in bots axtazer-me flo-pro alchimie-creatures study-castaldo comptes; do
  kubectl create secret docker-registry ghcr-secret \
    --docker-server=ghcr.io \
    --docker-username=Axtazer \
    --docker-password=GHCR_TOKEN \
    -n $ns
done
```

Ajouter un namespace sans ressaisir le token (copie depuis un namespace qui l'a déjà) :

```bash
kubectl get secret ghcr-secret -n comptes -o json \
  | jq 'del(.metadata.namespace,.metadata.resourceVersion,.metadata.uid,.metadata.creationTimestamp,.metadata.managedFields,.metadata.annotations)' \
  | kubectl apply -n <namespace> -f -
```

Le token GHCR est stocké dans 1Password → vault `k8s-home` → item `ghcr-token`.
