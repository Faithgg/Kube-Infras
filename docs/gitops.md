# GitOps avec Argo CD

Argo CD (namespace `argocd`) compare en continu le cluster avec les dépôts Git et applique
les écarts. Seule l'application racine `gitops/root.yaml` est déclarée à la main (par
Ansible) ; elle déploie tout le dossier `gitops/apps/`.

- Interface : https://argocd.51-24-207-119.sslip.io (utilisateur `admin`)
- Mot de passe initial :
  `kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d; echo`

## Applications

| Application | Source | Contenu |
|---|---|---|
| `root` | `Kube-Infras/gitops/apps` | déclare toutes les autres |
| `whoami` | `Kube-Infras/k8s/whoami` | démo GitOps |
| `registry` | `Kube-Infras/k8s/registry` | registry d'images privé |
| `kube-app-db` | chart Oracle `mysql-innodbcluster` + `Kube-Infras/helm-values/kube-app-db.yaml` | base MySQL |
| `kube-app` | `Kube-Infras/charts/kube-app` | application (https://app.51-24-207-119.sslip.io) |
| `kube-app-db-guard` | `Kube-Infras/k8s/kube-app-db-guard` | CronJob : relance MySQL après un arrêt complet (toutes les 5 min, ne fait rien si la base est ONLINE) |
| `kube-app-db-backup` | `Kube-Infras/k8s/kube-app-db-backup` | CronJob : sauvegarde quotidienne du schéma `app` sur EFS, 7 jours gardés (voir `docs/runbook-mysql.md`) |
| `keycloak` | `Kube-Infras/k8s/keycloak` | Keycloak (comptes et groupes) + sa base PostgreSQL + sauvegarde du soir (voir `docs/auth.md`) |
| `dex` | chart officiel `dexidp/dex` + `Kube-Infras/helm-values/dex.yaml` | OIDC du cluster, fédéré à Keycloak |

Repartition : **Kube-App** = code + Dockerfile + build GitHub Actions (Docker Hub) ;
**Kube-Infras** = tout ce qui est Kubernetes (chart, valeurs MySQL, secrets via Ansible).

Livrer une version de l'application : construire l'image ARM64 dans le cluster
(`bash ~/kq/scripts/build-app.sh 1.0.2`, depuis le code de Kube-App), puis changer `image.tag`
dans `charts/kube-app/values.yaml` + `git push`.

## Validation (2026-12-01)

| Vérification | Résultat |
|---|---|
| `ansible-playbook site.yml --tags argocd` | `failed=0`, 5 pods Argo CD `Running` |
| Applications `root` et `whoami` | `Synced` / `Healthy` |
| https://argocd.51-24-207-119.sslip.io | 200, certificat Let's Encrypt valide |
| Boucle GitOps : `replicas: 2 → 3` poussé dans Git (commit `34748d0`) | appliqué par Argo CD sans commande manuelle : `whoami 3/3` |

| Application `kube-app` 1.0.1 | `Synced` / `Healthy`, 2 pods sur kube-2 et kube-3, compteur 0 → 3 par l'API, HTTPS valide |
| Registry sans identifiant | refusé (`401`) |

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

Autres pièges (application) : les Jobs de hook doivent avoir un nom unique (`generateName`) ;
l'anti-affinité des pods web doit cibler `component: web`, sinon elle bloque aussi le Job de
migration (interblocage lors d'une mise à jour).
