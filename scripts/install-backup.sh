#!/usr/bin/env bash
# Installe etcdctl/etcdutl (ARM64) et le timer de sauvegarde quotidienne. A lancer sur node-1.
set -euo pipefail
cd "$(dirname "$0")"
IMG=$(kubectl -n kube-system get pod -l component=etcd -o jsonpath='{.items[0].spec.containers[0].image}')
ETCD_VER=$(echo "$IMG" | sed 's/.*://; s/^v//; s/-.*//')
echo "etcd $ETCD_VER (image $IMG)"
curl -fsSL "https://github.com/etcd-io/etcd/releases/download/v${ETCD_VER}/etcd-v${ETCD_VER}-linux-arm64.tar.gz" | tar xz -C /tmp
sudo install -m 0755 /tmp/etcd-v${ETCD_VER}-linux-arm64/etcdctl /tmp/etcd-v${ETCD_VER}-linux-arm64/etcdutl /usr/local/bin/
sudo install -m 0755 backup-etcd.sh /usr/local/bin/backup-etcd.sh
sudo install -m 0644 systemd/backup-etcd.service systemd/backup-etcd.timer /etc/systemd/system/
sudo systemctl daemon-reload
sudo systemctl enable --now backup-etcd.timer
sudo /usr/local/bin/backup-etcd.sh 2>&1 | tail -2
sudo ls -lh /mnt/efs/backups/etcd
LAST=$(sudo ls -1t /mnt/efs/backups/etcd/etcd-*.db | head -1)
sudo /usr/local/bin/etcdutl snapshot status "$LAST" -w table
systemctl list-timers backup-etcd.timer --no-pager | head -3
