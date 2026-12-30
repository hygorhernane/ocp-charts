# LimeSurvey

[LimeSurvey](https://www.limesurvey.org) online surveys for OpenShift and Kubernetes. Runs under OpenShift's default
`restricted-v2` policy with no extra permissions: any user ID, no capabilities, read-only root filesystem.

- **Installs and updates itself.** A Job installs LimeSurvey on an empty database and updates it when the image is
  newer. The web pods start only when that Job is done.
- **Closed by default.** The web installer, configuration, logs and files sent by participants cannot be reached from
  outside, and LimeSurvey answers only to its own host name. The database accepts only LimeSurvey's pods.
- **Your database or the included one.** MariaDB is included; MariaDB, MySQL and PostgreSQL servers of your own work too.
- **Sessions in the database,** so participants and administrators keep working when a pod goes away.

## Install

```sh
helm install my-survey limesurvey --repo https://hygorhernane.github.io/ocp-charts --version 0.1.0 \
  --set exposure.host=survey.apps.example.com --set limesurvey.admin.email=me@example.com
```

Both options are required. The first install takes about 30 seconds plus image download. Then sign in at `/admin`:

```sh
kubectl get secret my-survey-limesurvey -o jsonpath='{.data.admin-password}' | base64 -d   # password of the user admin
helm test my-survey
```

Use HTTPS. On OpenShift the Route does this. On plain Kubernetes also set `podSecurityContext.fsGroup=65532` and, for
the Ingress, `exposure.ingress.className` and `exposure.ingress.tlsSecretName`.

## Main options

| Key | Default | Meaning |
|---|---|---|
| `image.tag` | `7.16.0` | LimeSurvey version |
| `size` | `small` | PHP resources and workers: small 10, medium 20, large 40 |
| `ha.enabled` | `false` | 2 or more web replicas, disruption budget, spread over nodes |
| `autoscaling.enabled` | `false` | Web replicas follow CPU use |
| `limesurvey.admin.*`, `limesurvey.language` | `admin`, `en` | Used once, on the first install |
| `limesurvey.settings` | `{}` | Global settings, applied after every install, update or change |
| `limesurvey.config` | `{}` | Options LimeSurvey reads from `config.php` |
| `limesurvey.smtp.*` | off | Mail server for invitations and reminders |
| `limesurvey.extraHosts` | `[]` | Other host names the site answers to |
| `limesurvey.trustedProxies` | `[]` | Load balancers in front of the router, so the visitor's address is right |
| `database.mode`, `database.type` | `bundled`, `mariadb` | `external` for your own mariadb, mysql or postgresql |
| `persistence.data.*` | 10Gi, ReadWriteOnce | Uploads, themes, plugins, encryption keys; more than one replica needs `ReadWriteMany` |
| `exposure.type` | `auto` | Route on OpenShift, Ingress elsewhere |
| `networkPolicy.enabled` | `true` | Only the web port is open; database only to LimeSurvey |

All options: `values.yaml`, checked by `values.schema.json`.

```yaml
limesurvey:
  settings: {sitename: Our surveys, defaultlang: pt-BR, RPCInterface: json}   # RPCInterface: the remote API
  config: {disablePluginUpload: true}
```

A setting in the list wins over a change made in the web interface at the next `helm upgrade` that changes something.

## Production

```yaml
size: medium
ha: {enabled: true}
exposure: {host: survey.example.com}
persistence:
  data: {accessMode: ReadWriteMany, storageClass: ocs-storagecluster-cephfs, size: 50Gi}
database:
  mode: external
  type: postgresql
  external: {host: postgresql.example.com, existingSecret: limesurvey-db}      # key db-password
limesurvey:
  admin: {email: me@example.com, existingSecret: limesurvey-admin}             # key admin-password
```

The included MariaDB is one pod with no backups: fine for tests and small sites, not for production.

**Back up both** the database and the data volume. The volume holds `config/security.php`: without it, encrypted answers,
participant data and the mail password cannot be read, and the setup Job refuses to start.

**Argo CD and other GitOps tools:** set the `existingSecret` options. They only render the chart, so a generated
password would change on every sync.

## Updates

Back up first: LimeSurvey cannot go back to an older version. Then change `image.tag` (or the chart version) and run
`helm upgrade`. If the new version changes the database, visitors get "This site is being updated" meanwhile, and a
page of answers sent in that moment is lost, so pick a quiet time. Without a database change the pods are replaced one
by one and the site stays open. An image older than the database is refused, and the running pods keep serving.

If a database update stops half way, LimeSurvey cannot continue it. The site stays closed. Restore the backup and start
the update again:

```sh
kubectl logs -l app.kubernetes.io/instance=my-survey,app.kubernetes.io/component=setup   # what went wrong
kubectl delete job -l app.kubernetes.io/instance=my-survey,app.kubernetes.io/component=setup
# restore the database backup, then run the same helm upgrade again
```

## Uninstall

`helm uninstall` keeps the data volumes and the Secret with the passwords, so installing again with the same name
brings the site back. To remove everything, delete them too. For the release `my-survey` they are the claims
`my-survey-limesurvey-data` and `data-my-survey-limesurvey-db-0`, and the Secret `my-survey-limesurvey`. Delete the
`helm test` pod first if there is one: it holds the volume.

## Tested on

OpenShift 5.0 (Kubernetes 1.36): included MariaDB 11.8 with one and two replicas, external PostgreSQL 18 and MySQL 8.4;
updates from 7.10 to 7.15 on all three and from 7.15 to 7.16 on the included one, with answers and files intact (closed
for 10 to 20 seconds on a small site); a
web pod deleted under load with no failed request; autoscaling; an install and a database update stopped half way; data
kept over a reinstall; invitation mail; the new survey editor in Chrome. On plain Kubernetes the chart is only rendered
so far, not installed.

## Not in this version

Metrics, alerts, backup objects, a MariaDB operator, scheduled plugin tasks (`console.php plugin cron`), and sign-in with
LDAP from the values (set it up in LimeSurvey).
