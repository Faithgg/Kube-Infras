# Base MySQL : persistance, sauvegarde, restauration

## Ce qui protège les données

| Risque | Protection |
|---|---|
| Redémarrage d'un pod, arrêt des nœuds à 21h | Données sur un volume EFS (`datadir`, 5 Go), indépendant des nœuds |
| MySQL bloqué `OFFLINE` après l'arrêt complet | CronJob `kube-app-db-guard` (toutes les 5 min) : `rebootClusterFromCompleteOutage()` |
| Table supprimée, données corrompues, mauvaise migration | **Sauvegarde quotidienne** `kube-app-db-backup`, 7 jours conservés |
| Cluster détruit (`reset.yml`) | Les sauvegardes sont dans un dossier **fixe** d'EFS (`/mnt/efs/backups/mysql`), non touché par le reset |
| Sauvegarde qui échoue sans que personne ne le voie | Alertes Grafana `MysqlBackupTooOld` et `MysqlBackupNeverSucceeded` |

## Sauvegarde

- **Quand :** chaque jour à 20h00 (heure de Paris), avant l'arrêt de 21h. Si le cluster était
  éteint, la sauvegarde manquée est rattrapée au démarrage suivant.
- **Quoi :** le schéma `app` avec `util.dumpSchemas` de MySQL Shell, une copie cohérente et compressée.
  Les comptes MySQL ne sont pas sauvegardés : le Job de migration de l'application les recrée.
- **Où :** `/mnt/efs/backups/mysql/app-AAAAMMJJ-HHMMSS/` sur EFS, avec un volume `PersistentVolume`
  en `Retain` et des annotations Argo CD `Prune=false,Delete=false`.
- **Rotation :** les 7 dernières sauvegardes complètes sont gardées. Une sauvegarde ratée est supprimée.
- **Code :** `k8s/kube-app-db-backup/`, déployé par Argo CD (`gitops/apps/kube-app-db-backup.yaml`).
  Le dossier sur EFS est créé par Ansible (uid 27 = mysql).

Lancer une sauvegarde tout de suite :
```bash
kubectl -n kube-app create job --from=cronjob/kube-app-db-backup backup-manuel-$(date +%H%M)
kubectl -n kube-app logs -f job/backup-manuel-$(date +%H%M)
```

## Restauration

Tout passe par `scripts/restore-db.sh`, lancé sur kube-1. Le script crée un Pod temporaire qui monte
le volume des sauvegardes **en lecture seule**.

```bash
bash ~/kq/scripts/restore-db.sh --list                 # sauvegardes disponibles
bash ~/kq/scripts/restore-db.sh --test                 # test SANS RISQUE sur la dernière
bash ~/kq/scripts/restore-db.sh --real app-20261211-200000 --confirm   # vraie restauration
```

- `--test` charge la sauvegarde dans un schéma à part (`app_restore_test`), affiche pour chaque table
  le nombre de lignes dans `app` et dans la copie, puis supprime la copie. La base de production
  n'est pas touchée.
- `--real` charge la sauvegarde dans `app_restore_tmp`, puis bascule toutes les tables en **une seule
  instruction** `RENAME TABLE`, qui est atomique. L'application ne s'arrête pas : elle voit l'ancienne
  base, puis la nouvelle, jamais un état intermédiaire. Pas besoin de toucher au Deployment, qu'Argo CD
  remettrait de toute façon à l'état de Git.
- Pendant le chargement, `local_infile` est activé, puis remis à `OFF` à la fin, même en cas d'échec.

## Validation

Validé le 2026-12-11 sur le cluster :

| Vérification | Résultat |
|---|---|
| Ansible `--tags kube-app,monitoring` | `failed=0`, dossier `/mnt/efs/backups/mysql` créé |
| Application Argo CD `kube-app-db-backup` | `Synced` / `Healthy`, PV `Retain` lié au PVC |
| Sauvegarde manuelle (`create job --from=cronjob/…`) | `Complete` : 1 schéma, 6 tables, 15 lignes, 160 Ko |
| `restore-db.sh --test` | 6 tables rechargées, mêmes nombres de lignes que la production (`counters : 10 / 10`), schéma de test supprimé : `TEST OK` |

Pièges rencontrés (image de l'opérateur lancée en uid 27) :
- `HOME=/mysqlsh` n'est pas inscriptible : MySQL Shell ne peut ni écrire son journal ni créer
  `.mylogin.cnf`. On utilise `HOME=/tmp/mysqlsh` et `--save-passwords=never`.
- `--passwords-from-stdin` écrit une invite « Please provide the password » collée à la ligne
  suivante, et la sortie se termine par un retour chariot. L'état du membre est donc extrait
  avec `grep -oE 'ONLINE|OFFLINE|…'`, et l'invite est retirée des journaux avec `sed`.
