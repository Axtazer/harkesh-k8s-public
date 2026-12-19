[← Sommaire](../README.md)

# authentik (SSO)

`https://auth.mydomain2.fr`. La configuration d'authentik (flows, stages, politiques, providers, applications,
utilisateurs) vit **dans sa base PostgreSQL**, pas dans ce dépôt (pas de blueprints) : cette page décrit l'état
attendu, la base est sauvegardée par dump (cf. [Backup](../backup.md)).

## Durcissement (2026-12-15)

| Élément | Réglage |
|---|---|
| MFA | Stage `default-authentication-mfa-validation` : **obligatoire** (`not_configured_action = configure`), classes TOTP / WebAuthn / codes statiques ; un compte sans MFA doit en configurer un à sa connexion |
| Anti brute force | Politique de réputation `anti-bruteforce-reputation` (seuil -5, IP + nom d'utilisateur) liée au flow `default-authentication-flow` **avec `negate`** |
| Mots de passe | Politique `default-password-change-password-policy` : zxcvbn + HIBP |
| Compte admin | `akadmin` = compte d'admin du propriétaire (passkey dans 1Password) |
| Récupération / inscription | Aucun flow (pas de SMTP configuré) : comptes créés et réinitialisés par l'admin |

> ⚠️ Une politique de réputation **passe** quand le score est **sous** le seuil. Liée à un flow sans `negate`,
> elle refuse tout le monde (« Le flux ne s'applique pas à l'utilisateur actuel »). Après toute modification
> d'une liaison sur le flow d'authentification, tester une connexion depuis une fenêtre privée.

## Applications

| Application | Type | Accès (binding) | Back-channel |
|---|---|---|---|
| `cloudflare` | OAuth2/OIDC — IdP de Cloudflare Access | groupe `OK-Cloudflare` | Cloudflare (Internet) |
| `grafana` | OAuth2/OIDC, client `grafana` (`argocd/victoria-metrics-k8s-stack.yaml`) | groupe `cf-admin` → rôle Admin | interne (`authentik-server.authentik.svc:9000`) |
| `argocd` | OAuth2/OIDC natif (sans dex), client `argocd` (`infra/argocd/values.yaml`) | groupe `cf-admin` → `role:admin` | public (`auth.mydomain2.fr`, issuer vérifié) |
| `radarr` | OAuth2/OIDC natif (Radarr >= 7), client `radarr` (`media-stack/radarr.yaml`), un seul utilisateur autorisé (comparé au `sub` : provider en sub_mode `user_email`, authentik envoyant `email_verified: false`) | groupe `cf-admin` | public |
| `pelican` | OAuth2/OIDC via le fournisseur « Authentik » intégré au Panel, client `pelican` (`pelican/panel.yaml`), réservé au propriétaire (les joueurs gardent le login Pelican). Pas de liaison/création auto par e-mail : le compte est lié depuis le profil Pelican (onglet OAuth) | groupe `cf-admin` | public |
| Prowlarr / Sonarr | pas d'OIDC (Sonarr 4, Prowlarr 3) : auth `External`, seule connexion = Cloudflare Access via l'IdP authentik | politique Access `Login` | — |

Les applications restent aussi derrière Cloudflare Access quand elles y étaient : authentik remplace le
formulaire de connexion de l'app, pas Access.

## Ajouter une application OIDC

1. authentik : provider OAuth2 (confidentiel, redirect URI **strict**, flow d'autorisation implicite, scopes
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
5. Ne jamais activer une liaison ou création de compte **par e-mail** (Pelican `SHOULD_LINK/CREATE_MISSING_USERS`) :
   authentik envoie `email_verified: false` et le flow de paramètres utilisateur permet de changer son e-mail,
   donc un utilisateur pourrait prendre le compte d'un autre. Lier par le `sub` (liaison depuis le profil de l'app).

## Secours

- Lien de connexion à usage unique pour un compte (si MFA perdu ou authentik refuse la connexion) :
  `kubectl exec -n authentik deploy/authentik-worker -- ak create_recovery_key 10 akadmin`
- Grafana sans authentik : `https://grafana.mydomain.fr/login?disableAutoLogin=true` (compte `grafana-admin`).
- Pelican sans authentik : le formulaire e-mail/mot de passe du Panel reste actif.
- ArgoCD sans authentik : formulaire « Log in » de la page de connexion (compte `admin` local, toujours actif).
