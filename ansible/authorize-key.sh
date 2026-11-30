#!/usr/bin/env bash
# A lancer UNE fois sur CHAQUE noeud (session SSM) : autorise la cle Ansible pour ec2-user.
set -euo pipefail
sudo install -d -m 700 -o ec2-user -g ec2-user /home/ec2-user/.ssh
KEY="$(cat /mnt/efs/ansible.pub)"
sudo grep -qF "$KEY" /home/ec2-user/.ssh/authorized_keys 2>/dev/null || echo "$KEY" | sudo tee -a /home/ec2-user/.ssh/authorized_keys >/dev/null
sudo chown ec2-user:ec2-user /home/ec2-user/.ssh/authorized_keys
sudo chmod 600 /home/ec2-user/.ssh/authorized_keys
sudo systemctl is-active sshd
echo "cle autorisee sur $(hostname)"
