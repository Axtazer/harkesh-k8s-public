[← Sommaire](README.md)


# Monitoring (Grafana)

Grafana (`https://grafana.mydomain.fr`) est le sous-chart de `victoria-metrics-k8s-stack`
(`argocd/victoria-metrics-k8s-stack.yaml`). Sa base est un `emptyDir` : **tout ce qui est fait en
clic dans l'UI est perdu au redémarrage du pod**. Dashboards, datasources (et plus tard alertes)
sont provisionnés depuis le dépôt via les sidecars (ConfigMaps labellisées `grafana_dashboard` /
`grafana_datasource`).

Connexion par SSO authentik (OIDC, groupe `cf-admin` → Admin, cf. [authentik](apps/authentik.md))  uniquement :
formulaire et connexion par mot de passe désactivés (`disable_login_form`). La Basic Auth de l'API reste
active pour le sidecar d'alerting (compte `grafana-admin`).

**VPS Hermès** : node_exporter du VPS scrapé par son tunnel (job `vps-hermes`, prêt dans `infra/vps/`, pas encore en service), cf. [VPS Hermès](vps-hermes.md).

**Datasources** : `prometheus` (VictoriaMetrics, par défaut), `victorialogs`, `cloudflare-infinity`.

**Dashboards** — liste et versions dans `monitoring/dashboards/generate.py`, rangés en dossiers
via l'annotation `grafana_folder` :

| Dossier | Dashboards |
|---|---|
| Serveur | Serveur harkesh (maison : CPU, RAM, PSI, NVMe + `/mnt/hdd`, réseau, températures, sauvegardes restic), Node Exporter Full |
| Kubernetes | Kubernetes harkesh (maison : pods, restarts, CrashLoop, utilisé vs requests/limits par namespace, throttling), dotdc Views (global, namespaces, nodes, pods) + System (API server, CoreDNS) |
| GPU | NVIDIA DCGM Exporter |
| Jeux | Serveurs de jeux (Pelican) (maison : conteneurs Docker via cAdvisor) |
| Monitoring | VictoriaMetrics single-node, vmagent, operator, VictoriaLogs single-node |
| Sécurité | Sécurité (maison : audit API — exec, Secrets, refus, violations Pod Security, actions humaines ; exécutions Tetragon ; paquets refusés Hubble) |
| Cloudflare | Cloudflare DNS Analytics (datasource Infinity) |

Aucun dashboard ne dépend de recording rules (vmalert est désactivé ; le sync-job du chart, qui
téléchargeait dashboards et VMRules depuis les branches `master` de GitHub, est coupé). Les
histogrammes `apiserver_*_bucket` sont volontairement droppés au scrape ; les dashboards utilisent les moyennes (`_sum` / `_count`), toujours disponibles.

**Ajouter / modifier un dashboard** (jamais d'édition à la main des `grafana-dashboards-*.yaml`) :

```bash
# grafana.com : ajouter (nom, dossier, ("gnet", id, révision)) dans DASHBOARDS
# maison : éditer/ajouter monitoring/dashboards/<nom>.json (export JSON de Grafana, uid fixe)
python3 monitoring/dashboards/generate.py          # régénère les ConfigMaps
python3 monitoring/dashboards/generate.py --check  # ce que fait la CI (validate)
```

**Vérifier après un sync** :

```bash
kubectl -n monitoring logs deploy/victoria-metrics-k8s-stack-grafana -c grafana-sc-dashboard --tail=50
kubectl -n monitoring logs deploy/victoria-metrics-k8s-stack-grafana -c grafana --since=10m | grep -iE 'level=(error|warn)'
```

## Alertes (Grafana → ntfy, et mail pour le canal lui-même)

Seul Grafana alerte dans harkesh (alertmanager et vmalert désactivés). Tout est provisionné par
`monitoring/grafana-alerting.yaml` (sidecar `grafana_alert`) : règles dans le dossier Grafana
**Alertes**, notifications sur le topic ntfy **`grafana`** via `https://ntfy.mydomain2.fr`. ntfy tourne sur le
**VPS Hermès** ([VPS Hermès](vps-hermes.md#ntfy)), à côté d'Uptime Kuma : si harkesh tombe, Kuma prévient
quand même (sujet `uptime`).

Partage des rôles (2026-12-24) : **Uptime Kuma** (VPS) surveille les sites vus de l'extérieur ; **Grafana**
garde ce qui se passe dans harkesh (disques, pods, sauvegardes, GPU, certificats). Si c'est le canal lui-même
qui tombe (VPS ou ntfy injoignable, label `canal: mail`), Grafana prévient **par mail** (SMTP Resend,
`homelab@mydomain2.fr`), pas par ntfy. Seul angle mort : harkesh et le VPS en panne en même temps.

| Niveau | ntfy | Rappel |
|---|---|---|
| 🚨 `critical` | priorité 5 (urgent) | toutes les 4 h |
| ⚠️ `warning` | priorité 3 | toutes les 12 h |
| ✅ résolu | priorité 2 | — |

Les alertes de même nom sont regroupées (une notification pour plusieurs pods ou disques).

| Groupe | Règles (seuil → niveau) |
|---|---|
| Nœud | disque `/`, `/boot` > 85 % ⚠️ / > 95 % 🚨 ; HDD `/mnt/hdd` > 90 % ⚠️ / > 97 % 🚨 ; disque plein dans < 24 h ⚠️ ; RAM disponible < 10 % ⚠️ / < 5 % 🚨 ; OOM kill ⚠️ ; load 15 min > 2 × cœurs ⚠️ ; CPU > 85 °C ⚠️ / > 95 °C 🚨 ; NVMe > 70 °C ⚠️ ; GPU > 83 °C ⚠️ / > 90 °C 🚨 ; GPU injoignable (métriques DCGM absentes 10 min) ⚠️ |
| Disques (SMART, `infra/host/smart/`) | disque qui se déclare en échec 🚨 ; secteurs défectueux ou erreurs NVMe en hausse sur 24 h ⚠️ ; NVMe usé > 80 % ⚠️ ; métriques SMART pas mises à jour depuis 3 h ⚠️ ; disque branché mais SMART illisible 2 h ⚠️ |
| Kubernetes | CrashLoopBackOff 10 min ⚠️ ; > 5 redémarrages en 1 h ⚠️ ; pod Pending/Failed 15 min (hors Jobs) ⚠️ ; Deployment / StatefulSet incomplet 15 min ⚠️ ; Job / CronJob en échec (6 h après son démarrage) ⚠️ |
| Monitoring | cible de scrape down 10 min ⚠️ ; plus aucune métrique node-exporter 🚨 |
| Sauvegardes | dernière sauvegarde restic réussie > 26 h ⚠️ ; dernière vérification > 8 jours ⚠️ ; métriques `harkesh_backup_*` absentes 1 h ⚠️ ; fichier textfile illisible ⚠️ |
| Exposition | certificat < 14 jours ⚠️ (blackbox-exporter). Les sites en panne sont signalés par Uptime Kuma |
| Canal d'alerte (par mail) | VPS Hermès injoignable 5 min 🚨 (cible `vps-hermes`) ; `https://ntfy.mydomain2.fr/v1/health` KO 5 min 🚨 |

- Jeton ntfy : item 1Password `grafana-admin` (champ `ntfy-token`, compte `grafana`, écriture seule sur le
  topic `grafana`) → variable d'env `NTFY_TOKEN` de Grafana. Même valeur dans `~/ntfy/secrets.env` du VPS.
- Mail : champ `smtp-password` de `grafana-admin` (clé API Resend) → `GF_SMTP_PASSWORD` ; expéditeur
  `alertes@mail.mydomain2.fr`.
- Rien en clic dans l'UI : base Grafana en `emptyDir`, silences et modifications perdus au redémarrage.
  Pour couper une alerte : modifier la règle dans le dépôt. Dans ces fichiers, Grafana interpole les
  variables d'environnement : un `$` littéral s'écrit `$$`.
- Tester l'envoi : Grafana → Alerting → Contact points → `ntfy` (ou `mail`) → Test.

### Mail de secours

Le mail du contact point `mail` a son propre cadre, dans le style des autres mails Axtazer (en-tête en police
machine, liseré rouge pour une alerte et vert pour un retour à la normale, bloc journal noir) :
`monitoring/grafana-email-templates.yaml`. Il remplace le modèle d'origine de Grafana
(`public/emails/ng_alert_notification.html`) : la ConfigMap est montée dans `public/emails-harkesh/` et
`[emails] templates_pattern` la charge après les modèles de Grafana. Objet : modèle `mail.sujet` dans
`grafana-alerting.yaml` (`[harkesh] 🚨 …` / `[harkesh] ✅ Rétabli : …`).

- Ce que le mail lit sur la règle : annotations `summary`, `description`, `retabli` (titre du retour à la
  normale), `touches`, `mesure` et `graphe` ; valeurs `A`, `B01` à `B12` (part du temps où ça répond par
  tranche de 30 min sur 6 h, `-1` = pas de mesure) et `D6` / `D24` (dispo en %). Sans `graphe`, pas de barre :
  le mail reste lisible pour une autre règle envoyée par mail.
- Graphique : capture du panneau lié à la règle (annotations `__dashboardUid__` / `__panelId__`, dashboard
  **Monitoring → Canal d'alerte**, `monitoring/dashboards/canal-alerte.json`), prise par le **service de rendu**
  (`imageRenderer` du chart, Chromium) au moment où l'alerte se déclenche ou se résout, et jointe au mail.
  Un navigateur est lancé à chaque capture puis fermé : ~25 Mo au repos, ~1,2 Go pendant ~5 s (mesuré le
  2026-12-24 ; limite du conteneur 1536 Mi). Si la capture échoue (renderer absent, trop lent, OOM), le mail part
  quand même et affiche à la place la barre de 6 h dessinée en HTML à partir des valeurs de la règle.
  Ne pas changer l'uid du dashboard ni l'id des panneaux sans changer les règles.
- Jeton du renderer : champ `token` de `grafana-admin` (1Password), lu par Grafana et par le renderer. Grafana
  refuse de démarrer avec le jeton par défaut `-`. En plus, la NetworkPolicy `grafana-image-renderer` : seul
  Grafana joint le renderer, qui ne joint que Grafana.
- Après une mise à jour de Grafana, vérifier avec Contact points → `mail` → Test que le mail a toujours ce cadre :
  si Grafana change le nom ou les données de son modèle, il renvoie son mail d'origine (rien ne se perd).
- Retour au mail d'origine : retirer `emails-harkesh/*.html` de `templates_pattern`.
- Vérifier : `kubectl -n monitoring logs deploy/victoria-metrics-k8s-stack-grafana -c grafana-sc-alerts --tail=20`
  puis Grafana → Alerting → Alert rules (30 règles, dossier Alertes).
