# GitOps avec Argo CD

Argo CD (namespace `argocd`) compare en continu le cluster avec les dépôts Git et applique
les écarts. Seule l'application racine `gitops/root.yaml` est déclarée à la main (par
Ansible) ; elle déploie tout le dossier `gitops/apps/`.

- Interface : https://argocd.51-24-207-119.sslip.io (utilisateur `admin`)
- Mot de passe initial :
  `kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d; echo`

## Validation (2026-12-01)

| Vérification | Résultat |
|---|---|
| `ansible-playbook site.yml --tags argocd` | `failed=0`, 5 pods Argo CD `Running` |
| Applications `root` et `whoami` | `Synced` / `Healthy` |
| https://argocd.51-24-207-119.sslip.io | 200, certificat Let's Encrypt valide |
| Boucle GitOps : `replicas: 2 → 3` poussé dans Git (commit `34748d0`) | appliqué par Argo CD sans commande manuelle : `whoami 3/3` |

Piège rencontré : ne pas mettre de label global `app.kubernetes.io/part-of` dans les valeurs
du chart. Argo CD retrouve ses ConfigMaps par `part-of=argocd` ; le remplacer fait planter
`argocd-server` et `argocd-application-controller` (`configmap "argocd-cm" not found`).

## Accès aux dépôts

Les dépôts `Faithgg/Kube-Infras` et `Faithgg/Kube-App` sont **publics** : Argo CD les lit
en HTTPS sans identifiant, il n'y a donc aucune clé à gérer. C'est sans risque car aucun
secret n'est stocké dans Git (mots de passe générés dans le cluster, puis Sealed Secrets).
Seuls les membres du groupe peuvent écrire dans les dépôts.

Pour repasser un dépôt en privé, il faudrait une **clé de déploiement en lecture seule**
par dépôt (GitHub → dépôt → *Settings → Deploy keys*, sans « Allow write access ») et un
Secret Argo CD de type `repository` contenant la clé privée.

### Première mise en place

```bash
git clone https://github.com/Faithgg/Kube-Infras.git ~/kq
cd ~/kq/ansible && ansible-playbook site.yml --tags argocd
```

### Mettre à jour kube-1 depuis GitHub

```bash
bash ~/kq/scripts/sync-repo.sh
```
