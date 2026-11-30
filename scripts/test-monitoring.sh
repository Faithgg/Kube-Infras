#!/usr/bin/env bash
# Verifie la chaine d'observabilite de bout en bout. A lancer sur node-1.
set -uo pipefail
NS=monitoring
ok() { echo "OK   $*"; }
ko() { echo "FAIL $*"; FAIL=1; }
FAIL=0

kubectl top nodes >/dev/null 2>&1 && ok "metrics-server (kubectl top nodes)" || ko "metrics-server"

# Requete Prometheus depuis un pod ephemere
# kubectl run --rm -i perd parfois la sortie du pod ("couldn't attach") : jusqu'a 3 essais
curlpod() { local out i; for i in 1 2 3; do
  out=$(kubectl -n $NS run "q-$RANDOM" --rm -i --restart=Never --quiet --image=curlimages/curl -- -sG "$@" 2>/dev/null)
  [ -n "$out" ] && { echo "$out"; return; }; done; }
q() { curlpod "http://monitoring-kube-prometheus-prometheus.$NS:9090/api/v1/query" --data-urlencode "query=$1"; }

UP=$(q 'count(up == 1)'); echo "$UP" | grep -q '"result":\[{' && ok "Prometheus repond : $UP" || ko "Prometheus : $UP"
DOWN=$(q 'up == 0'); echo "$DOWN" | grep -q '"result":\[\]' && ok "aucune cible DOWN" || ko "cibles DOWN : $DOWN"
EFS=$(q 'efs:used_bytes'); echo "$EFS" | grep -q '"result":\[{' && ok "metrique EFS : $EFS" || ko "metrique EFS absente : $EFS"

# Logs : Loki doit connaitre des streams du namespace kube-system
LOGS=$(curlpod "http://loki.$NS:3100/loki/api/v1/label/namespace/values")
echo "$LOGS" | grep -q kube-system && ok "Loki recoit des logs : $LOGS" || ko "Loki : $LOGS"

CODE=$(curl -s -o /dev/null -w '%{http_code}' https://grafana.51-24-207-119.sslip.io/login)
[ "$CODE" = 200 ] && ok "Grafana en HTTPS (certificat valide)" || ko "Grafana HTTPS : code $CODE"

BK=$(q 'time() - max(etcd_backup_last_success_timestamp_seconds)'); echo "$BK" | grep -q '"result":\[{' && ok "metrique sauvegarde etcd : $BK" || ko "metrique sauvegarde etcd absente : $BK"

echo; sudo du -sh /mnt/efs/k8s/* 2>/dev/null | sort -h | tail -5
exit $FAIL
