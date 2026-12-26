[← Sommaire](../README.md)

# Jellyfin

`https://stream.mydomain2.fr` (LAN sans Internet : `http://192.168.1.200:31788`). Config et base dans
`/srv/jellyfin/config`, sauvegardées chaque nuit par restic (cf. [Backup](../backup.md)). La base est en SQLite :
la copie nocturne est faite à chaud, une copie **pod arrêté** est préférable avant une montée de version.

## Passage de 10.11 à 12

La migration de la base est **irréversible** : une version 10.11 ne sait pas relire une config migrée.
Au premier démarrage, l'initContainer `backup-before-12` :

1. copie `/srv/jellyfin/config` dans `/srv/jellyfin/config-10.11.11` (Jellyfin arrêté) ;
2. déplace les plugins compilés pour 10.11 dans `/srv/jellyfin/plugins-10.11.11`. Leurs réglages
   (`plugins/configurations`) restent en place. Plusieurs plugins portent le même numéro de version pour 10.11
   et 12 : la mise à jour automatique ne les remplacerait pas.

Il ne fait plus rien aux démarrages suivants.

```bash
kubectl -n media logs deploy/jellyfin -c backup-before-12   # « copie terminée »
kubectl -n media logs deploy/jellyfin -c jellyfin -f        # migrations ; ne pas arrêter le pod
```

Ensuite :

- Tableau de bord → Extensions : réinstaller les plugins, redémarrer, comparer les réglages :
  `diff -r /srv/jellyfin/config-10.11.11/plugins/configurations /srv/jellyfin/config/plugins/configurations`
- Tableau de bord → Lecture : l'accélération matérielle doit toujours être « Nvidia NVENC » (des mises à jour vers
  la 12 l'ont remise à « Aucune », [jellyfin#18584](https://github.com/jellyfin/jellyfin/issues/18584))
- Lancer une analyse complète des médiathèques : les versions multiples d'un même film semblent absentes jusque-là

## Vérifier NVENC

```bash
kubectl -n media exec deploy/jellyfin -c jellyfin -- nvidia-smi
kubectl -n media exec deploy/jellyfin -c jellyfin -- /usr/lib/jellyfin-ffmpeg/ffmpeg -hide_banner -loglevel error \
  -f lavfi -i testsrc2=s=1920x1080:d=5 -pix_fmt yuv420p -c:v h264_nvenc -f null - && echo NVENC OK
```

## Retour à 10.11

ArgoCD (`selfHeal`) relance le pod si on le met à 0 : préparer d'abord le dossier (le pod en cours garde
l'ancien ouvert), puis merger le revert de la PR.

```bash
cd /srv/jellyfin && mv config config-12 && cp -a config-10.11.11 config
```

Tout ce qui a été fait depuis la mise à jour (lectures, comptes) est perdu. Si le pod redémarre en 12 entre les
deux étapes, il migre la copie restaurée : refaire alors la copie.

## Nettoyage

Une fois la mise à jour validée : retirer l'initContainer et le volume `srv-jellyfin` du manifest, puis supprimer
`config-10.11.11` et `plugins-10.11.11` dans `/srv/jellyfin`.
