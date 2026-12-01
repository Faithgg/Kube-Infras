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
| `scripts/` | Sauvegarde etcd, scripts de test |
| `docs/` | Choix techniques (`docs/choix-techniques.md`), inventaire, runbooks, alerting |

Démarrage rapide (depuis kube-1) :

```bash
cd ansible
ansible-playbook site.yml      # ~6 min : cluster + plateforme
```

Aucun secret n'est stocké en clair dans ce dépôt : les mots de passe sont générés dans
le cluster.
