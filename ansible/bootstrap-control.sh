#!/usr/bin/env bash
# A lancer UNE fois sur kube-1 (session SSM) : installe Ansible et cree la cle SSH du poste de controle.
# La cle publique est deposee sur EFS pour etre autorisee sur chaque noeud par authorize-key.sh.
set -euo pipefail
sudo dnf install -y -q ansible-core || { sudo dnf install -y -q python3-pip; python3 -m pip install --user -q ansible-core; }
[ -f ~/.ssh/id_ed25519 ] || ssh-keygen -q -t ed25519 -N '' -C ansible@kube-1 -f ~/.ssh/id_ed25519
sudo cp ~/.ssh/id_ed25519.pub /mnt/efs/ansible.pub
ansible --version | head -1
