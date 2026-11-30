#!/usr/bin/env bash
# Test de restauration etcd SANS toucher au cluster (KQ-51).
# 1. cree un ConfigMap temoin, 2. sauvegarde etcd, 3. supprime le temoin (= perte de donnees),
# 4. restaure la sauvegarde dans un dossier a part et demarre un etcd temporaire
#    (ports 23790/23800, 127.0.0.1 seulement), 5. verifie que le temoin y est revenu.
# A lancer sur node-1 : sudo ./scripts/test-restore-etcd.sh
set -euo pipefail
[ "$EUID" -eq 0 ] || { echo "A lancer avec sudo" >&2; exit 1; }
export KUBECONFIG=/etc/kubernetes/admin.conf
START=$(date +%s)
WORK=/var/tmp/etcd-restore-test
TS=$(date +%Y%m%d-%H%M%S)
CM=restore-test-$TS
LIVE=(--endpoints=https://127.0.0.1:2379 --cacert=/etc/kubernetes/pki/etcd/ca.crt
      --cert=/etc/kubernetes/pki/etcd/server.crt --key=/etc/kubernetes/pki/etcd/server.key)
TMP=(--endpoints=http://127.0.0.1:23790)
step() { echo; echo "== $*"; }
cleanup() { [ -n "${ETCD_PID:-}" ] && kill "$ETCD_PID" 2>/dev/null; wait "${ETCD_PID:-}" 2>/dev/null; rm -rf "$WORK/data" "$WORK/etcd.log"; }
trap cleanup EXIT

step "1. Binaire etcd (meme version que le cluster) pour le serveur temporaire"
VER=$(kubectl -n kube-system get pod -l component=etcd -o jsonpath='{.items[0].spec.containers[0].image}' | sed 's/.*://; s/^v//; s/-.*//')
mkdir -p "$WORK"
if [ ! -x "$WORK/etcd-$VER" ]; then
  curl -fsSL "https://github.com/etcd-io/etcd/releases/download/v$VER/etcd-v$VER-linux-arm64.tar.gz" \
    | tar xz -C "$WORK" --strip-components=1 "etcd-v$VER-linux-arm64/etcd"
  mv "$WORK/etcd" "$WORK/etcd-$VER"
fi
echo "etcd $VER"

step "2. ConfigMap temoin default/$CM"
kubectl -n default create configmap "$CM" --from-literal=cree-le="$(date -Is)"

step "3. Sauvegarde (meme script que le timer de 20h30)"
/usr/local/bin/backup-etcd.sh
SNAP=$(ls -1t /mnt/efs/backups/etcd/etcd-*.db | head -1)
/usr/local/bin/etcdutl snapshot status "$SNAP" -w table

step "4. Suppression du temoin (simule une perte de donnees)"
kubectl -n default delete configmap "$CM"
kubectl -n default get configmap "$CM" 2>&1 | tail -1 || true

step "5. Restauration de $SNAP dans $WORK/data"
rm -rf "$WORK/data"
/usr/local/bin/etcdutl snapshot restore "$SNAP" --data-dir "$WORK/data" \
  --name restore-test --initial-cluster restore-test=http://127.0.0.1:23800 \
  --initial-advertise-peer-urls http://127.0.0.1:23800 2>&1 | tail -2

step "6. etcd temporaire sur 127.0.0.1:23790"
"$WORK/etcd-$VER" --name restore-test --data-dir "$WORK/data" \
  --listen-client-urls http://127.0.0.1:23790 --advertise-client-urls http://127.0.0.1:23790 \
  --listen-peer-urls http://127.0.0.1:23800 --initial-advertise-peer-urls http://127.0.0.1:23800 \
  --initial-cluster restore-test=http://127.0.0.1:23800 --listen-metrics-urls http://127.0.0.1:23810 \
  >"$WORK/etcd.log" 2>&1 &
ETCD_PID=$!
for _ in $(seq 30); do /usr/local/bin/etcdctl "${TMP[@]}" endpoint health >/dev/null 2>&1 && break; sleep 1; done
/usr/local/bin/etcdctl "${TMP[@]}" endpoint health

step "7. Verifications"
FAIL=0
KEY=/registry/configmaps/default/$CM
if /usr/local/bin/etcdctl "${TMP[@]}" get "$KEY" --keys-only | grep -q "$CM"; then
  echo "OK   temoin present dans la sauvegarde restauree"; else echo "FAIL temoin absent de la sauvegarde"; FAIL=1; fi
if /usr/local/bin/etcdctl "${LIVE[@]}" get "$KEY" --keys-only | grep -q "$CM"; then
  echo "FAIL temoin encore present dans le cluster"; FAIL=1; else echo "OK   temoin absent du cluster (bien supprime)"; fi
N_TMP=$(/usr/local/bin/etcdctl "${TMP[@]}" get /registry --prefix --keys-only | grep -c .)
N_LIVE=$(/usr/local/bin/etcdctl "${LIVE[@]}" get /registry --prefix --keys-only | grep -c .)
echo "     cles /registry : sauvegarde=$N_TMP, cluster=$N_LIVE"
for k in /registry/namespaces/monitoring /registry/deployments/traefik/traefik /registry/storageclasses/local-path; do
  /usr/local/bin/etcdctl "${TMP[@]}" get "$k" --keys-only | grep -q . && echo "OK   $k" || { echo "FAIL $k"; FAIL=1; }
done

echo; echo "Duree totale : $(( $(date +%s) - START )) s"
[ $FAIL -eq 0 ] && echo "RESULTAT : restauration etcd validee" || echo "RESULTAT : ECHEC"
exit $FAIL
