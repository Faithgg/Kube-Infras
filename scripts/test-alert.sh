#!/usr/bin/env bash
# Envoie une fausse alerte a Alertmanager pour verifier la chaine jusqu'a Discord.
# A lancer sur node-1. L'alerte se resout seule apres 2 min (message "Resolu" sur Discord
# environ 5 min plus tard, au prochain group_interval).
set -euo pipefail
NS=monitoring
AM=http://monitoring-kube-prometheus-alertmanager.$NS:9093
END=$(date -u -d '+2 min' +%Y-%m-%dT%H:%M:%SZ)
BODY='[{"labels":{"alertname":"TestKubeQuest","severity":"warning","namespace":"monitoring"},"annotations":{"summary":"Alerte de test envoyee par scripts/test-alert.sh : la chaine Prometheus -> Alertmanager -> Discord fonctionne."},"endsAt":"'"$END"'"}]'
kubectl -n $NS run "alert-test-$RANDOM" --rm -i --restart=Never --quiet --image=curlimages/curl -- \
  -s -o /dev/null -w 'HTTP %{http_code}\n' -X POST -H 'Content-Type: application/json' -d "$BODY" "$AM/api/v2/alerts"
echo "Alerte TestKubeQuest envoyee : elle doit apparaitre dans le salon Discord sous ~30 s."
