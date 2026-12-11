#!/usr/bin/env bash
# Point d'entree UNIQUE du projet KubeQuest (groupe 47). A lancer sur kube-1, en ssm-user
# (session Session Manager), depuis la copie du depot : ~/kq/kubequest.sh <commande>
#
#   install          tout installer : prerequis, cles SSH, cluster + plateforme (Ansible), etat
#   update           recuperer GitHub et reappliquer Ansible (idempotent : ne change que l'ecart)
#   status           etat du cluster : noeuds, pods en erreur, applications Argo CD, sauvegardes
#   access           adresses des interfaces et identifiants (Grafana, Argo CD, Headlamp)
#   test             tous les tests : stockage, observabilite, restauration MySQL et etcd
#   backup           sauvegarde MySQL immediate
#   build <version>  construire l'image ARM64 de l'application et la pousser dans le registry
#   reset            DETRUIRE le cluster (demande une confirmation), avant un "install" propre
#
# Seule etape impossible a automatiser : la premiere fois, chaque worker doit autoriser la cle
# SSH d'Ansible (pas encore d'acces SSH a ce moment). Le script le detecte et donne la commande.
set -euo pipefail
KQ="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
IP_DASH=51-24-207-119
export KUBECONFIG="${KUBECONFIG:-$HOME/.kube/config}"

title() { printf '\n\033[1;34m== %s\033[0m\n' "$*"; }
ok()    { printf '\033[32mOK\033[0m   %s\n' "$*"; }
ko()    { printf '\033[31mKO\033[0m   %s\n' "$*"; }
usage() { sed -n '2,17p' "$0" | sed 's/^# \{0,1\}//'; exit "${1:-0}"; }

sync_repo() {
  title "Recuperation du depot depuis GitHub"
  git -C "$KQ" pull --ff-only
  git -C "$KQ" log --oneline -1
}

prerequisites() {
  title "Prerequis sur kube-1 : Ansible et cle SSH"
  if ! command -v ansible-playbook >/dev/null; then
    sudo dnf install -y -q ansible-core || { sudo dnf install -y -q python3-pip; python3 -m pip install --user -q ansible-core; }
  fi
  [ -f ~/.ssh/id_ed25519 ] || ssh-keygen -q -t ed25519 -N '' -C ansible@kube-1 -f ~/.ssh/id_ed25519
  # cle publique + script d'autorisation sur EFS, visible par les 3 noeuds
  sudo cp ~/.ssh/id_ed25519.pub /mnt/efs/ansible.pub
  sudo cp "$KQ/ansible/authorize-key.sh" /mnt/efs/authorize-key.sh
  bash "$KQ/ansible/authorize-key.sh" >/dev/null     # kube-1 lui-meme
  ansible --version | head -1
}

check_nodes_reachable() {
  title "Acces SSH d'Ansible aux 3 noeuds"
  cd "$KQ/ansible"
  local out failed
  out=$(ansible all -m ping -o 2>&1 || true)
  failed=$(echo "$out" | grep -v SUCCESS | grep -oE '^kube-[0-9]+' | sort -u || true)
  if [ -n "$failed" ]; then
    for n in $failed; do ko "$n injoignable"; done
    cat <<EOF

Premiere installation : sur CHAQUE noeud ci-dessus, ouvrir une session Session Manager
(console EC2 -> instance -> Se connecter -> Session Manager) et lancer UNE fois :

    sudo bash /mnt/efs/authorize-key.sh

puis relancer : ~/kq/kubequest.sh install
EOF
    exit 1
  fi
  ok "kube-1, kube-2, kube-3 joignables"
}

cmd_status() {
  title "Noeuds"
  kubectl get nodes -o wide | awk '{print $1, $2, $3, $5, $6}' | column -t
  title "Pods qui ne sont pas prets"
  local bad
  bad=$(kubectl get pods -A --no-headers | awk '{split($3,a,"/"); if (($4!="Running" && $4!="Completed") || ($4=="Running" && a[1]!=a[2])) print "  "$0}')
  if [ -n "$bad" ]; then echo "$bad"; else ok "tous les pods sont prets"; fi
  title "Applications Argo CD"
  kubectl -n argocd get applications -o custom-columns=APPLICATION:.metadata.name,SYNC:.status.sync.status,SANTE:.status.health.status
  title "Base MySQL"
  kubectl -n kube-app get innodbcluster kube-app-db -o custom-columns=CLUSTER:.metadata.name,ETAT:.status.cluster.status,MEMBRES:.status.cluster.onlineInstances
  title "Sauvegardes"
  echo "etcd  : $(ls -1t /mnt/efs/backups/etcd 2>/dev/null | head -1)"
  echo "MySQL : $(sudo ls -1t /mnt/efs/backups/mysql 2>/dev/null | head -1)"
}

cmd_access() {
  title "Interfaces (HTTPS, certificats Let's Encrypt)"
  echo "Application : https://app.$IP_DASH.sslip.io"
  echo "Grafana     : https://grafana.$IP_DASH.sslip.io"
  echo "  utilisateur : admin"
  echo "  mot de passe: $(kubectl -n monitoring get secret grafana-admin -o jsonpath='{.data.admin-password}' | base64 -d)"
  echo "Argo CD     : https://argocd.$IP_DASH.sslip.io"
  echo "  utilisateur : admin"
  echo "  mot de passe: $(kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' 2>/dev/null | base64 -d || echo '(secret initial supprime)')"
  echo "Headlamp    : https://headlamp.$IP_DASH.sslip.io"
  echo "  jeton lecture seule (1 h) : kubectl -n headlamp create token headlamp-viewer"
  echo "  jeton admin (1 h)         : kubectl -n headlamp create token headlamp-admin"
  echo "Keycloak    : https://keycloak.$IP_DASH.sslip.io/admin   (console d'administration)"
  echo "  utilisateur : admin"
  echo "  mot de passe: $(kubectl -n auth get secret keycloak-admin -o jsonpath='{.data.password}' | base64 -d)"
  echo "  comptes OIDC (royaume kubequest) :"
  echo "    kq-admin  : $(kubectl -n auth get secret keycloak-realm -o jsonpath='{.data.KQ_ADMIN_PASSWORD}' | base64 -d)"
  echo "    kq-viewer : $(kubectl -n auth get secret keycloak-realm -o jsonpath='{.data.KQ_VIEWER_PASSWORD}' | base64 -d)"
  echo "dex (OIDC)  : https://dex.$IP_DASH.sslip.io/.well-known/openid-configuration"
}

cmd_test() {
  local rc=0
  title "Test stockage EFS (volume qui survit au deplacement du pod)"
  bash "$KQ/scripts/test-storage.sh" || rc=1
  title "Test observabilite (Prometheus, Grafana, Loki, alertes)"
  bash "$KQ/scripts/test-monitoring.sh" || rc=1
  title "Test restauration MySQL (sans toucher a la production)"
  bash "$KQ/scripts/restore-db.sh" --test || rc=1
  title "Test restauration etcd (etcd temporaire, sans toucher au cluster)"
  sudo bash "$KQ/scripts/test-restore-etcd.sh" || rc=1
  title "Resultat"
  [ "$rc" -eq 0 ] && ok "tous les tests sont passes" || ko "au moins un test a echoue (voir ci-dessus)"
  return "$rc"
}

cmd_backup() {
  local job="backup-manuel-$(date +%Y%m%d-%H%M%S)"
  title "Sauvegarde MySQL immediate ($job)"
  kubectl -n kube-app create job --from=cronjob/kube-app-db-backup "$job"
  kubectl -n kube-app wait --for=condition=complete "job/$job" --timeout=900s &
  sleep 5; kubectl -n kube-app logs -f "job/$job" || true
  wait
}

case "${1:-}" in
  install)
    sync_repo; prerequisites; check_nodes_reachable
    title "Cluster + plateforme (Ansible, 15 a 25 min sur des machines vierges)"
    (cd "$KQ/ansible" && ansible-playbook site.yml)
    export KUBECONFIG="$HOME/.kube/config"
    cmd_status; cmd_access ;;
  update)
    sync_repo
    (cd "$KQ/ansible" && ansible-playbook site.yml "${@:2}")
    cmd_status ;;
  status)  cmd_status ;;
  access)  cmd_access ;;
  test)    cmd_test ;;
  backup)  cmd_backup ;;
  build)   bash "$KQ/scripts/build-app.sh" "${@:2}" ;;
  reset)
    title "DESTRUCTION du cluster (kubeadm reset sur les 3 noeuds)"
    echo "Les donnees sur EFS (volumes, sauvegardes etcd et MySQL) sont conservees."
    read -r -p "Taper 'detruire' pour confirmer : " answer
    [ "$answer" = detruire ] || { echo "Annule."; exit 1; }
    (cd "$KQ/ansible" && ansible-playbook reset.yml -e confirm=yes) ;;
  -h|--help|help|"") usage ;;
  *) echo "Commande inconnue : $1" >&2; usage 1 ;;
esac
