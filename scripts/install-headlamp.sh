#!/usr/bin/env bash
# Dashboard Kubernetes : Headlamp, en HTTPS. A lancer sur node-1 depuis ~/kq. Idempotent.
set -euo pipefail
cd "$(dirname "$0")/.."
NS=headlamp
HL_VER=0.46.0   # validee sur le cluster le 2026-11-29
HOST=headlamp.51-24-207-119.sslip.io

kubectl get clusterissuer letsencrypt-prod >/dev/null || { echo "ClusterIssuer letsencrypt-prod absent (cert-manager)" >&2; exit 1; }
helm repo add headlamp https://kubernetes-sigs.github.io/headlamp/ >/dev/null
helm repo update headlamp >/dev/null

kubectl create namespace $NS --dry-run=client -o yaml | kubectl apply -f -
kubectl label namespace $NS app.kubernetes.io/part-of=kubequest --overwrite >/dev/null
helm upgrade --install headlamp headlamp/headlamp --version $HL_VER -n $NS \
  -f helm-values/headlamp.yaml --wait --timeout 5m
kubectl apply -f k8s/headlamp/

echo; kubectl -n $NS get pods,ingress
echo; kubectl -n $NS get certificate headlamp-tls
echo
echo "Headlamp : https://$HOST"
echo "Jeton lecture seule (8 h) : kubectl -n $NS create token headlamp-viewer --duration=8h"
echo "Jeton admin (1 h)         : kubectl -n $NS create token headlamp-admin --duration=1h"
