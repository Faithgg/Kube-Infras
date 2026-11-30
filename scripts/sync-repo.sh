#!/usr/bin/env bash
# Met a jour (ou clone) la copie du depot Kube-Infras sur kube-1, dans ~/kq.
# Le depot est prive : on lit GitHub avec la cle de deploiement (lecture seule),
# lisible par root uniquement, d'ou "sudo ssh". Les fichiers restent a l'utilisateur courant.
set -euo pipefail
KEY=/etc/kubequest/deploy-keys/kube-infras
REPO=git@github.com:Faithgg/Kube-Infras.git
DIR="${1:-$HOME/kq}"
export GIT_SSH_COMMAND="sudo ssh -i $KEY -o IdentitiesOnly=yes -o StrictHostKeyChecking=accept-new"
if [ -d "$DIR/.git" ]; then
  git -C "$DIR" pull --ff-only
else
  git clone "$REPO" "$DIR"
fi
git -C "$DIR" log --oneline -1
