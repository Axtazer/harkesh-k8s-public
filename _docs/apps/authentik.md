[← Sommaire](../README.md)

# authentik (SSO)

`https://auth.mydomain2.fr`. La configuration d'authentik (flows, stages, politiques, providers, applications,
utilisateurs) vit **dans sa base PostgreSQL**, sauvegardée par dump (cf. [Backup](../backup.md)). Elle passe
en **blueprints** versionnés (`authentik/blueprints.yaml`, ConfigMap montée dans le worker sur `/blueprints/custom`).

## Blueprints

| Fichier | Contenu |
|---|---|
| `password-policy.yaml` | Politique de mot de passe |
| `security.yaml` | A2F obligatoire, politique de réputation et sa liaison (`negate`) sur le flow de connexion. Comptes du groupe `cf-admin` : étape `harkesh-mfa-admin` à la place de l'A2F par défaut, **clé d'accès (WebAuthn, vérification de l'utilisateur) ou code de secours uniquement**, pas de TOTP ; sans clé ni codes, connexion refusée (pas de configuration à la volée). Même règle dans « mot de passe oublié » / première connexion (`first-login.yaml`). Ne garder **aucun TOTP** sur un compte admin. Notes : une connexion par passkey dans le champ identifiant suit la vérification d'utilisateur de l'étape d'identification ; le LDAP (Jellyfin) n'a pas d'A2F, un admin y entre par mot de passe seul. Avant d'ajouter un admin : lui faire enregistrer une clé et des codes de secours. Bloqué : `ak create_recovery_key` (ci-dessous), ou supprimer la liaison `harkesh-mfa-admin` du flow `default-authentication-flow` et retirer l'entrée du blueprint |
| `app-cloudflare.yaml` | Provider OIDC de Cloudflare Access, provider SCIM `CloudflareIdentity` (utilisateurs ayant accès à l'app, groupes `OK-Cloudflare` et `cf-admin` seulement), app, groupes `OK-Cloudflare` / `cf-admin` |
| `groups.yaml` | Groupes d'accès des utilisateurs : `jellyfin` (Jellyfin + Jellyseerr), `pelican`, `nextcloud-famille`, `nextcloud-bts-sio` |
| `first-login.yaml` | Flow « Mot de passe oublié » (`harkesh-mot-de-passe-oublie`), **flow de récupération de la marque** : identifiant ou e-mail, lien par mail (2 h), A2F (configurée si le compte n'en a pas), nouveau mot de passe seul, connexion. Et flow « Première connexion » (`harkesh-premiere-connexion`), gardé pour les liens personnels déjà envoyés. Avec un lien personnel : directement le formulaire. Sans lien (« Mot de passe oublié ? » de la page de connexion) : identifiant ou e-mail, puis lien par mail valable 2 h (étape `harkesh-reinitialisation-mail`), même réponse que le compte existe ou non. Ensuite : A2F (existante exigée, sinon configurée), puis le formulaire — complet (nom, mot de passe ; **jamais l'e-mail**, posé par l'admin ou l'invitation) avec un lien personnel, **mot de passe seul** en « mot de passe oublié » —, écriture du compte, connexion. L'A2F passe **avant** l'écriture : un lien fuité ne permet pas de fixer le mot de passe d'un compte qui a déjà son A2F. Les liens générés depuis l'admin vont désormais sur `harkesh-mot-de-passe-oublie` (A2F + mot de passe, sans le champ nom) ; les nouveaux comptes passent par les invitations. **Compte sans adresse** : avec un lien personnel (jamais en libre-service), une étape `harkesh-ajout-email-prompt` demande l'adresse après l'A2F et avant l'écriture, seulement si le compte n'en a pas ; refusée si elle est déjà portée par un autre compte (`email` ou `pelican_email`) ou en mydomain.fr / mydomain2.fr. Une adresse existante n'est jamais remplaçable par l'utilisateur |
| `alertes.yaml` | Alerte (mail + notification aux `cf-admin`) à chaque changement de configuration fait depuis l'admin ou l'API (flows, étapes, politiques, fournisseurs, applications, groupes, jetons API, marque, outposts, réglages système, rôles ; comptes : création, suppression, modification par un autre compte — groupes compris), plus « se connecter à la place de » et l'affichage d'un secret. Les blueprints ne déclenchent rien (appliqués hors requête), ni les liens de récupération (« mot de passe oublié », panel). « Se connecter à la place de » est désactivé (Admin > Réglages système, 22/12/2026) |
| `app-<app>.yaml` | Un fichier par app OIDC : groupe autorisé, provider, application, liaison |
| `app-n8n.yaml` | Tuile n8n du tableau de bord (raccourci sans provider, visible par `cf-admin`). n8n reste derrière Cloudflare Access + son propre login : son SSO est payant |
| `app-jellyseerr.yaml` | Tuile Jellyseerr du tableau de bord (raccourci sans provider, visible par le groupe `jellyfin`). Connexion avec le compte Jellyfin, donc les identifiants authentik ; OIDC quand Seerr le proposera en version stable |
| `app-comptes.yaml` | Panel des comptes : provider OIDC `comptes` (portée API, `cf-admin`, jeton 10 min sans rafraîchissement), compte de service `comptes-synchro` (lecture seule), flow d'invitation `harkesh-invitation` (groupes en liste blanche, refus si l'invitation ne vient pas de `cf-admin`, si l'e-mail est déjà pris ou en mydomain.fr / mydomain2.fr), alerte webhook vers `comptes-synchro`. cf. [comptes](comptes.md) |
| `app-jellyfin.yaml` | LDAP pour Jellyfin : flow de bind sans A2F (`harkesh-ldap-bind`), **réservé à l'outpost** (politique `harkesh-ldap-bind-outpost-seulement` : ouvert dans un navigateur, il donnerait une session sans A2F), anti brute force par nom d'utilisateur (politique de réputation `harkesh-ldap-reputation` → étape de refus après ~5 échecs), provider LDAP (`dc=ldap,dc=axtazer,dc=me`, bind direct, recherche en cache, LDAPS), compte de recherche `ldap-jellyfin`, app liée au groupe `jellyfin`, outpost `ldap` (déployé par `authentik/ldap-outpost.yaml`) |

- authentik applique un fichier quand son contenu change (vérification toutes les heures et au démarrage du
  worker) : une modification faite dans l'UI sur un objet décrit ici **reste** jusqu'au prochain changement du
  fichier, puis elle est écrasée. Toujours modifier le fichier, pas l'UI.
- Un fichier en échec n'applique rien : état dans Admin > Personnalisation > Blueprints (statut `successful`).
  Forcer une application : bouton « Appliquer » sur la ligne.
- Liaison sur un **flow** : cible `!KeyOf <id>` d'une entrée `authentik_flows.flow` déclarée dans le même fichier,
  jamais `!Find` (qui renvoie `flow_uuid` au lieu du `pbm_uuid` attendu par la liaison).
- **Pas de secrets** dans ces fichiers (dépôt miroir public) : client secrets OIDC, client ID Cloudflare, URL et jeton
  SCIM restent en base. Un objet existant garde ces champs ; après une réinstallation, authentik génère de
  nouveaux client secrets à recopier dans les items 1Password `k8s-home/<app>-oidc`, et le provider SCIM doit
  être recréé à la main avant d'appliquer `app-cloudflare.yaml`.
- Après une **mise à jour d'authentik**, le blueprint par défaut « Default - Authentication flow » peut être
  réappliqué ; il réapplique « Default - Password change flow » même désactivé, ce qui remet la politique à
  8 caractères. Vérifier la politique après chaque mise à jour et, si besoin, appliquer à la main
  « harkesh - Politique de mot de passe ».

## Durcissement (2026-12-15)

| Élément | Réglage |
|---|---|
| MFA | Stage `default-authentication-mfa-validation` : **obligatoire** (`not_configured_action = configure`), classes TOTP / WebAuthn / codes statiques ; un compte sans MFA doit en configurer un à sa connexion |
| Anti brute force | Politique de réputation `anti-bruteforce-reputation` (seuil -5, IP + nom d'utilisateur) liée au flow `default-authentication-flow` **avec `negate`** |
| Mots de passe | Politique `default-password-change-password-policy`, fixée par le blueprint `authentik/blueprints.yaml` : 16 caractères minimum, 2 spéciaux, 1 majuscule, 1 minuscule, 1 chiffre, HIBP, zxcvbn ≥ 3. Le blueprint par défaut « Default - Password change flow » est désactivé **à la main** (il remettait 8 caractères) : à revérifier après une réinstallation. Un blueprint ne peut pas gérer un `blueprintinstance` (la validation attend le worker depuis le worker : `ResultTimeout`). Les mots de passe existants restent valides jusqu'au prochain changement |
| Compte admin | `axtazer` (ex-`akadmin`, renommé le 2026-12-21) = compte d'admin du propriétaire (passkey dans 1Password) |
| Comptes utilisateurs | Repris des apps le 2026-12-21 (Jellyfin/Jellyseerr, Pelican, Nextcloud), créés **sans mot de passe** (connexion impossible tant que la personne n'a pas défini le sien via l'invitation). Attribut `apps` = nom du compte dans chaque app (`{jellyfin, jellyseerr, pelican, nextcloud}`), utilisé pour relier le compte au moment où l'app passe sur authentik. Comptes techniques (`axtazia-stream`, `compteafkiay`) en type *service account* |
| E-mails | SMTPS via Resend (`smtp.resend.com:465`, expéditeur `noreply@mail.mydomain2.fr`, domaine validé dans Resend) ; clé API dans 1Password `k8s-home/authentik-smtp` (champ `password`). Test : `kubectl exec -n authentik deploy/authentik-worker -- ak test_email <adresse>` |
| Récupération / inscription | Pas d'inscription libre. Comptes créés par l'admin, finalisés par la personne via un lien personnel (flow « Première connexion ») : Admin > Utilisateurs > compte > « Créer un lien de récupération », ou API `POST /api/v3/core/users/<pk>/recovery/` avec `token_duration` (ex. `days=14`). Le même lien sert à réinitialiser un mot de passe. Envoi par mail : Admin > compte > « Envoyer un lien de récupération » avec l'étape `harkesh-premiere-connexion-mail`, ou API `POST /api/v3/core/users/<pk>/recovery_email/` (`email_stage` = pk de cette étape, `token_duration`) ; modèle maison `authentik/email-templates.yaml` monté sur `/templates/harkesh`. « Mot de passe oublié » en libre-service depuis la page de connexion (flow `harkesh-mot-de-passe-oublie`, lien par mail de 2 h) ; un admin peut aussi l'envoyer avec l'étape `harkesh-reinitialisation-mail` (`token_duration` court, ex. `hours=2`). Un compte jamais activé qui fait « mot de passe oublié » reçoit un lien qui l'active (la boîte mail vaut alors le lien d'activation) ; pour qu'un compte ne reçoive aucun mail, le désactiver |
| Modèles de mail | Tous en français, sans nom réel (signés « Axtazer », expéditeur `Axtazer <noreply@mail.mydomain2.fr>`), sur un habillage commun (`harkesh/base.html`). Deux variantes au choix à la création d'un compte : détaillée (`premiere-connexion` / `invitation`) ou courte (`premiere-connexion-courte`, étape `harkesh-premiere-connexion-courte-mail` / `invitation-courte`). Modèles :  `premiere-connexion`, `reinitialisation-mot-de-passe`, `invitation-pelican` (plugin Pelican), `invitation` et `invitation-courte` (autres invitations : `send_email` avec `template=harkesh/invitation.html` ou `harkesh/invitation-courte.html`), `alerte` (transport `default-email-transport`, objet `[auth.mydomain2.fr] …`, blueprint `emails.yaml`). Modifier un modèle : éditer la ConfigMap, puis redémarrer `authentik-server` et `authentik-worker` (modèles mis en cache). L'objet des invitations reste imposé en anglais par authentik |

> ⚠️ Une politique de réputation **passe** quand le score est **sous** le seuil. Liée à un flow sans `negate`,
> elle refuse tout le monde (« Le flux ne s'applique pas à l'utilisateur actuel »). Après toute modification
> d'une liaison sur le flow d'authentification, tester une connexion depuis une fenêtre privée.

## Mails des applications (Resend)

authentik est le seul à envoyer les mails de **compte** (invitation, première connexion, mot de passe, A2F).
Les applis n'envoient que leurs notifications à elles, chacune avec **sa propre clé API Resend** (type
« Sending access », domaine `mail.mydomain2.fr`), révocable sans toucher aux autres. Expéditeurs génériques sur
`mail.mydomain2.fr` uniquement : aucun nom réel visible (pas de `mail.mydomain.fr` dans les mails aux utilisateurs).

| App | Mails envoyés | Coupés (relèvent d'authentik) | Réglage | Clé 1Password |
|---|---|---|---|---|
| Pelican | Serveur installé / réinstallé, retiré d'un serveur | Compte créé (`PANEL_SEND_ACCOUNT_CREATED_NOTIFICATION=false`), ajouté à un serveur (`PANEL_SEND_ADDED_TO_SERVER_NOTIFICATION=false` : une invitation n'envoie que le mail d'authentik), mot de passe oublié (plugin authentik-sync) | Admin > Paramètres > Mail (écrit `/pelican-data/.env`) : Resend `smtp.resend.com:465`, utilisateur `resend`, nom « Axtazer Jeux » (`MAIL_FROM_NAME` dans `pelican/panel.yaml`, prime sur l'UI) | Clé saisie dans l'UI (copie : `pelican-oidc`, champ `smtp-password`) |
| Nextcloud | Partage par mail, invitations / rappels d'agenda, quota, activité (à mettre en résumé quotidien) | Mot de passe oublié (`lost_password_link=disabled`), bienvenue (comptes créés par le SSO) | Hook `20-mail-resend.sh` (`nextcloud/nextcloud.yaml`), réappliqué à chaque démarrage | `nextcloud-db`, champ `smtp-password` |
| Seerr | Demande approuvée / refusée / disponible, nouvelle demande (admin) | Aucun (connexion locale coupée) | **Interface** (pas de variable d'env) : Paramètres > Notifications > E-mail, voir ci-dessous | Clé saisie dans l'UI |

Seerr : Paramètres > Notifications > E-mail (réglé le 2026-12-22 : expéditeur `stream@mail.mydomain2.fr` ; nom d'expéditeur « Axtazer Stream » à saisir dans ce même écran, hôte
`smtp.resend.com:587`, utilisateur `resend`). Cocher « Exiger TLS » (STARTTLS obligatoire). Types : demande approuvée, refusée, disponible, en échec (utilisateurs) et en attente (admin).
Seerr prend l'adresse du **profil Seerr** (Jellyfin n'a pas de champ e-mail) : la recopier depuis authentik.
Ports 465/587 ouverts par `jellyseerr-allow-egress-smtp` (`media-stack/networkpolicy.yaml`).

Test : Pelican Admin >
Paramètres > Mail > bouton de test, Nextcloud Paramètres d'administration > Paramètres de base > « Envoyer un e-mail »,
Seerr bouton « Tester ». Quota gratuit Resend : 100 mails/jour, 3 000/mois.

### Style commun des mails

Tous les mails aux utilisateurs ont le même habillage (choisi par Flo le 2026-12-22, « B + D ») : noir et blanc,
aligné à gauche, bouton noir, en-tête `axtazer · <service>` et pied en police machine, aucun nom réel.
Les alertes authentik ajoutent une barre rouge et le détail de l'événement dans un bloc noir. Expéditeurs :
`Axtazer <noreply@…>` (comptes), `Axtazer Cloud <cloud@…>`, `Axtazer Stream <stream@…>`, `Axtazer Jeux`.

| Service | Où vit le style | Ce qui change |
|---|---|---|
| authentik | `authentik/email-templates.yaml` (`base.html` + modèles) | Tout (habillage et textes) |
| Seerr | `media-stack/jellyseerr-email-templates.yaml`, monté par `subPath` sur `/app/dist/templates/email/` | Tout ; corps du message fourni par Seerr (traduit, au vouvoiement). Après modif : incrémenter l'annotation `harkesh/email-templates` du Deployment |
| Pelican | Plugin authentik-sync ≥ 0.9.0 (`resources/mail`, textes `mail.pelican`), activé par `AUTHENTIK_SYNC_MAIL_BRAND` | Tout |
| Nextcloud | Appli `harkesh_mail` (`nextcloud/nextcloud.yaml`, ConfigMap `nextcloud-mail-style` + hook `30-mail-style.sh`) via `mail_template_class` | Cadre seulement (textes de Nextcloud). Nom de l'instance « Axtazer Cloud » (= nom de l'expéditeur et titre des pages) |

Pièges : un modèle Seerr cassé = plus aucun mail de ce type (vérifier les variables de
`server/lib/notifications/agents/email.ts` à chaque montée de version) ; l'appli Nextcloud se désactive à une
montée majeure (max-version) et Nextcloud reprend son habillage d'origine : relire `MailTemplate.php` contre
`lib/private/Mail/EMailTemplate.php` avant de relever la version. Si la classe ne se charge pas, Nextcloud
retombe sur son habillage d'origine sans perdre de mail.

## Applications

| Application | Type | Accès (binding) | Back-channel |
|---|---|---|---|
| `cloudflare` | OAuth2/OIDC — IdP de Cloudflare Access | groupe `OK-Cloudflare` | Cloudflare (Internet) |
| `grafana` | OAuth2/OIDC, client `grafana` (`argocd/victoria-metrics-k8s-stack.yaml`) | groupe `cf-admin` → rôle Admin | interne (`authentik-server.authentik.svc:9000`) |
| `argocd` | OAuth2/OIDC natif (sans dex), client `argocd` (`infra/argocd/values.yaml`) | groupe `cf-admin` → `role:admin` | public (`auth.mydomain2.fr`, issuer vérifié) |
| `radarr` | OAuth2/OIDC natif (Radarr >= 7), client `radarr` (`media-stack/radarr.yaml`), un seul utilisateur autorisé (comparé au `sub` : provider en sub_mode `user_email`, authentik envoyant `email_verified: false`) | groupe `cf-admin` | public |
| `nextcloud` | OAuth2/OIDC via l'app `user_oidc`, client `nextcloud`, configurée par un hook de démarrage (`nextcloud/nextcloud.yaml`, ConfigMap `nextcloud-hooks`). uid = claim `nextcloud_uid` (scope `nextcloud` : attribut `apps.nextcloud` du compte authentik) → relié au compte Nextcloud existant du même nom (soft auto provision). Page de connexion redirigée vers authentik ; secours : `/login?direct=1` (compte `Admin` local, seul mot de passe local connu). Pas de contournement de l'A2F authentik : mot de passe local de chaque compte remplacé par un aléatoire dès qu'il passe sur authentik (`OC_PASS=$(head -c 48 /dev/urandom | base64) php occ user:resetpassword --password-from-env <uid>` en www-data), `lost_password_link: disabled`, `token_auth_enforced` (clients = jetons d'application uniquement) | groupes `nextcloud-famille`, `nextcloud-bts-sio` | public |
| `jellyfin` | LDAP : plugin officiel « LDAP Authentication » de Jellyfin → `ldaps://authentik-ldap.authentik.svc.cluster.local:636` (outpost `authentik-ldap`), base `dc=ldap,dc=axtazer,dc=me`, compte de recherche `cn=ldap-jellyfin,ou=users,dc=ldap,dc=axtazer,dc=me` (jeton d'app authentik, saisi dans la config du plugin), filtre `(memberOf=cn=jellyfin,ou=groups,dc=ldap,dc=axtazer,dc=me)`, nom d'utilisateur = `cn` (= nom du compte Jellyfin). Marche sur tous les clients et pour Jellyseerr (qui se connecte via Jellyfin). **Pas d'A2F** (LDAP). Comptes Jellyfin basculés sur le fournisseur LDAP une fois leur compte authentik activé ; `axtazia-stream` reste local | groupe `jellyfin` | LDAP |
| `jellyfin-web` | Web (navigateur, appli Android Jellyfin) : plugin SSO-Auth (fork K0lin, dépôt `https://raw.githubusercontent.com/k0lin/jellyfin-plugin-sso/manifest-release/manifest.json`), provider OID `authentik`, client **public** `jellyfin` + PKCE (pas de secret), `EnableAuthorization: false` (droits Jellyfin existants conservés), rôle requis `jellyfin` (claim `groups`). Redirection automatique de la page de connexion par JavaScript Injector ; TV/applis natives : Quick Connect (code validé depuis une session web) ou identifiants authentik (LDAP) | groupe `jellyfin` | public |
| `pelican` | OAuth2/OIDC via le fournisseur « Authentik » intégré au Panel, client `pelican` (`pelican/panel.yaml`). **Seule connexion** : formulaire mot de passe coupé (`AUTH_DISABLE_PASSWORD_LOGIN`). Liaison au compte Panel par e-mail à la première connexion (`SHOULD_LINK_MISSING_USERS`), sûre parce que le scope `email` de ce provider (mapping `harkesh - pelican email`) envoie l'attribut **`pelican_email`** posé par un admin, avec `email_verified: true` seulement s'il existe. Nouveau compte Panel (créé par un admin ou par une invitation de sous-utilisateur) : le plugin Pelican **authentik-sync** (dépôt `Axtazer/pelican-authentik-sync`, compte de service authentik `pelican-sync`, jeton dans 1Password `k8s-home/pelican-oidc`, champ `authentik-token`) redonne le groupe `pelican` au compte authentik qui porte déjà ce `pelican_email`, sinon crée une **invitation** authentik à usage unique (flow `harkesh-invitation-pelican` : la personne choisit son mot de passe et configure son A2F ; nom, e-mail et `pelican_email` imposés par l'invitation, groupe `pelican` posé par le flow, contrôle des données par une étape de refus) et l'envoie par mail (modèle `harkesh/invitation-pelican.html` ; l'objet, imposé par authentik, reste en anglais : « You have been invited to auth.mydomain2.fr »). `pelican_email` toujours en minuscules. **Jamais de liaison par l'e-mail ordinaire** (saisi par l'utilisateur) : pour relier quelqu'un qui a déjà un compte authentik, poser `pelican_email` à la main avant de créer son compte Panel. Invitations par les joueurs limitées (3/jour/joueur, 10/jour), au-delà invitation créée sans être envoyée. SFTP : clé SSH ou **mot de passe propre au SFTP** (bouton « Mot de passe SFTP » sur la page Paramètres du serveur, 24 caractères aléatoires stockés hachés, 10 échecs / 15 min par compte ne bloquent que ce SFTP) ; un compte dont l'accès authentik est retiré est suspendu (`authentik-sync:enforce` toutes les 5 min). Le jeton se fournit **uniquement par 1Password** (variable `AUTHENTIK_SYNC_TOKEN`), jamais par la page Réglages du plugin, qui l'écrirait en clair dans le `.env` du volume Pelican (sauvegardé). Le plugin donne à chaque compte Panel un mot de passe aléatoire + `is_managed_externally` (`php artisan authentik-sync:lock-passwords --except=axtazer` pour les comptes existants : le mot de passe Pelican d'`axtazer`, gardé dans 1Password, sert de secours avec `AUTH_DISABLE_PASSWORD_LOGIN=false`). `pelican-sync` ne peut ni créer, ni modifier, ni réinitialiser un compte (droits : voir comptes/groupes/flows, créer des invitations) et ne gère les membres que du groupe `pelican` ; toute action sur un autre compte déclenche la notification `harkesh-alerte-pelican-sync`, et tout mail envoyé à une adresse inconnue la notification `harkesh-alerte-mail-inconnu` (groupe `cf-admin`). Compte Panel supprimé : groupe `pelican` retiré (le compte authentik reste). Mail « compte créé » de Pelican coupé. Connexion Discord coupée (`OAUTH_DISCORD_ENABLED=false`) ; passkeys Pelican neutralisées (RP ID volontairement faux), bouton masqué par le plugin | groupes `cf-admin`, `pelican` | public |
| Prowlarr / Sonarr | pas d'OIDC (Sonarr 4, Prowlarr 3) : auth `External`, seule connexion = Cloudflare Access via l'IdP authentik | politique Access `Login` | — |

Les applications restent aussi derrière Cloudflare Access quand elles y étaient : authentik remplace le
formulaire de connexion de l'app, pas Access.

## Ajouter une application OIDC

1. Ajouter `app-<app>.yaml` dans `authentik/blueprints.yaml` (copier `app-grafana.yaml`) ; à défaut, à la main : provider OAuth2 (confidentiel, redirect URI **strict**, flow d'autorisation implicite, scopes
   `openid email profile`, clé de signature auto-signée, grant types `authorization_code` + `refresh_token`)
   + application + liaison au groupe autorisé. Créé par l'API, un provider a `grant_types` **vide** : authentik
   répond alors `invalid_request` (« The request is otherwise malformed ») à chaque autorisation.
2. Copier le *client secret* dans un item 1Password `k8s-home/<app>-oidc` (champ `client-secret`) et ajouter
   le `OnePasswordItem` dans le dossier de l'app ([Secrets](../secrets.md)).
3. Back-channel (échange du code, userinfo, JWKS) : l'URL publique `auth.mydomain2.fr` est joignable depuis le
   cluster (les sondes blackbox y sont à 100 %, le Bot Fight Mode ne bloque pas la sortie du cluster), et c'est
   la seule option pour une app qui vérifie l'issuer (ArgoCD). L'URL interne (Grafana) reste possible pour une
   app qui permet de séparer `token_url`/`api_url` : ingress ciblé dans `authentik/networkpolicy.yaml` + egress
   miroir côté app.
4. Garder un compte admin local de secours dans l'app.
5. Ne jamais lier ou créer un compte **par l'e-mail du profil** authentik : authentik envoie
   `email_verified: false` et l'utilisateur peut changer son e-mail (premier accès, paramètres), donc prendre
   le compte d'un autre. Lier par le `sub`, par un nom posé par un admin (`apps.<app>`, cf. Nextcloud), ou par
   un e-mail posé par un admin dans un attribut (cf. Pelican, `pelican_email`).

## Secours

- Lien de connexion à usage unique pour un compte (si MFA perdu ou authentik refuse la connexion) :
  `kubectl exec -n authentik deploy/authentik-worker -- ak create_recovery_key 10 axtazer`
- Grafana sans authentik : repasser `disable_login_form` à `false` dans `argocd/victoria-metrics-k8s-stack.yaml`
  (PR), puis `https://grafana.mydomain.fr/login?disableAutoLogin=true` (compte `grafana-admin`).
- Pelican sans authentik : `kubectl -n pelican set env deploy/pelican-panel AUTH_DISABLE_PASSWORD_LOGIN=false`
  (ArgoCD le remet à `true` au prochain sync : désactiver l'auto-sync le temps de la panne).
- ArgoCD sans authentik : compte `admin` local désactivé (`admin.enabled: "false"`, `infra/argocd/values.yaml`).
  Lecture/sync sans le serveur : `argocd --core app list` (kubeconfig). Pour rouvrir le formulaire :
  `kubectl -n argocd patch app argocd --type merge -p '{"spec":{"syncPolicy":{"automated":null}}}'` (sinon
  l'auto-sync annule le patch), puis `kubectl -n argocd patch cm argocd-cm -p '{"data":{"admin.enabled":"true"}}'` ;
  remettre ensuite l'auto-sync (sync de l'app `root`).
