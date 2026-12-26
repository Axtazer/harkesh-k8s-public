[← Sommaire](README.md)


# Renovate

Les images Docker sont suivies et mises à jour automatiquement via Renovate (config dans `renovate.json`).

| Image | Stratégie |
|---|---|
| `nextcloud` + `mariadb` + `redis` | Manuel — review obligatoire |
| `ghcr.io/pelican/*` | Automerge digest/patch/minor |
| `cloudflare-tunnel-ingress-controller` (Helm, manager `argocd`) | Automerge patch/minor |
| Charts Helm des Applications ArgoCD (`argo-cd`, `cilium`, `victoria-metrics-k8s-stack`, `dcgm-exporter`, `nvidia-device-plugin`, `metrics-server`, `prometheus-operator-crds`, `victoria-logs-single`, `victoria-logs-collector`, `tetragon`, chart `n8n`, chart `connect` de 1Password) | Manuel — review obligatoire (manager `argocd` sur `argocd/*.yaml`) |
| CRDs Gateway API (`kubernetes-sigs/gateway-api`, `infra/cilium/gateway-api-crds.yaml`) | Manuel — doit rester dans la matrice de compatibilité de Cilium |
| `gcr.io/cadvisor/cadvisor` | Automerge digest/patch/minor |
| `ghcr.io/axtazer/alchimie-creatures` | Automerge digest (tag `main`) |
| `ghcr.io/axtazer/axtazer-me` | Automerge digest |
| `ghcr.io/axtazer/harkesh-comptes` | Automerge digest (tag `latest`) + workflow `update-image` |
| `ghcr.io/axtazer/axtazia` | Automerge digest (tag `latest`) + workflow `update-image` |
| `ghcr.io/axtazer/flo-pro` | Automerge digest (lookup limité — image GHCR privée, cf. workflow `update-image`) |
| `ghcr.io/axtazer/study-castaldo` | Automerge digest + workflow `update-image` |
| `ghcr.io/axtazer/french-breakfast` | Automerge digest (tag `main`) |
| `shlinkio/shlink` + `shlink-web-client` (Docker Hub) | Automerge digest/patch/minor |
| `ghcr.io/goauthentik/server` | Automerge digest/patch/minor — major manuel (migrations BDD) |
| `binwiederhier/ntfy` | PR manuelle (`infra/vps/ntfy/install.sh`, gestionnaire regex) : le VPS ne suit pas le dépôt, relancer `install.sh` après merge |
| `postgres` (shlink, n8n, authentik) | Automerge digest — major bloqué (migrations irréversibles) |
| `n8nio/n8n` | Automerge digest/patch/minor — major manuel |
| `busybox` + `nginx` | Automerge digest/patch/minor |
| `yannh/kubeconform` + `mikefarah/yq` (CI) | Automerge digest/patch/minor |
| `jellyfin/jellyfin` | Automerge digest/patch — minor/major manuel ; versioning regex forcé (versions à deux chiffres depuis la 12 : 12.4 → 12.5 est une minor, donc manuelle) |
| `lscr.io/linuxserver/*` + `ghcr.io/qdm12/gluetun` | Automerge digest/patch/minor |
| `ghcr.io/seerr-team/seerr` | Automerge digest/patch/minor — versioning semver forcé (registre à tags roulants) |
| `ghcr.io/maintainerr/maintainerr` | Automerge digest/patch/minor — major manuel |
| `quay.io/containers/kubernetes_mcp_server` + `ghcr.io/victoriametrics/mcp-victoriametrics` + `mcp-victorialogs` | Automerge digest/patch/minor — major manuel (une version peut ajouter des outils ; les droits RBAC ne changent pas) |
| `grafana/grafana-image-renderer` (values du chart dans `argocd/victoria-metrics-k8s-stack.yaml`, gestionnaire regex) | Automerge digest/patch/minor — major manuel |
| Toutes les majors | Manuel — review obligatoire |
