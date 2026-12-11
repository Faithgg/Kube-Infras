# Provisionnement Ansible — KubeQuest groupe 47

Un seul playbook construit le cluster **complet**, de 3 instances vierges à une plateforme
prête (HTTPS, stockage EFS, observabilité, dashboard, sauvegardes) :

```bash
cd ~/kq/ansible
ansible-playbook site.yml
```

Ansible tourne **sur kube-1** et joint les 3 nœuds en SSH par leurs IP privées
(stables, contrairement aux IP publiques des workers). Aucune collection externe :
seulement `ansible-core`, `kubectl` et `helm` (installé par le playbook).

## Ce que fait `site.yml`

| Étape | Rôle | Hôtes | Contenu |
|---|---|---|---|
| 1 | `common` | 3 nœuds | EFS monté, swap coupé, modules noyau + sysctl, containerd (cgroup systemd), kubelet/kubeadm/kubectl `v1.37` |
| 2 | `control_plane` | kube-1 | `kubeadm init` (IP publique dans le certificat de l'API), kubeconfig, Calico `v3.33.0` |
| 3 | `worker` | kube-2, kube-3 | `kubeadm join` + label `worker` |
| 4 | — | kube-1 | attend les 3 nœuds `Ready` |
| 5 | `platform` | kube-1 | local-path sur EFS (StorageClass par défaut), metrics-server, Traefik (hostPort 80/443), cert-manager + ClusterIssuers Let's Encrypt, kube-prometheus-stack + Loki + Alloy + tableau de bord, Headlamp, Argo CD + application racine `gitops/root.yaml` ; puis vérifie que tout est `Available` et que Grafana/Headlamp/Argo CD répondent en HTTPS |
| 6 | `etcd_backup` | kube-1 | etcdctl/etcdutl à la version d'etcd, script + timer systemd 20h30, première sauvegarde |

Versions figées : `group_vars/all.yml` (Kubernetes, Calico) et
`roles/platform/defaults/main.yml` (Helm, local-path, charts). Valeurs des charts :
`../helm-values/`, manifests : `../k8s/`.

## Exécutions partielles (tags)

```bash
ansible-playbook site.yml --tags cluster        # seulement Kubernetes
ansible-playbook site.yml --tags platform       # seulement les composants
ansible-playbook site.yml --tags monitoring     # un composant : storage, metrics-server, traefik,
                                                # cert-manager, monitoring, headlamp, argocd, etcd-backup
```

## Idempotence

Relancer le playbook ne change rien si la configuration n'a pas bougé (`changed=0`) :

- étapes système : modules Ansible déclaratifs, `creates:` sur `kubeadm init/join` ;
- releases Helm : une empreinte (chart + version + contenu des fichiers de valeurs) est
  enregistrée comme *description* de la release. `helm upgrade` n'est relancé que si
  l'empreinte change, donc modifier un fichier de `helm-values/` suffit à le redéployer ;
- secrets générés (mot de passe Grafana) : créés une seule fois, jamais dans le dépôt.

## Reconstruire un cluster neuf (démo de soutenance)

```bash
# 0. Snapshot EBS des 3 instances avant (console EC2), par sécurité
ansible-playbook reset.yml -e confirm=yes   # kubeadm reset sur les 3 nœuds
ansible-playbook site.yml                   # ~6 min : cluster + plateforme
```

Rejoué le 2026-11-30 : `reset.yml` 17 s, `site.yml` 5 min 32 s (`failed=0`), puis
`changed=0` au passage suivant. Après une reconstruction, le mot de passe Grafana et les
tokens Headlamp sont nouveaux.

Pendant la démo, lancer en arrière-plan pour qu'une coupure de la session SSM ne tue pas
le playbook :

```bash
setsid nohup ansible-playbook site.yml > /tmp/site.log 2>&1 < /dev/null &
tail -f /tmp/site.log
```

> Les données sur EFS (`/mnt/efs/k8s`, sauvegardes etcd) ne sont pas effacées par `reset.yml`.
> Les anciens dossiers de volumes restent donc sur EFS : à nettoyer à la main si besoin
> (`sudo du -sh /mnt/efs/k8s/*`), en surveillant la limite de 20 Go.

## Premier lancement (une seule fois par groupe)

Tout passe par `~/kq/kubequest.sh install` (à la racine du dépôt) :

1. il installe ansible-core sur kube-1, crée la clé SSH et la dépose sur EFS avec
   `authorize-key.sh` (ce que faisait `bootstrap-control.sh`) ;
2. il vérifie avec `ansible all -m ping` que les 3 nœuds sont joignables. Sinon, il affiche
   la seule commande manuelle, à lancer **une fois** sur chaque worker via Session Manager :
   `sudo bash /mnt/efs/authorize-key.sh` (il n'y a pas encore d'accès SSH à ce moment-là) ;
3. il lance `site.yml`, puis affiche l'état du cluster et les accès.
