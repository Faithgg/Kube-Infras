#!/usr/bin/env bash
# Sauvegarde etcd vers EFS, en gardant les 7 dernieres. A lancer en root sur node-1.
# Publie aussi l'heure et la taille de la derniere sauvegarde pour Prometheus
# (collecteur textfile de node-exporter) -> alerte EtcdBackupTooOld.
set -euo pipefail
DEST=/mnt/efs/backups/etcd
PROM_DIR=/var/lib/node_exporter/textfile
mkdir -p "$DEST" "$PROM_DIR"
FILE="$DEST/etcd-$(date +%F-%H%M).db"
LOCAL=/var/tmp/etcd-snapshot.db
# Snapshot d'abord sur le disque local : juste apres le demarrage, EFS peut refuser
# les ecritures quelques secondes ("could not rename", constate le 2026-11-27).
rm -f "$LOCAL" "$LOCAL.part"
ETCDCTL_API=3 /usr/local/bin/etcdctl --endpoints=https://127.0.0.1:2379 \
  --cacert=/etc/kubernetes/pki/etcd/ca.crt \
  --cert=/etc/kubernetes/pki/etcd/server.crt \
  --key=/etc/kubernetes/pki/etcd/server.key \
  snapshot save "$LOCAL"
# Copie vers EFS avec 5 essais espaces de 30 s
for i in 1 2 3 4 5; do
  cp "$LOCAL" "$FILE.tmp" && mv "$FILE.tmp" "$FILE" && break
  echo "copie vers EFS echouee (essai $i/5), nouvel essai dans 30 s" >&2
  rm -f "$FILE.tmp"; sleep 30
done
[ -f "$FILE" ] || { echo "ECHEC : sauvegarde non copiee sur EFS" >&2; exit 1; }
rm -f "$LOCAL"
ls -1t "$DEST"/etcd-*.db | tail -n +8 | xargs -r rm -f

# Metriques (ecriture atomique : fichier temporaire puis mv)
cat > "$PROM_DIR/etcd_backup.prom.$$" <<EOF
# HELP etcd_backup_last_success_timestamp_seconds Heure de la derniere sauvegarde etcd reussie.
# TYPE etcd_backup_last_success_timestamp_seconds gauge
etcd_backup_last_success_timestamp_seconds $(date +%s)
# HELP etcd_backup_last_size_bytes Taille de la derniere sauvegarde etcd.
# TYPE etcd_backup_last_size_bytes gauge
etcd_backup_last_size_bytes $(stat -c %s "$FILE")
# HELP etcd_backup_files Nombre de sauvegardes conservees sur EFS.
# TYPE etcd_backup_files gauge
etcd_backup_files $(ls -1 "$DEST"/etcd-*.db | wc -l)
EOF
mv "$PROM_DIR/etcd_backup.prom.$$" "$PROM_DIR/etcd_backup.prom"
