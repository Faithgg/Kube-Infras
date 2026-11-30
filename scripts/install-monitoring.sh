#!/usr/bin/env bash
# Observabilite (KQ-70 -> 72) : metrics-server, Prometheus + Grafana + Alertmanager, Loki + Alloy.
# A lancer sur node-1 (kubectl + helm configures), depuis la copie du depot (/home/ssm-user/kq).
# Idempotent : relancer le script met a jour les releases.
set -euo pipefail
cd "$(dirname "$0")/.."
NS=monitoring
V=helm-values
# Versions validees sur le cluster le 2026-11-20
MS_VER=3.14.0 KPS_VER=93.6.0 LOKI_VER=21.4.2 ALLOY_VER=1.16.0

# 1. Prerequis : StorageClass par defaut (Prometheus et Loki ont un PVC sur EFS)
if ! kubectl get storageclass -o jsonpath='{.items[?(@.metadata.annotations.storageclass\.kubernetes\.io/is-default-class=="true")].metadata.name}' | grep -q .; then
  echo "Aucune StorageClass par defaut : lancer d'abord scripts/install-storage.sh" >&2
  exit 1
fi
kubectl get clusterissuer letsencrypt-prod >/dev/null || { echo "ClusterIssuer letsencrypt-prod absent (cert-manager)" >&2; exit 1; }

helm repo add metrics-server https://kubernetes-sigs.github.io/metrics-server/ >/dev/null
helm repo add prometheus-community https://prometheus-community.github.io/helm-charts >/dev/null
helm repo add grafana https://grafana.github.io/helm-charts >/dev/null
helm repo add grafana-community https://grafana-community.github.io/helm-charts >/dev/null
helm repo update >/dev/null

# 2. metrics-server (KQ-70)
helm upgrade --install metrics-server metrics-server/metrics-server --version $MS_VER -n kube-system \
  -f $V/metrics-server.yaml --wait --timeout 5m

# 3. Namespace + mot de passe Grafana (genere une seule fois, jamais dans le depot)
kubectl create namespace $NS --dry-run=client -o yaml | kubectl apply -f -
if ! kubectl -n $NS get secret grafana-admin >/dev/null 2>&1; then
  kubectl -n $NS create secret generic grafana-admin \
    --from-literal=admin-user=admin \
    --from-literal=admin-password="$(openssl rand -base64 18)"
fi
# Notifications Discord (optionnelles) : actives seulement si le Secret du webhook existe.
# Sans lui, Alertmanager tourne sans envoyer de notification. Voir docs/alerting.md
AM_EXTRA=()
if kubectl -n $NS get secret alertmanager-discord >/dev/null 2>&1; then
  AM_EXTRA=(-f $V/alertmanager-discord.yaml)
  echo "Notifications Discord : activees"
else
  echo "Notifications Discord : desactivees (secret $NS/alertmanager-discord absent)"
fi

# 4. Prometheus + Grafana + Alertmanager (KQ-71)
helm upgrade --install monitoring prometheus-community/kube-prometheus-stack --version $KPS_VER -n $NS \
  -f $V/monitoring.yaml "${AM_EXTRA[@]}" --wait --timeout 10m

# 5. Logs (KQ-72) : Loki (chart communautaire depuis mars 2026) + Alloy
helm upgrade --install loki grafana-community/loki --version $LOKI_VER -n $NS -f $V/loki.yaml --wait --timeout 10m
helm upgrade --install alloy grafana/alloy --version $ALLOY_VER -n $NS -f $V/alloy.yaml --wait --timeout 5m

# Tableau de bord du projet (charge par le sidecar Grafana)
kubectl apply -f k8s/monitoring/

# 6. Verifications
echo; helm list -n $NS; helm list -n kube-system | grep metrics-server
echo; kubectl -n $NS get pods -o wide
echo; kubectl -n $NS get pvc
echo; kubectl top nodes || echo "kubectl top pas encore pret (attendre ~1 min)"
echo; kubectl -n $NS get certificate grafana-tls
echo
echo "Grafana : https://grafana.51-24-207-119.sslip.io  (utilisateur admin)"
echo "Mot de passe : kubectl -n $NS get secret grafana-admin -o jsonpath='{.data.admin-password}' | base64 -d; echo"
