#!/usr/bin/env bash
# Usage : sudo bash prepare-node.sh node-1
set -euo pipefail
NODE_NAME="$1"
# Version mineure commune aux 3 noeuds, memorisee sur EFS au premier lancement
VF=/mnt/efs/k8s-minor
if [ ! -s "$VF" ]; then
  curl -fsSL https://dl.k8s.io/release/stable.txt | cut -d. -f1,2 > "$VF"
fi
K8S_MINOR="$(cat "$VF")"
echo "Kubernetes $K8S_MINOR"

hostnamectl set-hostname "$NODE_NAME"

swapoff -a
sed -i '/\sswap\s/s/^/#/' /etc/fstab

printf 'overlay\nbr_netfilter\n' > /etc/modules-load.d/k8s.conf
modprobe overlay
modprobe br_netfilter
cat > /etc/sysctl.d/99-k8s.conf <<EOF
net.bridge.bridge-nf-call-iptables  = 1
net.bridge.bridge-nf-call-ip6tables = 1
net.ipv4.ip_forward                 = 1
EOF
sysctl --system >/dev/null

for p in iproute-tc iptables-nft socat conntrack-tools; do
  dnf install -y -q "$p" || echo "paquet $p indisponible, ignore"
done

dnf install -y -q containerd
mkdir -p /etc/containerd
containerd config default > /etc/containerd/config.toml
sed -i 's/SystemdCgroup = false/SystemdCgroup = true/' /etc/containerd/config.toml
systemctl enable containerd >/dev/null 2>&1
systemctl restart containerd

cat > /etc/yum.repos.d/kubernetes.repo <<EOF
[kubernetes]
name=Kubernetes
baseurl=https://pkgs.k8s.io/core:/stable:/${K8S_MINOR}/rpm/
enabled=1
gpgcheck=1
gpgkey=https://pkgs.k8s.io/core:/stable:/${K8S_MINOR}/rpm/repodata/repomd.xml.key
exclude=kubelet kubeadm kubectl cri-tools kubernetes-cni
EOF
dnf install -y -q kubelet kubeadm kubectl --disableexcludes=kubernetes
systemctl enable --now kubelet >/dev/null 2>&1

echo "--- verification ---"
grep SystemdCgroup /etc/containerd/config.toml
systemctl is-enabled containerd kubelet
sysctl -n net.ipv4.ip_forward
kubeadm version -o short
echo "OK : $NODE_NAME pret pour kubeadm"
