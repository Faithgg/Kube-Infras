#!/usr/bin/env bash
# Construit l'image kube-app:<version> dans le cluster et la pousse dans le registry prive.
# Usage (sur kube-1) : bash ~/kq/scripts/build-app.sh 1.0.0 [branche|tag|commit]
set -euo pipefail
TAG="${1:?usage: build.sh <version> [ref git]}"
REF="${2:-main}"
JOB_URL=https://raw.githubusercontent.com/Faithgg/Kube-Infras/main/k8s/build/kube-app-build-job.yaml
JOB=$(curl -fsSL "$JOB_URL" | sed -e "s/__TAG__/$TAG/" -e "s/__REF__/$REF/" \
      | kubectl create -f - -o name)
echo "$JOB lance : registry.51-24-207-119.sslip.io/kube-app:$TAG (ref $REF)"
kubectl -n kube-app wait --for=condition=complete "$JOB" --timeout=20m &
WAIT=$!
kubectl -n kube-app logs -f "$JOB" --pod-running-timeout=5m 2>/dev/null | tail -n 20 || true
wait $WAIT && echo "Image kube-app:$TAG poussee"
