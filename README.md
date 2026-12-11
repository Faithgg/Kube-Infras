# Kube-Infras — KubeQuest2, groupe 47

Dépôt **infrastructure** du projet : il décrit le cluster Kubernetes et tous les outils
qui tournent dessus. L'application elle-même vit dans
[Kube-App](https://github.com/Faithgg/Kube-App).

| Dossier | Contenu |
|---|---|
| `ansible/` | Provisionnement complet : 3 nœuds AWS → cluster kubeadm → plateforme (voir `ansible/README.md`) |
| `helm-values/` | Valeurs des charts Helm (Traefik, cert-manager, monitoring, Loki, Alloy, Headlamp…) |
| `k8s/` | Manifests Kubernetes et kustomizations |
| `charts/` | Chart Helm de l'application (`charts/kube-app`), deploye par Argo CD |
| `gitops/` | Applications Argo CD : `root.yaml` (installée par Ansible) déploie tout `gitops/apps/` depuis Git |
| `kubequest.sh` | Point d'entrée unique (installation, état, accès, tests, sauvegarde, reset) |
| `scripts/` | Sauvegarde etcd, restauration MySQL, build de l'image, scripts de test |
| `docs/` | Choix techniques (`docs/choix-techniques.md`), inventaire, runbooks, alerting |

## Un seul point d'entrée : `kubequest.sh`

À lancer sur kube-1 (session Session Manager, utilisateur `ssm-user`) :

```bash
git clone https://github.com/Faithgg/Kube-Infras.git ~/kq   # la première fois
~/kq/kubequest.sh install    # prérequis + cluster + plateforme (Ansible), puis état et accès
~/kq/kubequest.sh status     # nœuds, pods en erreur, applications Argo CD, sauvegardes
~/kq/kubequest.sh access     # URLs et identifiants (Grafana, Argo CD, Headlamp)
~/kq/kubequest.sh test       # stockage, observabilité, restauration MySQL et etcd
~/kq/kubequest.sh update     # récupère GitHub et réapplique Ansible
~/kq/kubequest.sh backup     # sauvegarde MySQL immédiate
~/kq/kubequest.sh build 1.0.2   # image ARM64 de l'application dans le registry privé
~/kq/kubequest.sh reset      # détruit le cluster (confirmation demandée)
```

Le script ne fait qu'enchaîner des outils standards : Ansible pour l'installation, Argo CD pour
tout ce qui est dans Git, et les scripts de test de `scripts/`.

Aucun secret n'est stocké en clair dans ce dépôt : les mots de passe sont générés dans
le cluster.
