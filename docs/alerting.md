# Notifications d'alertes — Discord

Chaîne : règles Prometheus → **Alertmanager** → webhook → salon Discord.

> **État (2026-11-29) : préparé, pas activé.** Sans le secret, Alertmanager tourne mais
> n'envoie rien ; les alertes restent visibles dans Grafana (panneau « Alertes actives »).

Configuration : `helm-values/alertmanager-discord.yaml`, ajouté automatiquement par
`scripts/install-monitoring.sh` **seulement si** le Secret `monitoring/alertmanager-discord` existe.

## 1. Créer le webhook (une fois, dans Discord)

1. Dans le serveur Discord du groupe, choisir (ou créer) un salon, par ex. `#alertes-cluster`.
2. *Modifier le salon* → *Intégrations* → *Webhooks* → *Nouveau webhook*.
3. Le nommer `Alertmanager KubeQuest`, puis *Copier l'URL du webhook*.

> ⚠️ Cette URL permet à n'importe qui de poster dans le salon : ne jamais la mettre dans
> le dépôt, un ticket ou un message. Si elle fuit : supprimer le webhook dans Discord,
> en créer un autre et refaire l'étape 2.

## 2. La stocker dans le cluster (sur kube-1)

```bash
read -rs -p "URL du webhook Discord : " URL; echo
kubectl -n monitoring create secret generic alertmanager-discord \
  --from-literal=webhook-url="$URL" --dry-run=client -o yaml | kubectl apply -f -
unset URL
```
`read -s` évite que l'URL s'affiche à l'écran et reste dans l'historique du shell.
Alertmanager relit le fichier à chaque envoi : pas besoin de redémarrer après un changement d'URL.

Puis activer la configuration (la première fois seulement) :
```bash
cd ~/kq && ./scripts/install-monitoring.sh     # affiche « Notifications Discord : activees »
```

Pour désactiver : `kubectl -n monitoring delete secret alertmanager-discord`, puis relancer le script.

## 3. Tester

```bash
cd ~/kq && ./scripts/test-alert.sh
```
Un message « 🔥 1 alerte(s) : TestKubeQuest » arrive dans le salon sous ~30 s,
puis « ✅ Résolu » quelques minutes plus tard.

## Ce qui est envoyé

| Envoyé | Exemples |
|---|---|
| Règles du projet | `EfsUsageHigh` (> 16 Go), `EfsUsageCritical` (> 19 Go), `EtcdBackupTooOld` (> 26 h), `EtcdBackupMetricsMissing`, `EfsMetricsMissing` |
| Règles par défaut de kube-prometheus-stack | `KubePodCrashLooping`, `KubeNodeNotReady`, `TargetDown`, `NodeFilesystemSpaceFillingUp`, `KubePersistentVolumeFillingUp`, certificats… |
| **Non envoyé** | `Watchdog` (alerte « je suis vivant », toujours active), `InfoInhibitor`, sévérité `none` |

Regroupement par `alertname` + `namespace`, rappel toutes les 12 h tant que l'alerte dure,
message « Résolu » quand elle s'arrête. Une alerte `critical` masque la `warning` de même nom.

Les règles ont toutes un délai (`for:`) : les quelques minutes de démarrage après l'arrêt
automatique de 21h ne devraient pas produire de notifications.

## Dépannage

```bash
kubectl -n monitoring logs alertmanager-monitoring-kube-prometheus-alertmanager-0 -c alertmanager | grep -i -E 'discord|error'
kubectl -n monitoring get secret alertmanager-discord        # doit exister
```
Interface Alertmanager (alertes en cours, silences) :
`kubectl -n monitoring port-forward svc/monitoring-kube-prometheus-alertmanager 9093`,
puis http://localhost:9093. Pour faire taire une alerte connue pendant une intervention :
*Silences → New silence*.
