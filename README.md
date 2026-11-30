# Infrastructure Kubernetes — Choix Techniques & Architecture

## 1. Architecture & Provisioning (Ansible + K3s / Kubeadm)
* **Outil imposé :** Ansible.
* **Distribution choisie :** **K3s** *(ou Kubeadm — à adapter selon le playbook)*.
* **Justification :** Les instances AWS sont éteintes automatiquement chaque soir. Ansible garantit un déploiement reproductible et idempotent en quelques minutes. K3s offre une empreinte mémoire réduite (idéale pour économiser les ressources CPU/RAM sur les nœuds workers tout en restant 100 % conforme à la CNCF).

## 2. Exposition Réseau & HTTPS (Ingress Nginx + Cert-Manager + sslip.io)
* **Choix :** `ingress-nginx` couplé à `cert-manager` (Let's Encrypt) et `sslip.io`.
* **Justification :** 
  * L'infrastructure AWS ne fournit pas de LoadBalancer managé ni de DNS wildcard : l'exposition passe par un `NodePort` sur l'IP publique fixe de `kube-1`.
  * `ingress-nginx` est mature, léger et supporte nativement les annotations de `cert-manager` pour générer automatiquement des certificats TLS valides (HTTPS) sur des domaines dynamiques `*.<IP_KUBE_1>.sslip.io`.

## 3. Tableau de Bord (Headlamp)
* **Choix :** **Headlamp** (plutôt que `kubernetes-dashboard`).
* **Justification :** Headlamp est un projet officiel CNCF moderne, léger et extensible. Contrairement à `kubernetes-dashboard` qui nécessite souvent des contournements complexes pour l'authentification externe, Headlamp intègre nativement le support **OIDC** (Dex/Keycloak) et respecte strictement les droits RBAC de l'utilisateur connecté.

## 4. Supervision & Journalisation (kube-prometheus-stack + Loki)
* **Choix :** `kube-prometheus-stack` (Prometheus + Grafana + Alertmanager) et `Loki` (avec Promtail/Alloy).
* **Justification :** 
  * `kube-prometheus-stack` fournit clé en main les métriques système des nœuds, de l'API Kubernetes et des tableaux de bord Grafana préconfigurés avec alertes.
  * `Loki` s'intègre directement comme source de données dans la même instance Grafana et n'indexe que les métadonnées (labels) des logs plutôt que tout le texte, réduisant drastiquement la consommation de RAM et de stockage sur EFS par rapport à une stack ELK.

## 5. GitOps & Templating (ArgoCD + Kustomize + Helm)
* **Choix :** **ArgoCD** et **Kustomize**.
* **Justification :** 
  * Contrairement à FluxCD qui fonctionne uniquement en ligne de commande, ArgoCD dispose d'une interface web complète permettant de visualiser l'arbre des ressources, l'état de synchronisation (`Synced` / `Healthy`), les logs et l'authentification OIDC.
  * Kustomize est intégré nativement dans `kubectl` et ArgoCD, permettant de surcharger proprement des manifestes sans dupliquer le code YAML entre les composants d'infrastructure.

## 6. Gestion des Secrets (Sealed Secrets)
* **Choix :** **Bitnami Sealed Secrets** (plutôt que External Secrets).
* **Justification :** Le laboratoire ne fournit pas de gestionnaire de secrets externe (comme HashiCorp Vault ou AWS Secrets Manager configuré). Sealed Secrets permet de chiffrer asymétriquement les secrets localement via `kubeseal` pour les stocker en toute sécurité dans Git ; seul le contrôleur dans le cluster détient la clé privée pour les déchiffrer.

## 7. Authentification Unifiée OIDC (Keycloak + Dex)
* **Choix :** **Keycloak** comme fournisseur d'identité (IdP) fédéré par **Dex**.
* **Justification :** Le sujet impose l'utilisation de **Dex** sans annuaire d'entreprise externe. Keycloak est auto-hébergé dans le cluster pour gérer les utilisateurs et les groupes, tandis que Dex agit comme courtier OIDC centralisé pour unifier l'authentification vers l'API Kubernetes (`kubectl`), ArgoCD, Grafana et Headlamp.