#!/usr/bin/env bash
# StorageClass dynamique sur EFS : local-path-provisioner en mode systeme de fichiers partage.
# A lancer sur node-1 (kubectl configure).
set -euo pipefail
sudo mkdir -p /mnt/efs/k8s /mnt/efs/backups/etcd
V=$(curl -s https://api.github.com/repos/rancher/local-path-provisioner/releases/latest | grep tag_name | cut -d'"' -f4)
echo "local-path-provisioner $V"
kubectl apply -f "https://raw.githubusercontent.com/rancher/local-path-provisioner/$V/deploy/local-path-storage.yaml" | tail -3
kubectl -n local-path-storage patch configmap local-path-config --type merge \
  -p '{"data":{"config.json":"{\"sharedFileSystemPath\":\"/mnt/efs/k8s\"}"}}'
kubectl -n local-path-storage rollout restart deploy local-path-provisioner
kubectl -n local-path-storage rollout status deploy local-path-provisioner --timeout=180s
kubectl patch storageclass local-path \
  -p '{"metadata":{"annotations":{"storageclass.kubernetes.io/is-default-class":"true"}}}'
kubectl get storageclass
