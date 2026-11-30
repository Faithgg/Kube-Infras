# KubeQuest2 — Backlog de tickets

> Basé sur *KubeQuest2 - User Guide_0923.pdf* (guide d'infrastructure TrackIt/Epitech).
> Le guide décrit l'**environnement**, pas le **sujet** du projet : les tickets des epics 0 à 5 découlent directement du guide ;
> ceux des epics 6 à 8 sont des tâches **probables** (à ajuster quand vous aurez le sujet officiel).

Légende estimation : S = < 2 h · M = demi-journée · L = 1 jour ou plus

---

## EPIC 0 — Accès & outillage AWS

### KQ-01 · Activer son compte AWS IAM Identity Center
- **Description** : accepter l'invitation reçue par mail (valable 7 jours), définir le mot de passe et configurer le MFA. Identifiant = adresse @epitech.eu.
- **Critères d'acceptation** : chaque membre se connecte au portail `https://d-806767d0f5.awsapps.com/start/` et voit le compte `kubequest2-group` avec le rôle `kubequest2-student`.
- **Estimation** : S · **Assigné** : chaque membre

### KQ-02 · Identifier la région du groupe
- **Description** : déterminer la région selon le numéro de groupe (01-12 Paris `eu-west-3`, 13-24 Irlande `eu-west-1`, 25-36 Francfort `eu-central-1`, 37-48 Londres `eu-west-2`, 49-60 Stockholm `eu-north-1`). La noter dans le README du repo.
- **Critères d'acceptation** : les 3 instances `ec2-group-XX-node-{1,2,3}` sont visibles dans la console EC2.
- **Estimation** : S

### KQ-03 · Configurer l'AWS CLI v2 en SSO
- **Description** : installer AWS CLI v2, lancer `aws configure sso` (start URL `https://ssoins-66566efc3ab8cb5f.portal.eu-west-3.app.aws`, SSO region `eu-west-3`, région client = région du groupe, profil `kubequest2`).
- **Critères d'acceptation** : `aws sso login --profile kubequest2` puis `aws --profile kubequest2 ec2 describe-instances` renvoie les 3 instances.
- **Estimation** : S · **Dépend de** : KQ-01, KQ-02

### KQ-04 · Installer le plugin Session Manager et accéder aux nœuds
- **Description** : installer le plugin SSM pour la CLI. Tester l'accès console (Connect → SSM Session Manager) et CLI (`aws --profile kubequest2 ssm start-session --target i-xxx`).
- **Critères d'acceptation** : shell ouvert sur les 3 nœuds depuis le terminal local.
- **Estimation** : S · **Dépend de** : KQ-03

### KQ-05 · Scripts utilitaires start/stop/connect
- **Description** : petit script (`scripts/cluster.sh start|stop|status|ssh <node>`) basé sur la CLI, en filtrant sur le tag `group-XX`. Rappel : pas de droit `terminate`, seulement start/stop/reboot.
- **Critères d'acceptation** : une commande démarre les 3 nœuds et attend l'état `running` ; une commande les arrête.
- **Estimation** : S · **Dépend de** : KQ-04

---

## EPIC 1 — Préparation des nœuds

### KQ-10 · Inventaire des nœuds
- **Description** : relever pour chaque nœud : instance ID, IP privée, IP publique (Elastic IP fixe uniquement sur node-1), type (t4g.medium = ARM64, 2 vCPU, 4 GiB), OS, taille disque.
- **Critères d'acceptation** : tableau d'inventaire dans `docs/inventory.md`. Les IP **privées** sont celles utilisées par le cluster (elles ne changent pas au redémarrage, contrairement aux IP publiques de node-2/3).
- **Estimation** : S · **Dépend de** : KQ-04

### KQ-11 · Snapshot « état vierge » des 3 nœuds
- **Description** : avant toute modification, créer un snapshot de chaque instance (EC2 → Snapshots → Create snapshot, type *Instance*, cocher *Copy tags*, description `vierge node-X`).
- **Critères d'acceptation** : 3 snapshots en statut `Completed`.
- **Estimation** : S · **Dépend de** : KQ-10

### KQ-12 · Prérequis système Kubernetes (les 3 nœuds)
- **Description** : hostname explicite, désactivation du swap (persistante), modules `overlay` et `br_netfilter`, sysctl `net.ipv4.ip_forward=1` et `net.bridge.bridge-nf-call-iptables=1`, synchro horaire.
- **Critères d'acceptation** : configuration persistante après un reboot (vérifier `swapon --show` vide, `sysctl` corrects).
- **Estimation** : M · **Dépend de** : KQ-11

### KQ-13 · Installer le runtime de conteneurs (containerd)
- **Description** : installer containerd (ARM64), cgroup driver `systemd`, service activé au boot.
- **Critères d'acceptation** : `systemctl is-enabled containerd` = enabled sur les 3 nœuds ; `ctr version` OK.
- **Estimation** : S · **Dépend de** : KQ-12

### KQ-14 · Installer kubeadm / kubelet / kubectl
- **Description** : même version mineure sur les 3 nœuds, paquets verrouillés (versionlock), kubelet activé.
- **Critères d'acceptation** : `kubeadm version` identique partout.
- **Estimation** : S · **Dépend de** : KQ-13

### KQ-15 · Automatiser la préparation (Ansible ou script)
- **Description** : rendre KQ-12 → KQ-14 rejouables (playbook Ansible via SSM, ou script bash idempotent stocké dans le repo). Utile si on restaure un snapshot vierge.
- **Critères d'acceptation** : un nœud restauré « launch state » redevient prêt en une commande.
- **Estimation** : M · **Dépend de** : KQ-14

---

## EPIC 2 — Bootstrap du cluster

### KQ-20 · Initialiser le control plane sur node-1
- **Description** : `kubeadm init` sur node-1 avec `--apiserver-advertise-address=<IP privée node-1>` et un `--pod-network-cidr` compatible avec la CNI choisie. Copier le kubeconfig.
- **Critères d'acceptation** : `kubectl get nodes` montre node-1 (NotReady avant la CNI, normal).
- **⚠️ Attention** : kubeadm exige 2 vCPU pour le control plane → ne **jamais** passer node-1 en c6g/c7g.medium (1 vCPU).
- **Estimation** : M · **Dépend de** : KQ-14

### KQ-21 · Installer la CNI
- **Description** : installer Calico, Cilium ou Flannel (images ARM64). Le trafic interne entre nœuds est entièrement ouvert, donc pas de règle Security Group à ajouter.
- **Critères d'acceptation** : node-1 `Ready`, pods `kube-system` et CNI en `Running`.
- **Estimation** : S · **Dépend de** : KQ-20

### KQ-22 · Joindre node-2 et node-3
- **Description** : `kubeadm join` avec l'IP privée de node-1. Ajouter des labels de rôle (`node-role.kubernetes.io/worker`).
- **Critères d'acceptation** : 3 nœuds `Ready`.
- **Estimation** : S · **Dépend de** : KQ-21

### KQ-23 · Accès kubectl depuis le poste local
- **Description** : le port 6443 n'est **pas** ouvert depuis Internet (seulement 80/443). Options : utiliser kubectl directement sur node-1 via SSM, ou un port-forward SSM (`AWS-StartPortForwardingSession` vers 6443).
- **Critères d'acceptation** : méthode documentée et testée par chaque membre.
- **Estimation** : S · **Dépend de** : KQ-22

### KQ-24 · Tester la survie au shutdown de 21h
- **Description** : les instances sont éteintes chaque jour à 21h (Paris). Éteindre/rallumer les 3 nœuds et vérifier que le cluster revient seul.
- **Critères d'acceptation** : après redémarrage, 3 nœuds `Ready` et tous les pods repartent sans intervention.
- **Estimation** : S · **Dépend de** : KQ-22

### KQ-25 · Snapshot « cluster OK »
- **Description** : snapshot des 3 nœuds une fois le cluster fonctionnel (description `cluster ok node-X`).
- **Critères d'acceptation** : 3 snapshots `Completed`, référencés dans `docs/snapshots.md`.
- **Estimation** : S · **Dépend de** : KQ-24

---

## EPIC 3 — Réseau & exposition

### KQ-30 · Déployer un Ingress Controller exposé sur 80/443
- **Description** : seuls les ports 80 et 443 sont ouverts, et seul node-1 a une IP publique fixe (Elastic IP). Les NodePorts (30000-32767) ne sont **pas** joignables. → Déployer Traefik (ingress-nginx n'est plus maintenu depuis mars 2026) en `hostPort` 80/443, épinglé sur node-1 (nodeSelector + toleration du taint control-plane).
- **Critères d'acceptation** : `curl http://<EIP node-1>` répond (404 du controller par défaut).
- **Estimation** : M · **Dépend de** : KQ-22

### KQ-31 · Nom de domaine / DNS
- **Description** : pointer un nom (domaine perso, ou `nip.io`/`sslip.io` sur l'EIP) vers l'Elastic IP de node-1.
- **Critères d'acceptation** : `curl http://app.<EIP>.nip.io` atteint l'ingress.
- **Estimation** : S · **Dépend de** : KQ-30

### KQ-32 · TLS avec cert-manager + Let's Encrypt
- **Description** : installer cert-manager, ClusterIssuer Let's Encrypt (challenge HTTP-01 via le port 80).
- **Critères d'acceptation** : `https://...` avec certificat valide.
- **Estimation** : M · **Dépend de** : KQ-31

### KQ-33 · Déploiement de test (smoke test)
- **Description** : déployer une app simple (ex. `nginx` / `traefik/whoami`, image multi-arch) avec Service + Ingress.
- **Critères d'acceptation** : app accessible en HTTPS depuis Internet, réplicas répartis sur plusieurs nœuds.
- **Estimation** : S · **Dépend de** : KQ-32

---

## EPIC 4 — Stockage persistant (EFS)

### KQ-40 · Vérifier et préparer /mnt/efs
- **Description** : vérifier le montage (`df -h` → `127.0.0.1:/ … /mnt/efs`) sur les 3 nœuds. En cas de « Permission denied », lancer **une seule fois** `sudo chmod 1777 /mnt/efs`.
- **Critères d'acceptation** : un fichier créé sur node-2 est lisible depuis node-3.
- **Estimation** : S

### KQ-41 · StorageClass dynamique sur EFS
- **Description** : EFS étant monté sur tous les nœuds au même chemin, un volume écrit par un pod reste accessible même s'il est replanifié ailleurs. Installer `local-path-provisioner` configuré sur `/mnt/efs/k8s` (ou des PV `hostPath` statiques) et en faire la StorageClass par défaut.
- **Critères d'acceptation** : un PVC est `Bound` ; les données survivent à la suppression du pod et à son déplacement sur un autre nœud.
- **Estimation** : M · **Dépend de** : KQ-40, KQ-22

### KQ-42 · Surveiller la limite de 20 Go
- **Description** : limite **dure** de 20 Go par groupe (au-delà : alerte, puis passage en lecture seule). Mettre un script/cron `du -sh /mnt/efs` ou une alerte dans le monitoring (cf. KQ-71). Ne pas y stocker d'images, de logs volumineux ni de backups inutiles.
- **Critères d'acceptation** : usage visible et alerte à ~80 % (16 Go).
- **Estimation** : S · **Dépend de** : KQ-41

---

## EPIC 5 — Sauvegarde & résilience

### KQ-50 · Procédure de snapshot/restauration documentée
- **Description** : rédiger `docs/runbook-snapshots.md` : créer un snapshot, retrouver un snapshot par Volume ID, restaurer via *Actions → Monitor and troubleshoot → Replace root volume* (source Snapshot, cocher *Delete replaced root volume*), restaurer l'état initial (*Launch state*).
- **Critères d'acceptation** : une restauration testée de bout en bout sur un nœud worker (2-5 min).
- **Estimation** : M · **Dépend de** : KQ-25

### KQ-51 · Sauvegarde etcd
- **Description** : `etcdctl snapshot save` planifié (CronJob ou cron sur node-1) vers `/mnt/efs/backups/etcd` avec rotation (garder les N derniers pour rester sous 20 Go).
- **Critères d'acceptation** : restauration etcd testée au moins une fois.
- **Estimation** : M · **Dépend de** : KQ-41

### KQ-52 · Procédure « insufficient capacity »
- **Description** : documenter : réessayer après quelques minutes, sinon instance arrêtée → *Actions → Instance settings → Change instance type* → c6g.medium ou c7g.medium (1 vCPU / 2 GiB), puis revenir en t4g.medium dès que possible. Rappel : **workers uniquement** (cf. KQ-20).
- **Critères d'acceptation** : section présente dans le runbook.
- **Estimation** : S

---

## EPIC 6 — Application *(à adapter au sujet officiel)*

### KQ-60 · Analyser le sujet et choisir l'application
- **Description** : récupérer le sujet KubeQuest2 (intranet Epitech) et lister les exigences (app, base de données, replicas, scaling…).
- **Estimation** : S

### KQ-61 · Conteneuriser l'application (multi-arch ARM64)
- **Description** : Dockerfile, build `linux/arm64` (les nœuds sont des Graviton), push sur un registry (GHCR / Docker Hub).
- **Critères d'acceptation** : `docker manifest inspect` montre `arm64`.
- **Estimation** : M

### KQ-62 · Manifests Kubernetes / Helm chart
- **Description** : Deployment, Service, Ingress, ConfigMap, Secret, PVC, probes liveness/readiness, `requests`/`limits` (nœuds de 4 GiB seulement).
- **Critères d'acceptation** : `helm install` déploie l'app accessible en HTTPS.
- **Estimation** : L · **Dépend de** : KQ-33, KQ-41, KQ-61

### KQ-63 · Base de données persistante
- **Description** : StatefulSet (ou chart Bitnami) avec PVC sur la StorageClass EFS, secret pour les identifiants.
- **Critères d'acceptation** : données conservées après redémarrage du cluster.
- **Estimation** : M · **Dépend de** : KQ-41

### KQ-64 · Haute disponibilité & scaling
- **Description** : ≥ 2 réplicas, `podAntiAffinity`, PodDisruptionBudget, metrics-server + HPA.
- **Critères d'acceptation** : coupure d'un worker sans interruption du service ; HPA réagit à une charge.
- **Estimation** : M · **Dépend de** : KQ-62

---

## EPIC 7 — Observabilité *(probable)*

### KQ-70 · metrics-server
- **Critères d'acceptation** : `kubectl top nodes` fonctionne.
- **Estimation** : S

### KQ-71 · Prometheus + Grafana
- **Description** : kube-prometheus-stack avec ressources **réduites** (RAM limitée), rétention courte, stockage PVC sur EFS (attention aux 20 Go). Grafana exposé via Ingress HTTPS.
- **Critères d'acceptation** : dashboards nœuds/pods ; alerte usage EFS (KQ-42).
- **Estimation** : L · **Dépend de** : KQ-32, KQ-41

### KQ-72 · Centralisation des logs
- **Description** : Loki + Promtail (léger) ou équivalent.
- **Estimation** : M · **Dépend de** : KQ-71

---

## EPIC 8 — CI/CD & GitOps *(probable)*

### KQ-80 · Repo Git structuré
- **Description** : `infra/` (scripts, Ansible), `k8s/` ou `charts/`, `docs/`, `.github/workflows/`.
- **Estimation** : S

### KQ-81 · Pipeline CI
- **Description** : lint (hadolint, kubeconform/helm lint), build image multi-arch, push au registry.
- **Estimation** : M · **Dépend de** : KQ-61, KQ-80

### KQ-82 · Déploiement GitOps (Argo CD ou Flux)
- **Description** : Argo CD dans le cluster, qui synchronise `k8s/` depuis le repo. UI exposée en HTTPS.
- **Critères d'acceptation** : un commit modifiant le tag d'image redéploie l'app automatiquement.
- **Estimation** : L · **Dépend de** : KQ-62, KQ-81

---

## EPIC 9 — Sécurité & documentation

### KQ-90 · Durcissement minimal
- **Description** : Namespaces par composant, RBAC, NetworkPolicies (si CNI compatible), secrets hors du repo (Sealed Secrets / SOPS), Pod Security Admission `baseline`.
- **Estimation** : M

### KQ-91 · Documentation finale & soutenance
- **Description** : schéma d'architecture, README (démarrage du cluster après le shutdown de 21h, accès, URLs), runbooks, répartition des tâches.
- **Estimation** : M

---

## Ordre de réalisation conseillé

```
KQ-01 → 02 → 03 → 04 → 10 → 11 → 12 → 13 → 14 → 20 → 21 → 22 → 24 → 25
                                                       ↓
                                  30 → 31 → 32 → 33    40 → 41 → 42
                                              ↓          ↓
                                  60 → 61 → 62 → 63 → 64
                                              ↓
                                  70 → 71 → 72   80 → 81 → 82   50 / 51 / 52 / 90 / 91
```

## Règles d'or (à rappeler à toute l'équipe)
1. **Toujours vérifier la région** en haut à droite de la console.
2. **Éteindre les instances** après usage (sinon coupure auto à 21h).
3. **Snapshot avant toute manip risquée.**
4. **EFS ≤ 20 Go.**
5. **Images ARM64** obligatoires.
6. Ne pas changer le type d'instance du **control plane** (node-1).
