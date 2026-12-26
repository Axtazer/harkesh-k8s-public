[← Sommaire](../README.md)

# Panel des comptes

`https://root.mydomain2.fr` (remplace root-panel, dont il reprend les liens dans la page Services), code dans le dépôt privé `Axtazer/harkesh-comptes`. authentik reste la seule
source de vérité : le panel montre qui a accès à quoi, envoie les invitations, et répercute dans les applis
ce qui est décidé dans authentik.

| Pod | Rôle | Jetons | Réseau |
|---|---|---|---|
| `comptes-web` | Pages, actions dans authentik | **Aucun stocké** : jeton OAuth de la personne connectée (provider `comptes`, portée `goauthentik.io/api`, 10 min, pas de rafraîchissement), gardé en mémoire côté serveur | Entrée cloudflared ; sortie authentik + `comptes-synchro` seulement |
| `comptes-synchro` | Relit authentik toutes les 5 min (et à chaque alerte), aligne les applis | Jeton authentik lecture seule + clés Jellyfin, Jellyseerr, Nextcloud (sous-admin), Pelican (lecture) | Entrée `comptes-web` + worker authentik ; sortie authentik + 4 applis |

Règles écrites dans le code (`comptes/rules.py`, changement = PR) : services ↔ groupes, comptes protégés
(membres de `cf-admin`, `axtazer`, Admin/Florian Nextcloud), droits Jellyseerr par défaut (demande + validation
automatique), quota Nextcloud des **nouveaux** comptes (15 Go), au plus 5 désactivations par passage.

## Mise en service

1. **authentik** : le blueprint `app-comptes.yaml` crée le provider, l'application, le compte de service
   `comptes-synchro` et le flow `harkesh-invitation`. Vérifier qu'il est `successful` (Admin > Blueprints).
2. **1Password** (avant le premier démarrage : l'opérateur crée les Secrets) :
   - `k8s-home/comptes-web` : `oidc-client-secret` (Admin > Providers > Provider for comptes), `sync-secret`
     (`openssl rand -base64 48`) ;
   - `k8s-home/comptes-synchro` : `AUTHENTIK_TOKEN` (Admin > Annuaire > Jetons, jeton d'API de
     `comptes-synchro`), `JELLYFIN_API_KEY`, `JELLYSEERR_API_KEY`, `NEXTCLOUD_APP_PASSWORD`, `PELICAN_API_KEY`
     (clé d'application « Users : Read » seulement), `SYNC_SECRET` (= `sync-secret`).
   - `k8s-home/comptes-webhook` : `WEBHOOK_SECRET` (`openssl rand -base64 48`). Copié dans les namespaces
     `comptes` (synchro le vérifie) et `authentik` (le worker l'envoie en en-tête `X-Authentik-Secret` par le
     mapping `harkesh-comptes-synchro-secret`). Sans lui, les pods `comptes-synchro` et `authentik-worker` ne
     démarrent pas : créer l'élément avant de déployer.
3. **GHCR** : image privée, copier `ghcr-secret` dans le namespace `comptes` (cf. [Secrets](../secrets.md#ghcr-secret)).
4. **Nextcloud** : compte local `comptes-synchro`, sous-admin des groupes Nextcloud `Famille` et `BTS SIO` (identifiants réels), mot de passe
   d'appli. Sous-admin seulement : il ne peut pas toucher aux admins.
5. **Cloudflare Access** : application `root` (politique `Login`, cf. [Cloudflare](../cloudflare.md)). Bascule du
   2026-12-22 : panel vérifié sur `comptes.mydomain2.fr`, Ingress de root-panel retiré, Ingress du panel passé sur
   `root.mydomain2.fr`, puis `comptes.mydomain2.fr` retiré d'Access et du provider authentik ; root-panel archivé.
6. Démarrage en **simulation** (`SYNC_DRY_RUN=true`) : le panel liste les actions prévues sans rien faire.
   Quand la liste est juste, passer `SYNC_DRY_RUN` à `false` dans `comptes/comptes.yaml`.
   Fait le 2026-12-23 (accord de Flo après des passages à 0 action prévue sur toutes les applis).

Au premier passage, les comptes déjà présents dans les applis sont notés « réglages par défaut faits » : leurs
quotas et droits ne changent pas.

## Ce que fait synchro

| Appli | Compte autorisé (actif + groupe du service) | Sinon |
|---|---|---|
| Jellyfin | rien (créé par le plugin LDAP) ; réactivé s'il avait été désactivé par synchro | désactivé + appareils supprimés (sessions TV/applis coupées) |
| Jellyseerr | droits par défaut au premier passage | droits à zéro (la connexion passe déjà par Jellyfin) |
| Nextcloud | quota 15 Go au premier passage | compte désactivé (mots de passe d'appli inutilisables) |
| Pelican | — (lecture) | suspendu par le plugin `authentik-sync` lui-même |

- Un compte désactivé à la main dans une appli n'est jamais réactivé par synchro.
- Rattachement : au premier passage, un compte d'appli est relié à son compte authentik (attribut `apps`, puis
  `pelican_email`, puis même nom) et le lien est **mémorisé par pk** : il tient si le compte authentik est
  renommé. Changer ensuite `apps` ne le déplace plus ; pour rattacher autrement, supprimer la ligne :
  `kubectl -n comptes exec deploy/comptes-synchro -- python -c "import sqlite3; c=sqlite3.connect('/data/state.db'); c.execute(\"delete from links where app='<appli>' and id='<id>'\"); c.commit()"`.
- Plus de 5 désactivations en un passage : rien n'est fait, le panel l'affiche. Vérifier authentik, puis
  `kubectl -n comptes exec deploy/comptes-synchro -- comptes-synchro --force-once`.
- authentik vide ou injoignable : rien n'est fait.
- **Purge** : seulement pour un compte supprimé d'authentik, à la demande (bouton sur le panel, nom à retaper).
  Nextcloud efface aussi les fichiers. Pelican : suppression à la main dans Pelican.
- Ne touche jamais : mots de passe (un mot de passe local Nextcloud rouvrirait `?direct=1` sans SSO), rôles,
  groupes des applis, comptes admin.

## Connexion et actions sensibles

- À chaque connexion, l'ID token est vérifié en entier : signature RS256 avec les clés publiques d'authentik
  (lues en HTTPS sur `https://auth.mydomain2.fr/application/o/comptes/jwks/`, d'où la règle Cilium `auth.mydomain2.fr`
  de `networkpolicy.yaml`), émetteur `https://auth.mydomain2.fr/application/o/comptes/`, audience, expiration,
  date d'émission et `nonce`. Si ces clés sont injoignables, la connexion échoue (« réessaie dans une minute ») :
  vérifier `hubble observe -n comptes --verdict DROPPED` et `kubectl -n comptes logs deploy/comptes-web`.
- Ouvrir le panel ne redemande pas la connexion tant que la session authentik est ouverte. La session du panel
  dure 8 h au plus, et se ferme après 1 h sans activité (refresh token, provider `comptes` en `offline_access`).
- Toute action qui change un compte ou envoie un mail passe par une page de confirmation (`/confirmer/<jeton>`) :
  jeton à usage unique lié à la session, valable 10 min. La page dit qui est concerné et ce qui va se passer
  (aperçu du mail pour une relance, identifiant à retaper pour une suppression).
- Confirmer exige une connexion authentik de moins de 5 min (`max_age=300`, `auth_time` revérifié). Sinon le
  panel renvoie vers authentik, puis revient sur la confirmation : l'action n'est jamais rejouée toute seule.
  L'export CSV des connexions demande la même reconnexion.

## Mails bloqués

Fiche d'un compte > Actions > Mails : « Bloquer » pose l'attribut authentik `harkesh_no_mail` (les autres
attributs restent), « Débloquer » le retire. Aucun mail ne part au déblocage. Un compte bloqué ne reçoit ni
relance, ni lien d'activation, ni réinitialisation, ni « mot de passe oublié ». Sans le panel : authentik >
Annuaire > Utilisateurs > le compte > Attributs, supprimer la ligne `harkesh_no_mail`.

## Aperçu des mails

Le panel affiche les mails tels qu'ils partiront (vrais nom, adresse et objet, lien remplacé par un faux). Il lit
une copie des modèles d'authentik : ConfigMap `comptes-mail-templates`, générée par
`comptes/mail-templates/generate.py` depuis `authentik/email-templates.yaml` (check CI `--check` : jamais éditée à
la main).

## Invitations

Le panel crée une invitation authentik à usage unique sur le flow `harkesh-invitation` et l'envoie avec le
modèle choisi (« Détaillée » ou « Courte », `authentik/email-templates.yaml`). Le flow refuse une invitation
créée par quelqu'un hors de `cf-admin` (le jeton `pelican-sync` peut créer des invitations), ou dont les
groupes sortent de la liste blanche (`jellyfin`, `pelican`, `nextcloud-famille`, `nextcloud-bts-sio`).

## Secours

- Panel en panne : tout se fait dans l'admin authentik ; la répercussion dans les applis reprend au redémarrage.
- Couper toute action de synchro : `SYNC_DRY_RUN=true` (ou `kubectl -n comptes scale deploy/comptes-synchro --replicas=0`).
- Journal : `kubectl -n comptes logs deploy/comptes-synchro` (une ligne JSON par action) et bas de la page d'accueil.

## Connexions et export

La page Connexions lit les événements `login` / `login_failed` d'authentik avec le jeton de la personne connectée.
L'export CSV (`/connexions.csv`) contient des IP et des villes, qui sont des données personnelles : ne le garde pas
et ne le partage pas. Chaque export est journalisé dans les logs de `comptes-web`.

## Uptime Kuma

La page Supervision affiche la disponibilité lue sur la page de statut **publique** d'Uptime Kuma
(`status.mydomain2.fr`, VPS Hermès) : routes `/api/entry-page` et `/api/status-page/*`, sans clé ni compte, avec un
cache de 60 s. `comptes-web` ne peut joindre que ce nom sur Internet (`CiliumNetworkPolicy` `toFQDNs`).
Ne s'affichent que les sondes publiées sur la page de statut. Pour en voir une de plus dans le panel, ajoute-la à
cette page dans Uptime Kuma. Une sonde nommée comme une tuile (ex. « Jellyfin ») colore aussi la tuile.

Les maintenances se créent dans Uptime Kuma : les boutons du panel ouvrent `/add-maintenance` et `/maintenance`, qui sont
derrière l'application Access `uptime-kuma admin` et le compte Uptime Kuma. Uptime Kuma n'a pas d'API REST pour
écrire : il faudrait passer par socket.io avec le compte admin, et le panel ne garde pas cet identifiant.

## Supervision : métriques

La page Supervision montre aussi, par machine, CPU, mémoire, GPU, disque, débit réseau, volume transféré sur la
rétention de VictoriaMetrics (`METRICS_RETENTION`, 30 jours). Les requêtes sont figées dans le code
(`comptes/web/metrics.py` du dépôt harkesh-comptes) ; `comptes-web` ne peut appeler que `GET /api/v1/query` et
`GET /api/v1/query_range` sur `vmsingle:8428` (`CiliumNetworkPolicy` `comptes-web-allow-egress-vmsingle`, règle HTTP),
car vmsingle n'a pas d'authentification et expose aussi `/api/v1/admin/*`.

- **harkesh** : node-exporter (`job="node-exporter"`), GPU via dcgm-exporter, CPU en watts via le service hôte `harkesh-rapl` (moyenne sur 15 s, cf. [hôte](../hote.md#watts-du-processeur-rapl)).
  Le trafic compté est celui des interfaces physiques, LAN compris (Jellyfin en local, sauvegardes).
- **Consommation** : bloc à part avec les watts du GPU (dcgm-exporter) et du CPU (RAPL) seulement ; pas de
  mesure globale (onduleur), choix de Flo.
- **VPS Hermès** : affiché « pas encore collecté » tant qu'aucune série `job="vps-hermes"` n'existe
  (`METRICS_VPS_MATCH`).


Vérification après déploiement (depuis le pod `comptes-web`) : `GET /api/v1/query?query=up` répond 200, alors que
`GET /api/v1/admin/tsdb/snapshot` ou `POST /api/v1/query` reçoivent un 403 du proxy. En cas de doute :
`kubectl exec -n kube-system ds/cilium -- hubble observe -n comptes --protocol http`.

## Supervision : Resend

Carte « Resend · mails » : mails du jour (24 h glissantes) et du mois, avec la limite de l'offre, en rouge à
partir de 80 %. Choix de Flo (24/12), en connaissant le risque : Resend n'accepte `GET /usage` qu'avec une clé
**Full access**, qui peut aussi lire les mails envoyés (donc des liens de réinitialisation), créer des clés et
envoyer depuis les domaines. Elle vit donc **seule** dans le pod `comptes-resend` :
- élément 1Password `k8s-home/comptes-resend`, champ unique `RESEND_API_KEY` (clé « panel-quotas ») ; aucun
  autre pod ne la reçoit (la synchro lit ses clés une à une, plus d'`envFrom`) ;
- routes `GET /usage` (compteurs en liste blanche, gardés 5 min) et `/healthz`, rien d'autre ;
- entrée : `comptes-web` seulement ; sortie : `api.resend.com:443` seulement ; aucun Ingress. Le navigateur
  ne voit que les chiffres.

Clé à renouveler ou révoquer : la recréer dans Resend, remplacer le champ, puis
`kubectl -n comptes rollout restart deploy/comptes-resend`.

## Envois programmés

Sur la fiche, « Envoyer l'activation… » et « Réinitialiser le mot de passe… » proposent « maintenant » ou une date
(heure de Paris, de 1 minute à 30 jours). Un envoi programmé passe par la confirmation, s'affiche sur la fiche et
s'annule jusqu'au départ.

Fonctionnement, sans aucun droit d'écriture : la synchro garde la file (SQLite, sans lien ni jeton). À l'heure dite, elle
relit le compte (actif, mails autorisés, pas admin ni protégé, même identifiant et même adresse qu'à la programmation,
jamais connecté pour une activation). Puis elle déroule en anonyme le flow public correspondant, comme le ferait la
personne : `harkesh-mot-de-passe-oublie` (lien 2 h) ou `harkesh-activation-detaillee` / `-courte` (lien 30 j,
blueprint `first-login.yaml`). C'est authentik qui crée le lien et envoie le mail, avec ses limites
(`recovery_max_attempts`) et ses politiques (mails bloqués, jamais connecté). Ni le panel ni la synchro ne voient de lien.

- L'hôte public est passé par `AUTHENTIK_PUBLIC_HOST`, sinon les liens pointeraient sur l'URL interne.
- Au plus 20 envois en attente, un seul par compte et par type de mail (le nouveau remplace l'ancien).
- Un envoi refusé à l'heure dite (compte changé, mails bloqués…) apparaît « annulé » avec la raison sur la fiche.
- Si un captcha est un jour ajouté à ces flows, il faudra une exception pour la synchro (politique sur l'IP du pod).
- Les envois programmés ne dépendent pas de `SYNC_DRY_RUN` : ils ne touchent à aucune appli.

## Photo de profil

Une seule photo par personne, gardée **dans le compte authentik** : `attributes.avatar` =
`data:image/jpeg;base64,…` (JPEG 256×256 de 32 Ko au plus). Pas de page, d'hôte, de pod ni de secret à part.
Code : `comptes/avatar.py`, `comptes/image_service.py`, `comptes/politique_photo.py` du dépôt
`Axtazer/harkesh-comptes` ; ici le conteneur `image` du pod `comptes-web` (`comptes/comptes.yaml`) et le
blueprint `photo.yaml` (`authentik/blueprints.yaml`).

- **Changer sa photo** : tuile « Ma photo » du portail authentik → flow `harkesh-photo` (champ fichier natif,
  JPEG/PNG/WebP, ~2 Mo au plus, case « Retirer ma photo »). La politique du flow passe l'image au conteneur
  `image` (`HARKESH_IMAGE_URL` du serveur authentik), qui la coupe au centre en carré, la réduit et enlève les
  métadonnées ; elle revérifie le JPEG reçu et l'écrit dans le compte connecté seulement. Pas de recadrage à la
  main ni d'aperçu ; une photo de téléphone en pleine résolution ou en HEIC peut être refusée.
- **Conteneur `image`** : à part dans le pod `comptes-web`, sans secret, variable ni volume (un défaut de
  décodage n'atteint ni les jetons du panel ni ses secrets), une image à la fois, 256 Mi max. Port 8084 ouvert
  seulement à `authentik-server` et `comptes-synchro`.
- **Quand chaque appli suit** : authentik et le panel tout de suite ; Jellyfin au passage suivant de synchro
  (`PHOTOS_APPLY=true`, indépendant de `SYNC_DRY_RUN`) ; Jellyseerr reprend l'image de Jellyfin ; Pelican par le
  plugin authentik-sync 0.11.0 (`AUTHENTIK_SYNC_AVATARS`, toutes les 5 min) ; Nextcloud à la connexion suivante
  (user_oidc, claim `avatar`, donné **seulement par userinfo** : `enrich_login_id_token_with_userinfo`). Une photo
  retirée n'est pas retirée dans Nextcloud (user_oidc ne sait pas effacer).
- **Contrôles** : chaque lecteur (scope `avatar`, panel, synchro, plugin Pelican) n'accepte que cette forme exacte
  (préfixe, base64 strict, JPEG FF D8 FF … FF D9, 32 Ko).

Mise en service :

1. Merge : le serveur authentik redémarre (`HARKESH_IMAGE_URL`), le blueprint crée le formulaire et remplace
   l'ancienne page (provider `photos` supprimé, tuile « Ma photo » vers le flow).
2. Admin authentik › Système › Paramètres › Avatars : `attributes.avatar,initials` (les réglages système ne passent
   pas par les blueprints).
3. Nextcloud : `kubectl -n nextcloud rollout restart deploy/nextcloud` (le hook active
   `enrich_login_id_token_with_userinfo`).
4. Pelican : importer le plugin authentik-sync 0.11.0, puis
   `kubectl -n pelican exec deploy/pelican-panel -- php artisan migrate --force` (colonne `authentik_avatar_url`
   élargie) et `kubectl -n pelican rollout restart deploy/pelican-panel`.
5. Test : envoyer une photo depuis la tuile « Ma photo », vérifier authentik et le panel, puis
   `kubectl -n comptes logs deploy/comptes-synchro | grep photo` et Jellyfin ; se reconnecter à Nextcloud.

Ancienne page `photo.mydomain2.fr` (pod `comptes-photos`, 23/12, manifest dans `_archived/comptes-photos/`) :
retirée. Restes à effacer à la main, une fois la nouvelle version vérifiée :
`kubectl -n comptes delete pvc comptes-photos` (volume protégé par `Prune=false`) et, dans 1Password
`k8s-home/comptes-web`, les champs `photos-signing-key` et `photos-internal-secret`. L'enregistrement DNS
`photo.mydomain2.fr` est retiré par le contrôleur du tunnel avec l'Ingress (à vérifier dans le dashboard).

Secours : photo à retirer pour quelqu'un → admin authentik, attribut `avatar` du compte vidé (Jellyfin suit au
passage suivant). Couper l'envoi vers Jellyfin : `PHOTOS_APPLY=false`.
