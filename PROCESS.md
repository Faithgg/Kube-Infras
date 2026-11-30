# KubeQuest2 — Process complet, du début à la fin

> Ce runbook va de la réception du mail d'invitation AWS jusqu'à la soutenance.
> Chaque phase renvoie aux tickets de [TICKETS.md](TICKETS.md) (`KQ-xx`).
>
> **Conventions**
> - `XX` = numéro de votre groupe, `<REGION>` = votre région (voir Phase 1).
> - 💻 = commande à lancer **sur votre poste**, 🖥️ = commande à lancer **sur un nœud** (via SSM).
> - Les versions indiquées (`v1.34`, Calico `v3.29.x`…) sont des exemples : prenez la **dernière stable** au moment où vous lisez ceci, et la **même version partout**.
> - Les nœuds sont des **ARM64** (Graviton) sous **Amazon Linux 2023** (`dnf`).

---

## Vue d'ensemble

| Phase | Objectif | Durée indicative | Tickets |
|---|---|---|---|
| 0 | Organisation de l'équipe | 1 h | KQ-80 |
| 1 | Accès AWS (console, CLI, SSM) | 1 h | KQ-01 → 05 |
| 2 | Inventaire + snapshot vierge | 30 min | KQ-10, 11 |
| 3 | Préparation des 3 nœuds | 2 h | KQ-12 → 15 |
| 4 | Control plane sur node-1 | 1 h | KQ-20 |
| 5 | Réseau (CNI) + workers | 1 h | KQ-21, 22 |
| 6 | Accès kubectl/Helm depuis le poste | 30 min | KQ-23 |
| 7 | Test du redémarrage + snapshot « cluster OK » | 30 min | KQ-24, 25 |
| 8 | Ingress (Traefik) sur 80/443 | 1 h | KQ-30, 31 |
| 9 | HTTPS (cert-manager) | 1 h | KQ-32, 33 |
| 10 | Stockage persistant sur EFS | 1 h | KQ-40 → 42 |
| 11 | Sauvegardes (etcd + snapshots) | 1 h | KQ-50 → 52 |
| 12 | Application | 1-3 j | KQ-60 → 64 |
| 13 | Monitoring & logs | 1 j | KQ-70 → 72 |
| 14 | CI/CD & GitOps | 1 j | KQ-81, 82 |
| 15 | Sécurité | ½ j | KQ-90 |
| 16 | Documentation & soutenance | ½ j | KQ-91 |

```
Accès AWS ─► Snapshot vierge ─► Prépa nœuds ─► kubeadm init ─► CNI ─► join ─► Test reboot ─► Snapshot OK
                                                                                  │
                     ┌────────────────────────────┬─────────────────────────────────┤
                     ▼                            ▼                                 ▼
               Ingress Traefik             Stockage EFS                       Sauvegarde etcd
                     ▼                            │
               cert-manager (HTTPS)               │
                     └──────────────┬─────────────┘
                                    ▼
                              Application ─► Monitoring ─► GitOps ─► Sécurité ─► Doc / soutenance
```

> **Depuis le 2026-11-29, tout ce qui précède est automatisé** par `ansible/site.yml`
> (exigence du sujet : « provision and deploy the cluster with Ansible »). Les phases 3 à 13
> ci-dessous restent l'explication pas à pas de ce que fait le playbook ; en pratique :
> `cd ~/kq/ansible && ansible-playbook site.yml`. Voir `ansible/README.md`
> (rôles, tags, idempotence, reconstruction d'un cluster neuf).

---

## Phase 0 — Organisation de l'équipe

1. Créer un repo Git (GitHub/GitLab) avec cette structure :
   ```
   kubequest2/
   ├── README.md          # région, URLs, comment démarrer le cluster
   ├── docs/              # inventaire, runbooks, schéma d'architecture
   ├── scripts/           # cluster.sh, prepare-node.sh, backup-etcd.sh
   ├── k8s/               # manifests (un dossier par composant)
   └── helm-values/       # values.yaml de chaque chart
   ```
2. Importer les tickets de `TICKETS.md` dans un board (GitHub Projects / Trello / Jira).
3. Répartir : une personne « infra/cluster », une « réseau/ingress/TLS », une « app/CI », une « monitoring/doc ».
4. Règle d'équipe : **une seule personne modifie le cluster à la fois** pendant les phases 3 à 7, et on annonce dans le chat avant toute manip risquée.

---

## Phase 1 — Accès AWS

### 1.1 Activer son compte (chaque membre) — KQ-01
1. Ouvrir le mail « Invitation to join AWS IAM Identity Center » (**expire en 7 jours**) → *Accept invitation*.
2. Identifiant = votre adresse `@epitech.eu`, choisir un mot de passe, configurer le **MFA**.
3. Se connecter à `https://d-806767d0f5.awsapps.com/start/` → déplier `kubequest2-group` → cliquer `kubequest2-student`.

### 1.2 Vérifier la région — KQ-02
| Groupes | Région |
|---|---|
| 01-12 | `eu-west-3` (Paris) |
| 13-24 | `eu-west-1` (Irlande) |
| 25-36 | `eu-central-1` (Francfort) |
| 37-48 | `eu-west-2` (Londres) |
| 49-60 | `eu-north-1` (Stockholm) |

En haut à droite de la console, sélectionner votre région, puis EC2 → Instances : vous devez voir `ec2-group-XX-node-1/2/3`.

### 1.3 AWS CLI v2 en SSO — KQ-03
💻 Installer AWS CLI v2 (macOS : `brew install awscli`), puis :
```bash
aws configure sso
#   SSO session name           : kubequest2
#   SSO start URL              : https://ssoins-66566efc3ab8cb5f.portal.eu-west-3.app.aws
#   SSO region                 : eu-west-3          (toujours eu-west-3, quel que soit le groupe)
#   -> le navigateur s'ouvre, valider
#   Rôle                       : kubequest2-student
#   Default client Region      : <REGION>           (celle de votre groupe !)
#   Output format              : json
#   Profile name               : kubequest2
```
Chaque jour :
```bash
aws sso login --profile kubequest2
aws --profile kubequest2 ec2 describe-instances --output table \
  --query 'Reservations[].Instances[].[Tags[?Key==`Name`]|[0].Value,InstanceId,State.Name,PrivateIpAddress,PublicIpAddress]'
```
Liste vide = mauvaise région par défaut.

### 1.4 Plugin Session Manager — KQ-04
💻 macOS : `brew install --cask session-manager-plugin`, puis :
```bash
aws --profile kubequest2 ssm start-session --target i-xxxxxxxxxxxx
sudo -i        # on passe root, la session SSM démarre en ssm-user
```

### 1.5 Script utilitaire — KQ-05
💻 `scripts/cluster.sh` :
```bash
#!/usr/bin/env bash
set -euo pipefail
GROUP="${GROUP:-XX}"                  # à remplacer par votre numéro de groupe
P="--profile kubequest2"
ids() {
  aws $P ec2 describe-instances \
    --filters "Name=tag:Name,Values=ec2-group-${GROUP}-node-*" \
    --query 'Reservations[].Instances[].InstanceId' --output text
}
id_of() {
  aws $P ec2 describe-instances \
    --filters "Name=tag:Name,Values=ec2-group-${GROUP}-node-$1" \
    --query 'Reservations[0].Instances[0].InstanceId' --output text
}
case "${1:-}" in
  start)  aws $P ec2 start-instances --instance-ids $(ids) >/dev/null
          aws $P ec2 wait instance-running --instance-ids $(ids) && echo "Cluster démarré" ;;
  stop)   aws $P ec2 stop-instances --instance-ids $(ids) >/dev/null && echo "Arrêt demandé" ;;
  status) aws $P ec2 describe-instances --instance-ids $(ids) --output table \
            --query 'Reservations[].Instances[].[Tags[?Key==`Name`]|[0].Value,State.Name,PrivateIpAddress,PublicIpAddress,InstanceType]' ;;
  ssh)    aws $P ssm start-session --target "$(id_of "$2")" ;;
  *)      echo "usage: $0 start|stop|status|ssh <1|2|3>" ;;
esac
```
```bash
chmod +x scripts/cluster.sh
GROUP=07 ./scripts/cluster.sh start
GROUP=07 ./scripts/cluster.sh ssh 1
```

---

## Phase 2 — Inventaire et snapshot vierge

### 2.1 Inventaire — KQ-10
Remplir `docs/inventory.md` avec `./scripts/cluster.sh status` :

| Nœud | Rôle | Instance ID | IP privée | IP publique | Type |
|---|---|---|---|---|---|
| node-1 | control plane + ingress | i-… | 10.x.x.x | **Elastic IP fixe** | t4g.medium |
| node-2 | worker | i-… | 10.x.x.x | dynamique | t4g.medium |
| node-3 | worker | i-… | 10.x.x.x | dynamique | t4g.medium |

> On construit le cluster **uniquement avec les IP privées** : elles restent les mêmes après un arrêt/démarrage.

### 2.2 Snapshot « vierge » — KQ-11
Console : **EC2 → Snapshots → Create snapshot**
- Resource type : **Instance** → choisir node-1
- Description : `group-XX vierge node-1`
- *Volumes* : cocher **Copy tags**
- **Create snapshot**. Répéter pour node-2 et node-3, puis attendre le statut `Completed` (1-2 min).

---

## Phase 3 — Préparation des 3 nœuds (KQ-12 → 15)

🖥️ À faire **sur les 3 nœuds** (en root). Le plus simple : mettre ce script dans le repo (`scripts/prepare-node.sh`), le coller dans chaque session SSM et le lancer avec le bon nom de nœud.

```bash
#!/usr/bin/env bash
# Usage : sudo bash prepare-node.sh node-1
set -euo pipefail
NODE_NAME="$1"
K8S_MINOR="v1.34"          # même valeur sur les 3 nœuds

# 1. Hostname
hostnamectl set-hostname "$NODE_NAME"

# 2. Swap désactivé (normalement absent sur AL2023, on s'en assure)
swapoff -a
sed -i '/\sswap\s/s/^/#/' /etc/fstab

# 3. Modules noyau + sysctl
cat > /etc/modules-load.d/k8s.conf <<EOF
overlay
br_netfilter
EOF
modprobe overlay
modprobe br_netfilter
cat > /etc/sysctl.d/99-k8s.conf <<EOF
net.bridge.bridge-nf-call-iptables  = 1
net.bridge.bridge-nf-call-ip6tables = 1
net.ipv4.ip_forward                 = 1
EOF
sysctl --system

# 4. Outils réseau utilisés par kubelet / CNI
dnf install -y iproute-tc iptables-nft socat conntrack-tools

# 5. containerd (cgroup systemd)
dnf install -y containerd
mkdir -p /etc/containerd
containerd config default > /etc/containerd/config.toml
sed -i 's/SystemdCgroup = false/SystemdCgroup = true/' /etc/containerd/config.toml
systemctl enable --now containerd

# 6. kubeadm / kubelet / kubectl
cat > /etc/yum.repos.d/kubernetes.repo <<EOF
[kubernetes]
name=Kubernetes
baseurl=https://pkgs.k8s.io/core:/stable:/${K8S_MINOR}/rpm/
enabled=1
gpgcheck=1
gpgkey=https://pkgs.k8s.io/core:/stable:/${K8S_MINOR}/rpm/repodata/repomd.xml.key
exclude=kubelet kubeadm kubectl cri-tools kubernetes-cni
EOF
dnf install -y kubelet kubeadm kubectl --disableexcludes=kubernetes
systemctl enable --now kubelet

echo "OK : $NODE_NAME prêt pour kubeadm"
```

**Vérifications** sur chaque nœud :
```bash
grep SystemdCgroup /etc/containerd/config.toml   # -> true
systemctl is-enabled containerd kubelet          # -> enabled enabled
sysctl net.ipv4.ip_forward                       # -> 1
kubeadm version -o short                         # -> même version partout
```
> kubelet redémarre en boucle tant que `kubeadm init/join` n'a pas été fait : **c'est normal**.
> Si un paquet de l'étape 4 n'existe pas (`No match for argument`), retirez-le de la ligne et relancez.

---

## Phase 4 — Control plane sur node-1 (KQ-20)

🖥️ **node-1 uniquement** :
```bash
NODE1_PRIV=$(hostname -I | awk '{print $1}')
EIP=<elastic-ip-de-node-1>

kubeadm init \
  --apiserver-advertise-address="$NODE1_PRIV" \
  --pod-network-cidr=192.168.0.0/16 \
  --apiserver-cert-extra-sans="127.0.0.1,localhost,$EIP" \
  --node-name node-1
```
- `--pod-network-cidr=192.168.0.0/16` : plage par défaut de Calico, distincte du VPC (10.x).
- `--apiserver-cert-extra-sans` : nécessaire pour utiliser kubectl depuis votre poste via un tunnel (Phase 6).

**Copier et garder** la commande `kubeadm join …` affichée à la fin (sinon : `kubeadm token create --print-join-command`).

kubectl pour root :
```bash
mkdir -p ~/.kube && cp /etc/kubernetes/admin.conf ~/.kube/config
kubectl get nodes        # node-1 NotReady : normal tant qu'il n'y a pas de CNI
```

> ⚠️ Ne **jamais** passer node-1 en c6g/c7g.medium (1 vCPU) : kubeadm exige 2 vCPU pour le control plane.

---

## Phase 5 — Réseau (CNI) et ajout des workers (KQ-21, 22)

### 5.1 Calico — 🖥️ node-1
```bash
CALICO_VERSION=v3.29.3   # prendre la dernière stable
kubectl apply -f https://raw.githubusercontent.com/projectcalico/calico/${CALICO_VERSION}/manifests/calico.yaml
kubectl -n kube-system get pods -w      # attendre calico-node et coredns en Running
kubectl get nodes                       # node-1 Ready
```
> Calico gère aussi les **NetworkPolicies** (utile en Phase 15). Le trafic entre les 3 nœuds est entièrement ouvert par le Security Group, rien à ouvrir côté AWS.

### 5.2 Join des workers — 🖥️ node-2 puis node-3
```bash
kubeadm join <IP_PRIVEE_NODE1>:6443 --token … --discovery-token-ca-cert-hash sha256:… --node-name node-2
```
(`--node-name node-3` sur le troisième.)

### 5.3 Vérification — 🖥️ node-1
```bash
kubectl label node node-2 node-role.kubernetes.io/worker=
kubectl label node node-3 node-role.kubernetes.io/worker=
kubectl get nodes -o wide       # 3 nœuds Ready
kubectl get pods -A             # tout en Running

# Test DNS + réseau inter-nœuds
kubectl run test --rm -it --image=busybox:1.36 --restart=Never -- nslookup kubernetes.default
```

---

## Phase 6 — Piloter le cluster depuis son poste (KQ-23)

Le port 6443 n'est pas ouvert sur Internet. Deux options :

**Option A (simple)** : travailler en SSM sur node-1, où kubectl est déjà configuré.

**Option B (confort)** : tunnel SSM vers l'API server.
💻
```bash
# 1. Récupérer le kubeconfig (copier/coller le contenu depuis node-1)
#    🖥️ node-1 : cat /etc/kubernetes/admin.conf
#    💻 le coller dans ~/.kube/kubequest2.yaml, puis remplacer la ligne server: par
#       server: https://127.0.0.1:6443

# 2. Ouvrir le tunnel (laisser ce terminal ouvert)
aws --profile kubequest2 ssm start-session --target <ID_NODE1> \
  --document-name AWS-StartPortForwardingSession \
  --parameters 'portNumber=["6443"],localPortNumber=["6443"]'

# 3. Dans un autre terminal
export KUBECONFIG=~/.kube/kubequest2.yaml
kubectl get nodes
```
> ⚠️ `admin.conf` donne tous les droits : **ne jamais le committer** dans Git.

**Helm** (sur le poste ou sur node-1) :
```bash
curl -fsSL https://raw.githubusercontent.com/helm/helm/main/scripts/get-helm-3 | bash
helm version
```

---

## Phase 7 — Test du redémarrage + snapshot « cluster OK » (KQ-24, 25)

Les instances sont éteintes **tous les jours à 21h (heure de Paris)**. Le cluster doit redémarrer sans intervention.

💻
```bash
./scripts/cluster.sh stop
# attendre l'état stopped (~1 min)
./scripts/cluster.sh start
```
🖥️ node-1, 2-3 minutes plus tard :
```bash
kubectl get nodes        # 3 Ready
kubectl get pods -A      # tout Running
```
Si OK → **snapshot des 3 nœuds** avec la description `group-XX cluster-ok node-N`, puis noter les IDs dans `docs/snapshots.md`.

---

## Phase 8 — Ingress Traefik sur 80/443 (KQ-30, 31)

**Contraintes** : seuls les ports **80/443** sont ouverts et seul **node-1** a une IP fixe. Les NodePorts (30000-32767) ne sont pas joignables. → On lance Traefik **sur node-1** avec des `hostPort` 80/443.

> On choisit Traefik plutôt qu'ingress-nginx : le projet ingress-nginx n'est plus maintenu depuis mars 2026.

`helm-values/traefik.yaml` :
```yaml
deployment:
  replicas: 1
nodeSelector:
  kubernetes.io/hostname: node-1
tolerations:
  - key: node-role.kubernetes.io/control-plane
    operator: Exists
    effect: NoSchedule
ports:
  web:
    hostPort: 80
  websecure:
    hostPort: 443
service:
  type: ClusterIP
ingressClass:
  enabled: true
  isDefaultClass: true
```
```bash
helm repo add traefik https://traefik.github.io/charts
helm repo update
helm install traefik traefik/traefik -n traefik --create-namespace -f helm-values/traefik.yaml
kubectl -n traefik get pods -o wide        # doit tourner sur node-1
```
💻 Test : `curl -i http://<EIP>` → `404 page not found` (réponse de Traefik : **c'est bon signe**).

**DNS (KQ-31)** : sans domaine, utilisez **sslip.io**. Pour l'EIP `13.36.150.93` :
`app.13-36-150-93.sslip.io` pointe automatiquement vers cette IP. Avec un domaine perso : enregistrement `A *.kube.mondomaine.fr → EIP`.

---

## Phase 9 — HTTPS avec cert-manager (KQ-32, 33)

```bash
helm repo add jetstack https://charts.jetstack.io
helm repo update
helm install cert-manager jetstack/cert-manager -n cert-manager --create-namespace --set crds.enabled=true
kubectl -n cert-manager get pods
```

`k8s/cert-manager/issuers.yaml` (commencer par **staging** pour ne pas épuiser les quotas Let's Encrypt) :
```yaml
apiVersion: cert-manager.io/v1
kind: ClusterIssuer
metadata: { name: letsencrypt-staging }
spec:
  acme:
    server: https://acme-staging-v02.api.letsencrypt.org/directory
    email: votre.email@epitech.eu
    privateKeySecretRef: { name: le-staging-key }
    solvers: [ { http01: { ingress: { ingressClassName: traefik } } } ]
---
apiVersion: cert-manager.io/v1
kind: ClusterIssuer
metadata: { name: letsencrypt-prod }
spec:
  acme:
    server: https://acme-v02.api.letsencrypt.org/directory
    email: votre.email@epitech.eu
    privateKeySecretRef: { name: le-prod-key }
    solvers: [ { http01: { ingress: { ingressClassName: traefik } } } ]
```

**Test de bout en bout (KQ-33)** — `k8s/whoami/whoami.yaml` :
```yaml
apiVersion: apps/v1
kind: Deployment
metadata: { name: whoami, namespace: default }
spec:
  replicas: 2
  selector: { matchLabels: { app: whoami } }
  template:
    metadata: { labels: { app: whoami } }
    spec:
      containers:
        - name: whoami
          image: traefik/whoami:latest      # image multi-arch (ARM64 OK)
          ports: [ { containerPort: 80 } ]
---
apiVersion: v1
kind: Service
metadata: { name: whoami }
spec:
  selector: { app: whoami }
  ports: [ { port: 80, targetPort: 80 } ]
---
apiVersion: networking.k8s.io/v1
kind: Ingress
metadata:
  name: whoami
  annotations:
    cert-manager.io/cluster-issuer: letsencrypt-staging   # passer en letsencrypt-prod une fois validé
spec:
  ingressClassName: traefik
  tls: [ { hosts: [ whoami.13-36-150-93.sslip.io ], secretName: whoami-tls } ]
  rules:
    - host: whoami.13-36-150-93.sslip.io
      http:
        paths: [ { path: /, pathType: Prefix, backend: { service: { name: whoami, port: { number: 80 } } } } ]
```
```bash
kubectl apply -f k8s/cert-manager/issuers.yaml -f k8s/whoami/whoami.yaml
kubectl get certificate -w           # READY = True
```
💻 `curl -k https://whoami.13-36-150-93.sslip.io`. Une fois que ça marche, passer l'annotation en `letsencrypt-prod`, supprimer le secret `whoami-tls`, et vérifier un **cadenas valide** dans le navigateur.

---

## Phase 10 — Stockage persistant sur EFS (KQ-40 → 42)

### 10.1 Préparer EFS — 🖥️ un seul nœud
```bash
df -h | grep /mnt/efs                  # 127.0.0.1:/  8.0E  ...  /mnt/efs
sudo chmod 1777 /mnt/efs               # une seule fois, si "Permission denied"
sudo mkdir -p /mnt/efs/k8s /mnt/efs/backups/etcd
```
Test du partage : `echo hello > /mnt/efs/test` sur node-2, puis `cat /mnt/efs/test` sur node-3.

### 10.2 StorageClass partagée (KQ-41)
On utilise **local-path-provisioner en mode `sharedFileSystemPath`** : les volumes sont créés dans `/mnt/efs/k8s` **sans être attachés à un nœud**, donc un pod peut être replanifié n'importe où et retrouve ses données.

```bash
kubectl apply -f https://raw.githubusercontent.com/rancher/local-path-provisioner/v0.0.31/deploy/local-path-storage.yaml

kubectl -n local-path-storage patch configmap local-path-config --type merge -p '{
  "data": { "config.json": "{\n  \"sharedFileSystemPath\": \"/mnt/efs/k8s\"\n}" }
}'
kubectl -n local-path-storage rollout restart deploy local-path-provisioner

kubectl patch storageclass local-path \
  -p '{"metadata":{"annotations":{"storageclass.kubernetes.io/is-default-class":"true"}}}'
```

**Test** :
```yaml
# k8s/test/pvc-test.yaml
apiVersion: v1
kind: PersistentVolumeClaim
metadata: { name: pvc-test }
spec:
  accessModes: [ ReadWriteMany ]
  resources: { requests: { storage: 1Gi } }
---
apiVersion: v1
kind: Pod
metadata: { name: pvc-test }
spec:
  containers:
    - name: c
      image: busybox:1.36
      command: [ sh, -c, "date >> /data/log && sleep 3600" ]
      volumeMounts: [ { name: d, mountPath: /data } ]
  volumes: [ { name: d, persistentVolumeClaim: { claimName: pvc-test } } ]
```
```bash
kubectl apply -f k8s/test/pvc-test.yaml
kubectl get pvc                          # Bound
kubectl delete pod pvc-test && kubectl apply -f k8s/test/pvc-test.yaml
kubectl exec pvc-test -- cat /data/log   # 2 lignes -> les données ont survécu
kubectl delete -f k8s/test/pvc-test.yaml
```

### 10.3 Surveiller les 20 Go (KQ-42)
```bash
sudo du -sh /mnt/efs ; sudo du -sh /mnt/efs/* | sort -h
```
Seuil d'alerte de l'équipe : **16 Go**. À ne **pas** mettre sur EFS : images Docker, gros logs, dumps inutiles.
Si une écriture échoue, **vérifier d'abord l'usage** avant de penser à un problème de droits.

---

## Phase 11 — Sauvegardes (KQ-50 → 52)

### 11.1 Sauvegarde etcd automatique — 🖥️ node-1
```bash
# etcdctl (ARM64), même version que l'etcd du cluster
ETCD_VER=$(kubectl -n kube-system get pod -l component=etcd -o jsonpath='{.items[0].spec.containers[0].image}' | sed 's/.*://; s/-.*//')
curl -L https://github.com/etcd-io/etcd/releases/download/v${ETCD_VER}/etcd-v${ETCD_VER}-linux-arm64.tar.gz | tar xz -C /tmp
sudo mv /tmp/etcd-v${ETCD_VER}-linux-arm64/etcdctl /usr/local/bin/

sudo tee /usr/local/bin/backup-etcd.sh >/dev/null <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
DEST=/mnt/efs/backups/etcd
mkdir -p "$DEST"
ETCDCTL_API=3 etcdctl --endpoints=https://127.0.0.1:2379 \
  --cacert=/etc/kubernetes/pki/etcd/ca.crt \
  --cert=/etc/kubernetes/pki/etcd/server.crt \
  --key=/etc/kubernetes/pki/etcd/server.key \
  snapshot save "$DEST/etcd-$(date +%F-%H%M).db"
ls -1t "$DEST"/etcd-*.db | tail -n +8 | xargs -r rm -f    # garder les 7 derniers
EOF
sudo chmod +x /usr/local/bin/backup-etcd.sh

# Timer systemd (AL2023 n'a pas cron par défaut) : tous les jours à 20h30, avant l'arrêt de 21h
sudo tee /etc/systemd/system/backup-etcd.service >/dev/null <<'EOF'
[Unit]
Description=Sauvegarde etcd
[Service]
Type=oneshot
ExecStart=/usr/local/bin/backup-etcd.sh
EOF
sudo tee /etc/systemd/system/backup-etcd.timer >/dev/null <<'EOF'
[Unit]
Description=Sauvegarde etcd quotidienne
[Timer]
OnCalendar=*-*-* 20:30:00 Europe/Paris
Persistent=true
[Install]
WantedBy=timers.target
EOF
sudo systemctl daemon-reload
sudo systemctl enable --now backup-etcd.timer
sudo /usr/local/bin/backup-etcd.sh && ls -lh /mnt/efs/backups/etcd
```

### 11.2 Runbook snapshots EBS (KQ-50) — à tester une fois sur **node-3**
1. EC2 → Instances → filtrer `group-XX` → sélectionner le nœud.
2. **Actions → Monitor and troubleshoot → Replace root volume**.
3. Restore : **Snapshot** → choisir le snapshot (ID ou description) → cocher **Delete replaced root volume** → **Replace root volume**.
4. Suivi : onglet **Storage** → *Recent root volume replacement tasks* → `Successful` (2-5 min). AWS arrête et redémarre le nœud lui-même.
5. Vérifier `kubectl get nodes`.

- Option **Launch state** = revenir à l'état d'origine. La 1ʳᵉ fois, c'est l'AMI propre ; ensuite, c'est le snapshot pris automatiquement lors du remplacement précédent.
- Retrouver ses snapshots : copier le **Volume ID** de l'instance → EC2 → Snapshots → filtre `Volume ID = vol-…`.

### 11.3 Procédure « insufficient capacity » (KQ-52)
1. Réessayer de démarrer après quelques minutes.
2. Si ça échoue encore, **sur un worker uniquement** : instance arrêtée → *Actions → Instance settings → Change instance type* → `c6g.medium` ou `c7g.medium` (1 vCPU / 2 Go) → Start.
3. Revenir en `t4g.medium` dès que possible : 2 Go de RAM, c'est très juste pour un worker.

---

## Phase 12 — Application (KQ-60 → 64)

> À adapter au **sujet officiel**. Voici la trame commune.

1. **Analyser le sujet** (KQ-60) : lister les composants (front, API, DB, cache…), les exigences (réplicas, scaling, URL, HTTPS…).
2. **Images ARM64** (KQ-61) :
   ```bash
   docker buildx create --use
   docker buildx build --platform linux/arm64,linux/amd64 -t ghcr.io/<org>/<app>:1.0.0 --push .
   docker manifest inspect ghcr.io/<org>/<app>:1.0.0 | grep arm64
   ```
   Registry privé → `kubectl create secret docker-registry regcred …` + `imagePullSecrets`.
3. **Manifests / chart Helm** (KQ-62) : `Namespace`, `Deployment` (avec `readinessProbe`/`livenessProbe` et `resources.requests/limits` **obligatoires** : 4 Go de RAM par nœud), `Service`, `Ingress` + TLS, `ConfigMap`, `Secret`.
4. **Base de données** (KQ-63) : `StatefulSet` + PVC sur la StorageClass `local-path` (EFS). Mot de passe dans un `Secret`.
   Tester : supprimer le pod de la DB, il doit revenir avec ses données.
5. **Haute dispo** (KQ-64) :
   ```bash
   kubectl apply -f https://github.com/kubernetes-sigs/metrics-server/releases/latest/download/components.yaml
   # si erreurs TLS kubelet : ajouter l'argument --kubelet-insecure-tls au deployment metrics-server
   kubectl top nodes
   ```
   Ajouter ensuite `replicas: 2`, `podAntiAffinity` (un réplica par worker), un `PodDisruptionBudget` et un `HorizontalPodAutoscaler`.
   Test : `kubectl drain node-2 --ignore-daemonsets` → l'app reste joignable → `kubectl uncordon node-2`.

---

## Phase 13 — Monitoring & logs (KQ-70 → 72)

> Prérequis : StorageClass par défaut (`scripts/install-storage.sh`) et ClusterIssuer `letsencrypt-prod`.

🖥️ node-1, depuis `/home/ssm-user/kq` (copier d'abord `helm-values/` et `scripts/` à jour) :
```bash
./scripts/install-monitoring.sh     # installe / met à jour les 4 releases
./scripts/test-monitoring.sh        # vérifie la chaîne de bout en bout
```

| Release | Chart | Namespace | Values | Rôle |
|---|---|---|---|---|
| `metrics-server` | metrics-server/metrics-server | kube-system | `helm-values/metrics-server.yaml` | `kubectl top`, HPA (KQ-70) |
| `monitoring` | prometheus-community/kube-prometheus-stack | monitoring | `helm-values/monitoring.yaml` | Prometheus, Grafana, Alertmanager, node-exporter (KQ-71) |
| `loki` | grafana-community/loki (monolithique) | monitoring | `helm-values/loki.yaml` | stockage des logs (KQ-72) |
| `alloy` | grafana/alloy (DaemonSet) | monitoring | `helm-values/alloy.yaml` | collecte des logs des pods (KQ-72) |

Choix :
- **Ressources réduites** (nœuds de 4 Go) : Prometheus 400 Mi→1 Gi, Loki 256→768 Mi, le reste < 256 Mi.
- **EFS (20 Go)** : Prometheus 2 Gi, rétention 3 j et `retentionSize` 1,5 Go ; Loki 2 Gi, rétention 72 h ; Grafana sans PVC (tout est provisionné) ; sa base SQLite est en mémoire (`persistence.inMemory`), donc repart propre à chaque démarrage des nœuds (incident du 2026-11-29 : base abîmée par l'arrêt de 21h → CrashLoopBackOff).
- **etcd, scheduler, controller-manager, kube-proxy** écoutent sur 127.0.0.1 avec kubeadm : scrape et alertes associées désactivés.
- **Alerte EFS** (KQ-42) : règle `efs:used_bytes` = `size - avail` sur `/mnt/efs` (EFS annonce 8 Eo), alertes à 16 Go (warning) et 19 Go (critical).
- **Loki** : le chart a quitté `grafana/` pour `grafana-community/` le 16 mars 2026. Mode monolithique, sans gateway, caches ni canary.
- **Alloy** remplace Promtail (fin de vie) : logs lus via l'API Kubernetes, chaque pod du DaemonSet ne lit que son nœud.
- Mot de passe Grafana : secret `monitoring/grafana-admin`, généré par le script, jamais dans le dépôt.
- Notifications : Alertmanager → webhook Discord, préparé dans `helm-values/alertmanager-discord.yaml` mais activé seulement quand le secret `monitoring/alertmanager-discord` existe (reporté par le groupe le 2026-11-29). Procédure : `docs/alerting.md`.

Grafana : https://grafana.51-24-207-119.sslip.io — logs dans *Explore → Loki* (`{namespace="kube-system"}`).
Dashboards conseillés en plus de ceux fournis : *Node Exporter Full* (ID 1860).

---

### 13.2 Dashboard : Headlamp (installé le 2026-11-29)

`scripts/install-headlamp.sh` (chart `headlamp/headlamp` 0.46.0, valeurs `helm-values/headlamp.yaml`,
comptes `k8s/headlamp/rbac.yaml`). URL : https://headlamp.51-24-207-119.sslip.io

- **Pourquoi Headlamp** : kubernetes-dashboard est archivé depuis le 21/01/2026 (plus de correctifs
  de sécurité) ; Headlamp est son successeur officiel (SIG UI), léger (~13 Mi) et gère **OIDC
  nativement**, ce qui servira pour dex/Keycloak.
- **Sécurité** : le chart donne `cluster-admin` au compte de service de Headlamp par défaut ;
  désactivé (`clusterRoleBinding.create: false`). Headlamp n'a aucun droit propre : chacun se
  connecte avec **son** jeton et ne voit que ce que ce jeton autorise.
- **Connexion (en attendant OIDC)** : jetons à durée limitée, jamais stockés :
  `kubectl -n headlamp create token headlamp-viewer --duration=8h` (lecture seule, rôle `view`,
  pas d'accès aux Secrets) ou `headlamp-admin --duration=1h` (cluster-admin, pour une intervention).

## Phase 14 — CI/CD & GitOps (KQ-81, 82)

1. **CI** (GitHub Actions) à chaque push : `hadolint` → `helm lint` / `kubeconform` → `docker buildx build --platform linux/arm64 --push` avec un tag = SHA du commit → mise à jour du tag dans `k8s/` (ou `values.yaml`) par commit automatique.
2. **Argo CD** :
   ```bash
   helm repo add argo https://argoproj.github.io/argo-helm
   helm install argocd argo/argo-cd -n argocd --create-namespace \
     --set configs.params."server\.insecure"=true \
     --set server.ingress.enabled=true \
     --set server.ingress.ingressClassName=traefik \
     --set server.ingress.hostname=argocd.13-36-150-93.sslip.io \
     --set server.ingress.tls=true \
     --set-string server.ingress.annotations."cert-manager\.io/cluster-issuer"=letsencrypt-prod
   kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d
   ```
3. Créer une `Application` Argo CD qui pointe sur `k8s/` (ou le chart) du repo avec `syncPolicy.automated: { prune: true, selfHeal: true }`.
4. Test : modifier le tag d'image dans Git → Argo CD redéploie tout seul.

---

## Phase 15 — Sécurité (KQ-90)

- **Un namespace par composant** (`app`, `monitoring`, `argocd`, …).
- **RBAC** : un ServiceAccount dédié par app, pas de `cluster-admin` hors administration.
- **NetworkPolicies** (Calico) : `default-deny` par namespace, puis autoriser seulement Traefik → app et app → DB.
- **Secrets** hors du repo en clair : Sealed Secrets ou SOPS.
- **Pod Security Admission** : `kubectl label ns app pod-security.kubernetes.io/enforce=baseline`.
- Ne jamais committer `admin.conf`, les clés AWS ou les mots de passe (ajouter un `.gitignore`).

---

## Phase 16 — Documentation & soutenance (KQ-91)

Le `README.md` doit contenir :
1. Le **schéma d'architecture** : 3 nœuds, IP privées, EIP → Traefik (node-1) → services → pods → PVC sur EFS.
2. **Démarrer le cluster** chaque jour (voir l'annexe A).
3. Les URLs : app, Grafana, Argo CD.
4. Les liens vers les runbooks (snapshots, etcd, insufficient capacity).
5. La répartition des tâches et les choix techniques justifiés (Calico, Traefik en hostPort, local-path sur EFS…).

**Démo type** :
1. `kubectl get nodes` (3 Ready).
2. App en HTTPS.
3. Suppression d'un pod → il revient.
4. Drain d'un worker → pas de coupure.
5. Commit Git → déploiement automatique.
6. Dashboard Grafana.
7. Restauration d'une sauvegarde.

---

## Annexe A — Routine quotidienne

```bash
# Début de session
aws sso login --profile kubequest2
./scripts/cluster.sh start
./scripts/cluster.sh ssh 1        # puis : sudo -i ; kubectl get nodes ; kubectl get pods -A

# Avant une manip risquée
# -> snapshot du/des nœud(s) concerné(s) dans la console

# Fin de session (sinon arrêt automatique à 21h)
./scripts/cluster.sh stop
```

## Annexe B — Dépannage rapide

| Symptôme | Cause probable | Solution |
|---|---|---|
| Aucune instance visible | Mauvaise région | Changer de région en haut à droite / `--region` |
| `describe-instances` vide | Région par défaut mal configurée | `aws configure sso` à refaire, ou `aws configure set region <REGION> --profile kubequest2` |
| `insufficient capacity` au démarrage | Plus de t4g.medium disponibles | Réessayer, sinon c6g/c7g.medium (**worker** seulement) |
| Nœud `NotReady` après redémarrage | kubelet/containerd non démarré | `systemctl status kubelet containerd`, `journalctl -u kubelet -e` |
| Pods en `ImagePullBackOff` / `exec format error` | Image non ARM64 | Rebuild en `linux/arm64` |
| `curl http://EIP` ne répond pas | Traefik pas sur node-1 ou pas de hostPort | `kubectl -n traefik get pods -o wide`, vérifier les values |
| Certificat non délivré | Challenge HTTP-01 bloqué / DNS faux | `kubectl describe challenge -A`, vérifier que le host résout vers l'EIP |
| `Permission denied` sur /mnt/efs | Droits | `sudo chmod 1777 /mnt/efs` (une fois) |
| Écriture impossible sur EFS | Quota de 20 Go dépassé (lecture seule) | `du -sh /mnt/efs/*`, supprimer le superflu |
| Token `kubeadm join` expiré | Les tokens durent 24 h | `kubeadm token create --print-join-command` sur node-1 |
| Tout est cassé | — | Replace root volume depuis le snapshot `cluster-ok` |
