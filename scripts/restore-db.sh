#!/usr/bin/env bash
# Restauration de la base de l'application (schema "app") depuis une sauvegarde du CronJob
# kube-app-db-backup (dossiers /mnt/efs/backups/mysql/app-AAAAMMJJ-HHMMSS).
#
#   bash scripts/restore-db.sh --list               liste les sauvegardes
#   bash scripts/restore-db.sh --test [dossier]     TEST sans risque : charge la sauvegarde dans
#                                                    un schema a part (app_restore_test), compare
#                                                    les tables avec "app", puis le supprime
#   bash scripts/restore-db.sh --real dossier --confirm
#                                                    VRAIE restauration : charge la sauvegarde a
#                                                    part, puis bascule toutes les tables d'un coup
#                                                    (RENAME TABLE atomique, sans arreter l'appli)
#
# Sans dossier, --test prend la derniere sauvegarde. A lancer sur kube-1 (kubectl configure).
# Un Pod temporaire (image de l'operateur, qui contient mysqlsh) monte le volume des sauvegardes.
set -euo pipefail
NS=kube-app
POD=kube-app-db-restore
IMAGE=registry.51-24-207-119.sslip.io/mysql/community-operator:26.10.0-2.3.2

usage() { sed -n '2,13p' "$0" | sed 's/^# \{0,1\}//'; exit 1; }
MODE=${1:-}; DUMP=${2:-}; CONFIRM=${3:-}
case "$MODE" in
  --list|--test) ;;
  --real) [ -n "$DUMP" ] && [ "$CONFIRM" = --confirm ] || { echo "--real exige un dossier et --confirm" >&2; usage; } ;;
  *) usage ;;
esac

# Script execute DANS le Pod (variables MODE et DUMP passees en environnement)
read -r -d '' INNER <<'EOF' || true
set -euo pipefail
mkdir -p "$MYSQLSH_USER_CONFIG_HOME"
msh() { printf '%s\n' "$DB_PASSWORD" | mysqlsh --js --passwords-from-stdin --save-passwords=never --uri "$DB_USER@$DB_HOST:3306" -e "$1" 2>&1 | sed -u "s/^Please provide the password[^:]*: //"; }
if [ "$MODE" = --list ]; then
  for d in $(ls -1d /backup/app-* 2>/dev/null | sort); do
    [ -f "$d/@.done.json" ] && ok=complete || ok=INCOMPLETE
    echo "$(basename "$d")  $(du -sh "$d" | cut -f1)  $ok"
  done
  exit 0
fi
DIR=/backup/${DUMP:-$(ls -1 /backup | grep '^app-' | sort | tail -1)}
[ -f "$DIR/@.done.json" ] || { echo "Sauvegarde absente ou incomplete : $DIR"; exit 1; }
[ "$MODE" = --test ] && TARGET=app_restore_test || TARGET=app_restore_tmp
echo "Sauvegarde : $DIR  ->  schema $TARGET"

# loadDump lit les fichiers via LOAD DATA LOCAL : autorise le temps de la restauration seulement
msh "session.runSql('SET GLOBAL local_infile = ON')"
trap 'msh "session.runSql(\"SET GLOBAL local_infile = OFF\")" >/dev/null 2>&1 || true' EXIT
msh "session.runSql('DROP SCHEMA IF EXISTS \`$TARGET\`')"
msh "util.loadDump('$DIR', {schema: '$TARGET', threads: 2, progressFile: '', loadUsers: false, showProgress: false})"

echo; echo "Comparaison des tables (lignes dans app / dans $TARGET) :"
msh "
var t = session.runSql(\"SELECT table_name FROM information_schema.tables WHERE table_schema = '$TARGET' ORDER BY 1\").fetchAll();
for (var i = 0; i < t.length; i++) {
  var n = t[i][0];
  var a = session.runSql('SELECT COUNT(*) FROM \`app\`.\`' + n + '\`').fetchOne()[0];
  var b = session.runSql('SELECT COUNT(*) FROM \`$TARGET\`.\`' + n + '\`').fetchOne()[0];
  print('  ' + n + ' : ' + a + ' / ' + b + '\n');
}
print(t.length + ' tables restaurees\n');"

if [ "$MODE" = --test ]; then
  msh "session.runSql('DROP SCHEMA \`$TARGET\`')"
  echo "TEST OK : sauvegarde lisible et restaurable (schema de test supprime)"
else
  # Bascule atomique : app -> app_old, app_restore_tmp -> app, en UNE instruction
  msh "
session.runSql('DROP SCHEMA IF EXISTS app_old');
session.runSql('CREATE SCHEMA app_old');
var cur = session.runSql(\"SELECT table_name FROM information_schema.tables WHERE table_schema = 'app'\").fetchAll();
var neu = session.runSql(\"SELECT table_name FROM information_schema.tables WHERE table_schema = '$TARGET'\").fetchAll();
var r = [];
for (var i = 0; i < cur.length; i++) r.push('\`app\`.\`' + cur[i][0] + '\` TO \`app_old\`.\`' + cur[i][0] + '\`');
for (var i = 0; i < neu.length; i++) r.push('\`$TARGET\`.\`' + neu[i][0] + '\` TO \`app\`.\`' + neu[i][0] + '\`');
session.runSql('RENAME TABLE ' + r.join(', '));
session.runSql('DROP SCHEMA \`$TARGET\`');
session.runSql('DROP SCHEMA app_old');
print('Bascule faite : ' + neu.length + ' tables restaurees dans app\\n');"
  echo "RESTAURATION OK"
fi
EOF

cleanup() { kubectl -n "$NS" delete pod "$POD" --ignore-not-found --wait=false >/dev/null; }
trap cleanup EXIT

kubectl -n "$NS" delete pod "$POD" --ignore-not-found >/dev/null
kubectl -n "$NS" apply -f - >/dev/null <<YAML
apiVersion: v1
kind: Pod
metadata:
  name: $POD
  labels: { app.kubernetes.io/name: kube-app-db-restore, app.kubernetes.io/part-of: kubequest }
spec:
  restartPolicy: Never
  imagePullSecrets: [{ name: registry-cred }]
  securityContext: { runAsNonRoot: true, runAsUser: 27, runAsGroup: 27, seccompProfile: { type: RuntimeDefault } }
  containers:
    - name: restore
      image: $IMAGE
      command: [bash, -c, $(printf '%s' "$INNER" | python3 -c 'import json,sys; print(json.dumps(sys.stdin.read()))')]
      env:
        - { name: MODE, value: "$MODE" }
        - { name: DUMP, value: "$DUMP" }
        - { name: DB_HOST, value: kube-app-db-0.kube-app-db-instances.kube-app.svc.cluster.local }
        - { name: MYSQLSH_USER_CONFIG_HOME, value: /tmp/mysqlsh }
        - { name: HOME, value: /tmp/mysqlsh }
        - name: DB_USER
          valueFrom: { secretKeyRef: { name: mysql-root, key: rootUser } }
        - name: DB_PASSWORD
          valueFrom: { secretKeyRef: { name: mysql-root, key: rootPassword } }
      resources: { requests: { cpu: 50m, memory: 128Mi }, limits: { memory: 512Mi } }
      securityContext: { allowPrivilegeEscalation: false, capabilities: { drop: [ALL] } }
      volumeMounts: [{ name: backup, mountPath: /backup, readOnly: true }]
  volumes:
    - name: backup
      persistentVolumeClaim: { claimName: kube-app-db-backup }
YAML

echo "== Pod de restauration lance, attente du resultat"
kubectl -n "$NS" wait --for=jsonpath='{.status.phase}'=Succeeded pod/"$POD" --timeout=600s >/dev/null 2>&1 || true
kubectl -n "$NS" logs "$POD"
PHASE=$(kubectl -n "$NS" get pod "$POD" -o jsonpath='{.status.phase}')

[ "$PHASE" = Succeeded ] || { echo "ECHEC (pod en phase $PHASE)" >&2; exit 1; }
