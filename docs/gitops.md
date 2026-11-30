# GitOps avec Argo CD

Argo CD (namespace `argocd`) compare en continu le cluster avec les dépôts Git et applique
les écarts. Seule l'application racine `gitops/root.yaml` est déclarée à la main (par
Ansible) ; elle déploie tout le dossier `gitops/apps/`.

- Interface : https://argocd.51-24-207-119.sslip.io (utilisateur `admin`)
- Mot de passe initial :
  `kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d; echo`

## Dépôts privés : clés de déploiement

Les dépôts `Faithgg/Kube-Infras` et `Faithgg/Kube-App` sont **privés**. Argo CD les lit en
SSH avec une **clé de déploiement par dépôt, en lecture seule** (GitHub refuse la même clé
sur deux dépôts) :

| Élément | Où |
|---|---|
| Clé privée | kube-1, `/etc/kubequest/deploy-keys/<dépôt>` (root, 0600) + Secret `argocd/repo-<dépôt>` |
| Clé publique | GitHub → dépôt → *Settings → Deploy keys*, **sans** « Allow write access » |

Les clés privées ne vont jamais dans Git. Si une clé fuit : la supprimer dans GitHub,
effacer le fichier sur kube-1 et relancer `ansible-playbook site.yml --tags argocd`
(une nouvelle clé est générée et affichée à la fin).

### Première mise en place (une seule fois)

1. Sur kube-1, générer la clé du dépôt infra et l'afficher :
   ```bash
   sudo install -d -m 700 /etc/kubequest/deploy-keys
   sudo ssh-keygen -q -t ed25519 -N '' -C argocd-kube-infras -f /etc/kubequest/deploy-keys/kube-infras
   sudo cat /etc/kubequest/deploy-keys/kube-infras.pub
   ```
2. L'ajouter dans GitHub (`Kube-Infras` → *Settings → Deploy keys*, lecture seule).
3. Récupérer le dépôt sur kube-1 : `bash ~/kq/scripts/sync-repo.sh` (ou, la première
   fois, copier le script à la main).
4. `cd ~/kq/ansible && ansible-playbook site.yml --tags argocd` : crée la clé de
   `Kube-App`, installe Argo CD et les Secrets, puis affiche les clés publiques.
5. Ajouter la clé `argocd-kube-app` dans `Kube-App` → *Deploy keys*.

### Mettre à jour kube-1 depuis GitHub

```bash
bash ~/kq/scripts/sync-repo.sh
```
