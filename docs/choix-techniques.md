# Choix techniques et architecture

> Document de départ rédigé par Faithgot GLIN-DAYI (branche `faithgot`), mis à jour le
> 2026-11-30 pour correspondre à ce qui tourne réellement sur le cluster.
> État : ✅ en place · 🟡 préparé · ⏳ à faire

| # | Domaine | Choix | État |
|---|---|---|---|
| 1 | Provisionnement | Ansible + **kubeadm** v1.37, Calico | ✅ |
| 2 | Exposition HTTPS | **Traefik** (hostPort 80/443) + cert-manager + sslip.io | ✅ |
| 3 | Tableau de bord | Headlamp | ✅ |
| 4 | Supervision, logs | kube-prometheus-stack + Loki + Alloy | ✅ (notifications Discord 🟡) |
| 5 | GitOps | Argo CD + kustomize (+ Helm) | ✅ |
| 6 | Secrets | Sealed Secrets | ⏳ |
| 7 | Authentification | Keycloak fédéré par dex (OIDC) | ⏳ |
| 8 | Application | Chart Helm maison + MySQL officiel Oracle (InnoDB Cluster) | ✅ |
| 9 | Registry d'images | `registry:3` dans le cluster, HTTPS + mot de passe | ✅ |

## 1. Architecture et provisionnement (Ansible + kubeadm)

- **Outil imposé :** Ansible. Un seul playbook (`ansible/site.yml`) construit les 3 nœuds,
  le cluster et toute la plateforme.
- **Distribution :** **kubeadm** v1.37 (1 control plane + 2 workers, ARM64 `t4g.medium`),
  CNI **Calico** v3.33.
- **Pourquoi kubeadm plutôt que K3s :** c'est le Kubernetes « standard » (composants
  séparés, etcd, certificats), donc ce qui est appris s'applique à n'importe quel cluster ;
  il permet aussi de sauvegarder etcd directement (sauvegarde quotidienne vers EFS).
  K3s aurait consommé moins de mémoire, mais 3 × 4 Go suffisent.
- **Justification de l'automatisation :** les instances AWS s'éteignent chaque soir et
  le sujet demande une reconstruction en direct. Reconstruction à blanc mesurée le
  2026-11-30 : **5 min 32**, et un second passage ne change rien (`changed=0`).
- **Stockage :** EFS monté sur les 3 nœuds, exposé par `local-path-provisioner` en mode
  partagé (StorageClass par défaut).

## 2. Exposition réseau et HTTPS (Traefik + cert-manager + sslip.io)

- **Choix :** **Traefik** + `cert-manager` (Let's Encrypt) + `sslip.io`.
- **Pourquoi :**
  - AWS ne nous fournit ni load balancer ni DNS. Traefik tourne donc sur **kube-1**, le
    seul nœud avec une IP publique fixe (Elastic IP), en **hostPort 80/443**. On obtient
    des URL propres en HTTPS standard, sans NodePort ni port exotique.
  - Traefik plutôt qu'ingress-nginx : le projet ingress-nginx est en fin de vie
    (maintenance arrêtée annoncée pour mars 2026), alors que Traefik est activement
    maintenu. C'est aussi celui de l'environnement docker-compose fourni avec l'application.
  - `cert-manager` émet automatiquement des certificats valides pour les noms
    `*.51-24-207-119.sslip.io` (émetteurs Let's Encrypt staging et prod).

## 3. Tableau de bord (Headlamp)

- **Choix :** **Headlamp** plutôt que `kubernetes-dashboard`.
- **Pourquoi :** `kubernetes-dashboard` est archivé (plus de correctifs) et Headlamp est
  son successeur officiel (SIG UI). Il gère nativement l'**OIDC** (dex/Keycloak) et
  respecte les droits RBAC de l'utilisateur connecté.
- **Sécurité :** le compte de service de Headlamp n'a **aucun droit** ; chacun se connecte
  avec son propre jeton (`headlamp-viewer` en lecture seule, `headlamp-admin` limité à 1 h).

## 4. Supervision et journalisation (kube-prometheus-stack + Loki + Alloy)

- **Choix :** `kube-prometheus-stack` (Prometheus, Grafana, Alertmanager), **Loki** et
  **Grafana Alloy** pour la collecte des logs (Promtail est en fin de vie).
- **Pourquoi :**
  - `kube-prometheus-stack` fournit d'emblée les métriques des nœuds et de l'API
    Kubernetes, des tableaux de bord Grafana et des règles d'alerte.
  - Loki s'ajoute comme source de données dans le même Grafana et n'indexe que les
    labels des logs, pas tout le texte : beaucoup moins de mémoire et de stockage sur EFS
    qu'une stack ELK. Mode monolithique, rétention 3 jours.
- **Alertes :** notifications vers Discord préparées (`docs/alerting.md`), activées dès
  que le secret du webhook est créé.

## 5. GitOps et templating (Argo CD + kustomize + Helm)

- **Choix :** **Argo CD** et **kustomize**, avec 2 dépôts : `Kube-Infras` (ce dépôt) et
  `Kube-App` (l'application).
- **Pourquoi :**
  - Argo CD a une interface web complète (arbre des ressources, état `Synced` / `Healthy`,
    logs) et gère l'authentification OIDC. Flux n'a pas d'interface web intégrée.
  - kustomize est intégré à `kubectl` et à Argo CD : on adapte des manifests sans dupliquer
    le YAML.
- **Mise en place :** Ansible installe Argo CD puis une seule application racine
  (`gitops/root.yaml`), qui déploie tout le dossier `gitops/apps/` depuis Git.

## 6. Gestion des secrets (Sealed Secrets)

- **Choix :** **Sealed Secrets** plutôt qu'External Secrets.
- **Pourquoi :** le laboratoire ne fournit pas de gestionnaire de secrets externe (Vault,
  AWS Secrets Manager). Sealed Secrets chiffre les secrets avec `kubeseal` pour pouvoir
  les stocker dans Git ; seul le contrôleur du cluster a la clé privée pour les déchiffrer.

## 7. Authentification unifiée OIDC (Keycloak + dex)

- **Choix :** **Keycloak** comme fournisseur d'identité, fédéré par **dex**.
- **Pourquoi Keycloak :** c'est l'IdP open source le plus répandu en entreprise (projet CNCF,
  version supportée chez Red Hat), avec groupes, fédération LDAP/AD et SAML. Zitadel était
  plus léger (Go, ~0,4 Go) mais bien moins connu ; la RAM disponible (~1 Go par nœud) suffit
  pour un Keycloak à 1 réplica (~540 Mo mesurés).
- **Pourquoi dex devant :** imposé par le sujet ; c'est le point d'entrée OIDC unique pour
  l'API Kubernetes (`kubectl`), Argo CD, Grafana et Headlamp. Changer d'IdP plus tard ne
  toucherait que dex.
- **Base de Keycloak :** PostgreSQL dédié (sa base de référence), pas le cluster MySQL de
  l'application : la Group Replication refuse les écritures dans des tables sans clé primaire,
  ce que font les anciennes migrations de Keycloak (essai du 2026-12-11, voir `docs/auth.md`).

## 8. Application et base de données (Helm + MySQL Oracle)

- **Choix :** chart Helm maison pour l'application (`charts/kube-app` dans ce dépôt ; le code est
  dans `Kube-App`) et chart
  **officiel d'Oracle** `mysql-innodbcluster` pour la base, piloté par l'opérateur MySQL.
- **Pourquoi Oracle plutôt que Bitnami :** le chart Bitnami est figé depuis août 2025 et ses
  images ne reçoivent plus de correctifs de sécurité ; celui d'Oracle est maintenu
  (2.3.2, MySQL 26.10, novembre 2026). Réglé à 1 serveur + 1 routeur pour tenir en mémoire.
- **ARM64 :** Oracle publie les images ARM sous des tags séparés (`-aarch64`) que l'opérateur
  ne sait pas choisir. Ansible les recopie dans notre registry sous les tags standards
  (Job `crane`, `k8s/mysql-mirror`) et l'InnoDBCluster tire ses images de ce registry.
- **Déploiement :** 2 réplicas, obligatoirement sur 2 nœuds différents (anti-affinité),
  remplacés un par un ; migrations Laravel dans un Job `PreSync` d'Argo CD, avec la nouvelle
  image, avant que les pods ne changent. Secrets (`APP_KEY`, mots de passe) générés dans le
  cluster par Ansible.

## 9. Registry privé (distribution `registry:3`)

- **Choix :** le registry officiel de la CNCF (`registry:3.1.2`) dans le cluster, exposé en
  HTTPS (`registry.51-24-207-119.sslip.io`, certificat Let's Encrypt), authentification
  htpasswd (bcrypt), stockage sur EFS.
- **Pourquoi :** imposé par le sujet (registry privé authentifié) ; tout reste dans notre
  cluster et est recréé par Ansible + Argo CD, sans dépendre d'un compte personnel.
- **Construction des images :** BuildKit *rootless* lancé en Job dans le cluster, donc
  directement en ARM64 sur nos nœuds (`scripts/build-app.sh <version>`, ~1 min).
