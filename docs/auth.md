# Authentification : Keycloak + dex

```
navigateur / kubectl
        │  OIDC
        ▼
  dex  (https://dex.51-24-207-119.sslip.io)          ← Argo CD, Grafana, Headlamp, kubectl
        │  connecteur OIDC "keycloak"
        ▼
  Keycloak  (https://keycloak.51-24-207-119.sslip.io, royaume kubequest)
        │
        ▼
  PostgreSQL 17 (keycloak-db, données sur EFS) ── pg_dump chaque soir → /mnt/efs/backups/keycloak
```

## Ce qui est déployé (namespace `auth`)

| Élément | Où | Rôle |
|---|---|---|
| Keycloak 26.8.2 | `k8s/keycloak/keycloak.yaml` (Argo CD `keycloak`) | comptes, groupes, page de connexion |
| Royaume `kubequest` | `k8s/keycloak/realm-kubequest.json` | groupes `kubequest-admins` / `kubequest-viewers`, client `dex`, comptes `kq-admin` et `kq-viewer` |
| PostgreSQL 17 | `k8s/keycloak/postgres.yaml` | base de Keycloak, volume 2 Gi sur EFS |
| Sauvegarde | `k8s/keycloak/keycloak-db-backup.yaml` | 20h05 (Paris), 7 fichiers gardés, dossier fixe qui survit à un reset |
| dex 2.46.0 | chart `dexidp/dex` 0.26.0 + `helm-values/dex.yaml` (Argo CD `dex`) | OIDC du cluster ; clients `argocd`, `grafana`, `headlamp`, `kubernetes` |

Secrets (jamais dans Git, générés une seule fois par Ansible, `--tags auth`) :
`keycloak-db`, `keycloak-admin`, `keycloak-realm` (secret du client dex + mots de passe des
comptes), `dex-secrets` (même secret client côté dex + secrets des clients Argo CD, Grafana, Headlamp).

Le royaume est importé **au premier démarrage seulement** (`--import-realm`, stratégie
IGNORE_EXISTING) : les changements faits ensuite dans la console sont conservés.

## Accès

```bash
~/kq/kubequest.sh access     # URLs, compte admin de la console, mots de passe kq-admin / kq-viewer
```

Console d'administration : https://keycloak.51-24-207-119.sslip.io/admin (compte `admin`, royaume master).

## Vérifié le 2026-12-11

| Vérification | Résultat |
|---|---|
| Applications Argo CD `keycloak` et `dex` | Synced / Healthy |
| `/.well-known/openid-configuration` de Keycloak et de dex | 200, certificats Let's Encrypt valides |
| `dex/auth/keycloak?client_id=argocd…` | 302 vers la page de connexion Keycloak (client `dex`) |
| Sauvegarde manuelle (`create job --from=cronjob/keycloak-db-backup`) | `keycloak-…dump` 252 Ko, relu par `pg_restore -l` |
| `ansible-playbook site.yml --tags auth` relancé | `failed=0` (idempotent) |
| Mémoire | Keycloak 539 Mi, PostgreSQL 59 Mi, dex 19 Mi |

## Restaurer la base Keycloak (procédure non encore testée)

```bash
kubectl -n auth scale deploy keycloak --replicas=0     # Argo CD le remettra à 1 (selfHeal) : faire vite
sudo cat /mnt/efs/backups/keycloak/keycloak-AAAAMMJJ-HHMMSS.dump \
  | kubectl -n auth exec -i keycloak-db-0 -- pg_restore --clean --if-exists -U keycloak -d keycloak
kubectl -n auth rollout restart deploy keycloak
```

## Pièges rencontrés

- **Keycloak sur le cluster MySQL InnoDB : impossible.** Les migrations historiques créent des
  tables sans clé primaire puis écrivent dedans (`UPDATE CLIENT …` du changeset 1.2.0) ;
  la Group Replication refuse (`ERROR 3098 … does not comply with the requirements by an
  external plugin`). Ajouter des clés primaires invisibles (GIPK) casserait les `ADD PRIMARY KEY`
  suivants. D'où un PostgreSQL dédié.
- **dex : `runAsNonRoot` refusé.** L'image déclare son utilisateur par un nom (`dex`) ;
  Kubernetes ne peut pas vérifier qu'il n'est pas root → `runAsUser: 1001` explicite.
- dex plante tant que Keycloak n'est pas prêt (`failed to get provider: 503`) : normal au
  premier démarrage, il repart seul.

## Reste à faire

Brancher Argo CD, Grafana, Headlamp et l'API Kubernetes (`kubectl` via kubelogin) sur dex,
avec les droits par groupe (`kubequest-admins` → admin, `kubequest-viewers` → lecture seule).
