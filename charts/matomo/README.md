# Matomo

[Matomo](https://matomo.org) web statistics for OpenShift and Kubernetes: the numbers of your websites stay on your own
servers. Runs under OpenShift's default `restricted-v2` policy with no extra permissions: any user ID, no capabilities,
read-only root filesystem.

- **Installs and updates itself.** A Job installs Matomo on an empty database, with the first website, and updates the
  database when the image is newer. The web pods start only when that Job is done.
- **Reports made ahead.** A pod makes the reports every hour, so the pages open fast.
- **Closed by default.** The web installer, configuration and code cannot be reached from outside. The database accepts
  only Matomo's pods.

## Install

```sh
helm install my-stats matomo --repo https://hygorhernane.github.io/ocp-charts --version 0.1.0 \
  --set exposure.host=stats.apps.example.com --set matomo.admin.email=me@example.com \
  --set matomo.firstSite.name="Our site" --set matomo.firstSite.url=https://www.example.com
kubectl get secret my-stats-matomo -o jsonpath='{.data.admin-password}' | base64 -d   # password of the user admin
helm test my-stats
```

The host and the e-mail address are required. Then copy the counting code from **Administration > Websites > Tracking
code** into your site. Use HTTPS. On OpenShift the Route does this. On plain Kubernetes also set
`podSecurityContext.fsGroup=65532` and, for the Ingress, `exposure.ingress.className` and
`exposure.ingress.tlsSecretName`.

## Main options

| Key | Default | Meaning |
|---|---|---|
| `image.tag` | `6.0.1` | Matomo version |
| `size` | `small` | PHP resources and workers: small 10, medium 20, large 40 |
| `ha.enabled`, `autoscaling.enabled` | `false` | More web replicas, fixed or by CPU use |
| `matomo.language`, `timezone`, `currency`, `firstSite.*`, `admin.*` | `en`, `UTC`, `USD` | Used once, on the first install |
| `matomo.config` | `{}` | Settings of `config.ini.php` by section, applied after every install, update or change |
| `matomo.smtp.*` | off | Mail server for reports and passwords |
| `matomo.extraHosts` | `[]` | Other host names Matomo answers to |
| `matomo.trustedProxies` | `[]` | Load balancers in front of the router, so the visitor's address is right |
| `cron.enabled`, `cron.intervalSeconds` | `true`, `3600` | Makes the reports and runs scheduled tasks |
| `database.mode`, `database.type` | `bundled`, `mariadb` | `external` for your own mariadb or mysql |
| `persistence.data.*` | 10Gi, ReadWriteOnce | Configuration and logos; more than one replica needs `ReadWriteMany` |
| `exposure.type` | `auto` | Route on OpenShift, Ingress elsewhere |

All options: `values.yaml`, checked by `values.schema.json`.

**Privacy** (for example GDPR or LGPD): visitors' addresses can be shortened and old data removed in **Administration >
Privacy**. If a load balancer stands in front of the router, set `matomo.trustedProxies`, or every visitor seems to come
from the same address.

## Production

```yaml
size: medium
ha: {enabled: true}
exposure: {host: stats.example.com}
persistence:
  data: {accessMode: ReadWriteMany, storageClass: ocs-storagecluster-cephfs, size: 10Gi}
database:
  mode: external
  external: {host: mariadb.example.com, existingSecret: matomo-db}         # key db-password
matomo:
  admin: {email: me@example.com, existingSecret: matomo-admin}             # key admin-password
```

The included MariaDB is one pod with no backups: fine for tests and small sites, not for production. **Back up both**
the database and the data volume, which holds `config.ini.php` with its secret key.

**Argo CD and other GitOps tools:** set the `existingSecret` options. They only render the chart, so a generated
password would change on every sync.

## Updates

Back up first: Matomo cannot go back to an older version. Then change `image.tag` (or the chart version) and run `helm
upgrade`. If the new version changes the database, the pages and the counting address answer 503 meanwhile: visits of
that moment are not counted. A large database can take long, so pick a quiet time. An image older than the database is
refused.

Matomo's marketplace cannot install plugins, because the code is read-only: build an image `FROM` ours with them.

## Uninstall

`helm uninstall` keeps the data volumes and the Secret with the passwords, so installing again with the same name brings
the site back. To remove everything, delete them too. For the release `my-stats` they are the claims
`my-stats-matomo-data` and `data-my-stats-matomo-db-0`, and the Secret `my-stats-matomo`. Delete the `helm test` pod
first if there is one: it holds the volume. Wait until the old claims are really gone before you install under the same
name again.

## Tested on

OpenShift Local 5.0 with the included MariaDB 11.8, one and two replicas, and with an outside MariaDB; the update from
6.0.0 to 6.0.1 with visits and reports intact (13 seconds); data kept over a reinstall; an older image refused while the
site goes on; 875 visits sent while a web pod was deleted, none lost; mail through a server with sign-in; Matomo's own
system check without warnings. The shared volume was a local folder.

Not tested: CephFS, autoscaling under load, an install or update stopped half way, MySQL, large databases, plain
Kubernetes (only rendered).

## Not in this version

A queue for very busy sites (QueuedTracking with Valkey), the GeoIP database, metrics, backup objects.
