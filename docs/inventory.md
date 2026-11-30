# Inventaire — groupe 47

- Compte AWS : `kubequest2-group-47`
- Région : `eu-west-2` (Londres), zone `eu-west-2a`
- OS : Amazon Linux 2023 (ARM64), `t4g.medium` (2 vCPU, 4 Go)
- Kubernetes : v1.37.2 (kubeadm), containerd 2.2.7, Calico v3.33.0
- Pod CIDR : `192.168.0.0/16`

| Nœud | Rôle | Instance ID | IP privée | IP publique |
|---|---|---|---|---|
| kube-1 (instance `ec2-group-47-node-1`) | control plane | i-0a262be6e808681fb | 10.0.0.140 | 51.24.207.119 (Elastic IP) |
| kube-2 (instance `ec2-group-47-node-2`) | worker | i-08dfeb21899671343 | 10.0.0.131 | dynamique |
| kube-3 (instance `ec2-group-47-node-3`) | worker | i-067d2c0917b3c8195 | 10.0.0.75 | dynamique |

## Provisionnement Ansible

- Playbooks dans `ansible/` (détail : `ansible/README.md`) ; poste de contrôle = kube-1 (copie dans `/home/ssm-user/kq/ansible`)
- Connexion : SSH en `ec2-user` par les IP privées, clé `~/.ssh/id_ed25519` de `ssm-user` sur kube-1
- Prérequis manuels, une seule fois : `bootstrap-control.sh` sur kube-1, puis `authorize-key.sh` sur chaque nœud
- **Depuis le 2026-11-29, `site.yml` construit tout** : nœuds + kubeadm + Calico (tag `cluster`), puis stockage EFS, metrics-server, Traefik, cert-manager, observabilité, Headlamp (tag `platform`) et la sauvegarde etcd (tag `etcd-backup`). Les scripts `scripts/install-*.sh` ne servent plus qu'à titre de référence.
- Releases Helm idempotentes sans collection externe : empreinte des valeurs stockée dans la description de la release
- local-path via kustomize (`k8s/storage/`) : manifest officiel v0.0.37 + patchs (dossier EFS, StorageClass par défaut)
- 2026-11-29, sur le cluster existant : 1er passage complet `failed=0` ; 4e passage `changed=0` sur les 3 nœuds en 1 min 01 (idempotence)
- Détruire : `ansible-playbook reset.yml -e confirm=yes`
- **Reconstruction à blanc rejouée le 2026-11-30** (démo de soutenance) : `reset.yml` 17 s, puis `site.yml` **5 min 32 s**, `failed=0` ; 3 nœuds `Ready`, 32 pods `Running`, 7 releases en révision 1, certificats Grafana/Headlamp réémis. Passage suivant : 58 s, seule la 1re sauvegarde etcd (correctif : les sauvegardes de l'ancien cluster sur EFS ne comptent plus) ; passage d'après : `changed=0` sur les 3 nœuds en 55 s. `test-monitoring.sh` : OK
- Effets d'une reconstruction : nouveau mot de passe Grafana (`kubectl -n monitoring get secret grafana-admin -o jsonpath='{.data.admin-password}' | base64 -d`), nouveaux tokens Headlamp, nouveaux PV (les anciens dossiers restent dans `/mnt/efs/k8s`)

## Snapshots

| Description | Snapshot ID | Date |
|---|---|---|
| group-47 vierge node-1 | snap-03141935f925f2db0 | 2026-11-13 |
| group-47 vierge node-2 | snap-0d63b6fc62c7bec4b | 2026-11-13 |
| group-47 vierge node-3 | snap-04f86cf6123cfc5c5 | 2026-11-13 |
| group-47 cluster-ok node-1 | snap-0091d8c9392c563ef | 2026-11-13 |
| group-47 cluster-ok node-2 | snap-0330461bd57f8a28c | 2026-11-13 |
| group-47 cluster-ok node-3 | snap-0b02afa8e8377aa61 | 2026-11-13 |
| avant reconstruction Ansible 2026-11-30 kube-1 | snap-0f2567501ad73a362 | 2026-11-30 |
| avant reconstruction Ansible 2026-11-30 kube-2 | snap-05e1033e002da3442 | 2026-11-30 |
| avant reconstruction Ansible 2026-11-30 kube-3 | snap-06576f4139310564d | 2026-11-30 |

Les snapshots « cluster-ok » datent d'avant la reconstruction par Ansible (nœuds nommés node-1/2/3, Traefik et cert-manager installés à la main).

Test d'arrêt/redémarrage réalisé le 2026-11-13 : les 3 nœuds reviennent `Ready` et tous les pods repartent sans intervention.

## Exposition web

> Réinstallé à la main (Helm) le 2026-11-13 après la reconstruction par Ansible. À reprendre dans le dépôt GitOps infra.

- Ingress : Traefik (chart Helm, namespace `traefik`), épinglé sur kube-1 en hostPort 80/443
- TLS : cert-manager (namespace `cert-manager`), ClusterIssuers `letsencrypt-staging` et `letsencrypt-prod` (challenge HTTP-01)
- DNS : `*.51-24-207-119.sslip.io` pointe vers l'Elastic IP de kube-1
- Test : https://whoami.51-24-207-119.sslip.io (2 réplicas, un par worker)
- Les fichiers sont dans `helm-values/` et `k8s/`, et copiés sur kube-1 dans `/home/ssm-user/kq`

## Stockage persistant

> StorageClass supprimée lors de la reconstruction du 2026-11-13, à redéployer via GitOps (`scripts/install-storage.sh` en attendant). Les données sur EFS sont intactes.

- StorageClass par défaut : `local-path` (local-path-provisioner en mode `sharedFileSystemPath`)
- Les volumes sont créés dans `/mnt/efs/k8s`, partagé entre les 3 nœuds : un pod retrouve ses données sur n'importe quel nœud
- Test du 2026-11-13 (`scripts/test-storage.sh`) : volume écrit depuis node-2, relu et complété depuis node-3
- Limite EFS : 20 Go par groupe. Vérifier avec `sudo du -sh /mnt/efs`

## Sauvegarde etcd

- Script : `/usr/local/bin/backup-etcd.sh` sur node-1 (source : `scripts/backup-etcd.sh`)
- Planification : timer systemd `backup-etcd.timer`, tous les jours à 20h30 (Paris), avant l'arrêt de 21h
- Destination : `/mnt/efs/backups/etcd/`, 7 dernières sauvegardes conservées
- etcd 3.7.0 ; `etcdctl` et `etcdutl` installés dans `/usr/local/bin`
- Restauration : test sans risque validé le 2026-11-27 (11 s) ; procédure complète dans [runbook-etcd.md](runbook-etcd.md)
- Supervision : métriques `etcd_backup_*` (collecteur textfile de node-exporter), alerte `EtcdBackupTooOld` (> 26 h)
- Rattrapage au démarrage réparé le 2026-11-27 (échouait sur EFS pas encore prêt), vérifié au vrai boot du 2026-11-29 : `etcd-2026-11-29-1434.db` créé 1 min après le démarrage

## Fichiers sur EFS

- `/mnt/efs/prepare-node.sh` : script de préparation d'un nœud (copie de `scripts/prepare-node.sh`)
- `/mnt/efs/k8s-minor` : version mineure Kubernetes commune aux 3 nœuds

## Observabilité

> Installé le 2026-11-20 avec `scripts/install-monitoring.sh` ; `scripts/test-monitoring.sh` : 6/6 OK. StorageClass `local-path` redéployée le même jour (`scripts/install-storage.sh`).

- metrics-server (kube-system) : `kubectl top`, HPA
- kube-prometheus-stack, release `monitoring` (namespace `monitoring`) : Prometheus (rétention 3 j, PVC 2 Gi), Grafana, Alertmanager
- Loki monolithique (chart `grafana-community/loki`, PVC 2 Gi, rétention 72 h) + Alloy en DaemonSet
- Grafana : https://grafana.51-24-207-119.sslip.io, utilisateur `admin`, mot de passe dans le secret `monitoring/grafana-admin`
- Alertes EFS : > 16 Go (warning), > 19 Go (critical)
- Vérification : `scripts/test-monitoring.sh`
- Tableau de bord « KubeQuest - vue d'ensemble » : https://grafana.51-24-207-119.sslip.io/d/kubequest (`k8s/monitoring/dashboard-kubequest.yaml`), déployé le 2026-11-27
- Survie aux arrêts de 21 h vérifiée le 2026-11-27 : tous les pods de supervision redémarrent seuls
- Versions des charts : metrics-server 3.14.0, kube-prometheus-stack 93.6.0, loki 21.4.2 (app 3.7.10), alloy 1.16.0
- Notifications Alertmanager → Discord : **préparées, pas activées** (`helm-values/alertmanager-discord.yaml`, procédure `docs/alerting.md`)
- Grafana limité à 512 Mi : avec 256 Mi il était tué au démarrage (OOMKilled)
- Base SQLite de Grafana en mémoire (tmpfs 64 Mi) depuis le 2026-11-29 : sur disque, l'arrêt brutal de 21h l'avait abîmée et Grafana restait en CrashLoopBackOff au démarrage
- Mémoire après installation : kube-1 65 %, kube-2 39 %, kube-3 59 %

## Dashboard (Headlamp)

- Installé le 2026-11-29 : chart `headlamp/headlamp` 0.46.0, namespace `headlamp` (`scripts/install-headlamp.sh`)
- https://headlamp.51-24-207-119.sslip.io (certificat Let's Encrypt `headlamp-tls`)
- Compte de service de Headlamp sans aucun droit (le `cluster-admin` par défaut du chart est désactivé)
- Connexion par jeton temporaire : `headlamp-viewer` (lecture seule, sans Secrets) ou `headlamp-admin` (cluster-admin, 1 h) — vérifié avec `kubectl auth can-i`
- À brancher sur OIDC (dex/Keycloak) plus tard
