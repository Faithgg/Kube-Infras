#!/usr/bin/env bash
# Met a jour (ou clone) la copie du depot Kube-Infras sur kube-1, dans ~/kq.
# Le depot est public : lecture en HTTPS, sans identifiant.
set -euo pipefail
REPO=https://github.com/Faithgg/Kube-Infras.git
DIR="${1:-$HOME/kq}"
if [ -d "$DIR/.git" ]; then
  git -C "$DIR" pull --ff-only
else
  git clone "$REPO" "$DIR"
fi
git -C "$DIR" log --oneline -1
