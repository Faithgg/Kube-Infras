#!/usr/bin/env bash
# Verifie qu'un volume survit a la suppression du pod ET a son deplacement sur un autre noeud.
set -euo pipefail
cd "$(dirname "$0")/.."
pod() { # $1 = nom du noeud
cat <<YAML | kubectl apply -f -
apiVersion: v1
kind: Pod
metadata:
  name: pvc-test
spec:
  nodeSelector:
    kubernetes.io/hostname: $1
  terminationGracePeriodSeconds: 1
  containers:
    - name: c
      image: busybox:1.36
      command: [ sh, -c, "echo ecrit depuis $1 >> /data/log; sleep 3600" ]
      volumeMounts:
        - { name: d, mountPath: /data }
  volumes:
    - name: d
      persistentVolumeClaim: { claimName: pvc-test }
YAML
}
kubectl apply -f k8s/test/pvc-test.yaml
pod node-2
kubectl wait --for=condition=Ready pod/pvc-test --timeout=180s
kubectl get pvc pvc-test
kubectl delete pod pvc-test --wait
pod node-3
kubectl wait --for=condition=Ready pod/pvc-test --timeout=180s
echo "--- contenu du volume (2 lignes attendues) ---"
kubectl exec pvc-test -- cat /data/log
kubectl delete pod pvc-test --wait
kubectl delete -f k8s/test/pvc-test.yaml
echo "--- usage EFS ---"
sudo du -sh /mnt/efs
