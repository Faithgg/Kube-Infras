# Runbook — sauvegarde et restauration etcd (KQ-51)

etcd contient tout l'état du cluster : objets Kubernetes, Secrets, ConfigMaps, déploiements.
Les **données des volumes** (PVC sur `/mnt/efs/k8s`) ne sont pas dans etcd : elles restent sur EFS.

## 1. Sauvegarde automatique

| Élément | Valeur |
|---|---|
| Script | `/usr/local/bin/backup-etcd.sh` sur kube-1 (source : `scripts/backup-etcd.sh`) |
| Déclenchement | timer systemd `backup-etcd.timer`, tous les jours à 20h30 (Paris) ; `Persistent=true` : une sauvegarde manquée (cluster éteint) est rattrapée au démarrage suivant. Le service attend 60 s après le boot, réessaie toutes les 2 min en cas d'échec (4 fois max), et le script copie sur EFS avec 5 essais |
| Destination | `/mnt/efs/backups/etcd/etcd-AAAA-MM-JJ-HHMM.db`, 7 dernières conservées |
| Supervision | métriques `etcd_backup_*` (collecteur textfile de node-exporter), alerte `EtcdBackupTooOld` au-delà de 26 h, panneau « Dernière sauvegarde etcd » dans Grafana |
| Installation / mise à jour | Ansible, rôle `etcd_backup` : `ansible-playbook site.yml --tags etcd-backup` (inclus dans `~/kq/kubequest.sh install`) |

Commandes utiles (kube-1) :
```bash
systemctl list-timers backup-etcd.timer        # prochaine exécution
sudo systemctl start backup-etcd.service       # sauvegarde immédiate
sudo ls -lh /mnt/efs/backups/etcd/
sudo etcdutl snapshot status /mnt/efs/backups/etcd/<fichier>.db -w table
cat /var/lib/node_exporter/textfile/etcd_backup.prom
```

## 2. Tester une sauvegarde sans toucher au cluster

```bash
cd ~/kq && sudo ./scripts/test-restore-etcd.sh
```
Le script crée un ConfigMap témoin, sauvegarde, supprime le témoin, restaure la sauvegarde
dans `/var/tmp/etcd-restore-test`, y démarre un etcd temporaire (127.0.0.1:23790) et vérifie
que le témoin est revenu. Le vrai etcd n'est jamais arrêté. À refaire après chaque changement
du script de sauvegarde ou de version d'etcd.

## 3. Restauration réelle (cluster cassé ou données perdues)

> ⚠️ Tout ce qui a été créé **après** la sauvegarde est perdu. Le cluster est indisponible
> pendant l'opération (~5 min). Faire d'abord un **snapshot EBS de kube-1** (console EC2 →
> Snapshots → *Create snapshot*, type *Instance*, description `avant restauration etcd`).

Sur kube-1, en root (`sudo -i`) :

```bash
# 0. Choisir la sauvegarde et vérifier qu'elle est saine
ls -lt /mnt/efs/backups/etcd/
SNAP=/mnt/efs/backups/etcd/etcd-AAAA-MM-JJ-HHMM.db
etcdutl snapshot status "$SNAP" -w table

# 1. Relever le nom et l'adresse du membre etcd (normalement kube-1 / 10.0.0.140)
grep -E -- '--(name|initial-advertise-peer-urls|initial-cluster)=' /etc/kubernetes/manifests/etcd.yaml

# 2. Arrêter le control plane : kubelet arrête les static pods dont le manifest disparaît
mkdir -p /root/manifests-stop && mv /etc/kubernetes/manifests/*.yaml /root/manifests-stop/
watch crictl ps          # attendre qu'etcd et kube-apiserver aient disparu, puis Ctrl+C

# 3. Mettre de côté les données actuelles (ne pas supprimer)
mv /var/lib/etcd /var/lib/etcd.avant-restauration-$(date +%F-%H%M)

# 4. Restaurer (mêmes valeurs qu'à l'étape 1)
etcdutl snapshot restore "$SNAP" --data-dir /var/lib/etcd \
  --name kube-1 \
  --initial-cluster kube-1=https://10.0.0.140:2380 \
  --initial-advertise-peer-urls https://10.0.0.140:2380

# 5. Redémarrer le control plane
mv /root/manifests-stop/*.yaml /etc/kubernetes/manifests/
watch crictl ps          # etcd puis kube-apiserver repartent (1-2 min)
kubectl get nodes

# 6. Resynchroniser les kubelets (sur les 3 nœuds)
systemctl restart kubelet
```

Vérifications :
```bash
kubectl get nodes                      # 3 Ready
kubectl get pods -A | grep -v Running  # rien d'anormal après quelques minutes
./scripts/test-monitoring.sh           # observabilité OK
```

**Retour arrière** si la restauration échoue : refaire l'étape 2, remettre
`/var/lib/etcd.avant-restauration-*` à la place de `/var/lib/etcd`, refaire l'étape 5.
En dernier recours : *Replace root volume* de kube-1 depuis le snapshot EBS (voir PROCESS.md § 11.2).

## Incident corrigé le 2026-11-27

Les sauvegardes de rattrapage au démarrage échouaient toutes en silence : le snapshot était pris,
mais l'écriture sur EFS échouait (`could not rename … .db.part`), EFS n'étant pas encore prêt
quelques secondes après le boot. Seules les sauvegardes de 20h30 (cluster allumé depuis longtemps)
réussissaient. Corrections : snapshot d'abord sur le disque local puis copie vers EFS avec
nouvelles tentatives, délai de 60 s et `Restart=on-failure` dans l'unité systemd, et alerte
`EtcdBackupTooOld` pour ne plus rater ce genre d'échec.

## Historique des tests

| Date | Type | Résultat |
|---|---|---|
| 2026-11-27 | test sans risque (`test-restore-etcd.sh`) | ✅ validé en 11 s : témoin retrouvé dans la copie restaurée, 1071 clés contre 1070 dans le cluster (l'écart = le témoin supprimé), namespace `monitoring`, Traefik et StorageClass présents |
| 2026-11-29 | rattrapage au démarrage (cluster éteint le 28) | ✅ sauvegarde `etcd-2026-11-29-1434.db` faite 60 s après le boot, métrique à jour, 7 fichiers conservés |
| 2026-11-30 | reconstruction à blanc par Ansible | ✅ 1re sauvegarde du nouveau cluster `etcd-2026-11-30-0937.db` faite par `site.yml` (correctif : on ignore celles de l'ancien cluster) |
| — | restauration réelle | non testée |
