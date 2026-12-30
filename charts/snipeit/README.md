# Snipe-IT

[Snipe-IT](https://snipeitapp.com) for OpenShift and Kubernetes: which equipment, licences and accessories you own, and
who has them. Runs under OpenShift's default `restricted-v2` policy with no extra permissions: any user ID, no
capabilities, read-only root filesystem.

- **Installs and updates itself.** A Job makes the database, the first administrator and the keys, and updates the
  database when the image is newer. The web pods start only when that Job is done.
- **API ready.** Tokens made in the web pages work at once.
- **Alerts included.** A pod runs the scheduled tasks: due returns, audits, warranties, low stock.
- **Closed by default.** The setup pages, settings and private files cannot be reached from outside. The database
  accepts only Snipe-IT's pods.

## Install

```sh
helm install my-assets snipeit --repo https://hygorhernane.github.io/ocp-charts --version 0.1.0 \
  --set exposure.host=assets.apps.example.com --set snipeit.admin.email=me@example.com
kubectl get secret my-assets-snipeit -o jsonpath='{.data.admin-password}' | base64 -d   # password of the user admin
helm test my-assets
```

The host and the e-mail address are required. Use HTTPS. On OpenShift the Route does this. On plain Kubernetes also set
`podSecurityContext.fsGroup=65532` and, for the Ingress, `exposure.ingress.className` and
`exposure.ingress.tlsSecretName`.

## Main options

| Key | Default | Meaning |
|---|---|---|
| `image.tag` | `8.8.7` | Snipe-IT version |
| `size` | `small` | PHP resources and workers: small 10, medium 20, large 40 |
| `ha.enabled`, `autoscaling.enabled` | `false` | More web replicas, fixed or by CPU use |
| `snipeit.siteName`, `language`, `currency`, `admin.*` | `en-US`, `USD`, `admin` | Used once, on the first install |
| `snipeit.existingSecret` | empty | Your own `app-key`; the chart makes one otherwise |
| `snipeit.settings` | `{}` | Settings of the administration pages, applied after every install, update or change |
| `snipeit.smtp.*` | off | Mail server for alerts and receipts |
| `snipeit.trustedProxies` | `[]` | Load balancers in front of the router |
| `cron.enabled` | `true` | Scheduled tasks |
| `database.mode`, `database.type` | `bundled`, `mariadb` | `external` for your own mariadb or mysql |
| `persistence.data.*` | 10Gi, ReadWriteOnce | Pictures, documents, API keys; more than one replica needs `ReadWriteMany` |
| `exposure.type` | `auto` | Route on OpenShift, Ingress elsewhere |

All options: `values.yaml`, checked by `values.schema.json`.

```yaml
snipeit:
  settings: {auto_increment_assets: 1, auto_increment_prefix: PAT-, zerofill_count: 6}
```

The names are the columns of Snipe-IT's `settings` table. A value here wins over a change made in the web pages at the
next `helm upgrade` that changes something. Snipe-IT itself allows 120 API calls a minute for each user.

## Production

```yaml
size: medium
ha: {enabled: true}
exposure: {host: assets.example.com}
persistence:
  data: {accessMode: ReadWriteMany, storageClass: ocs-storagecluster-cephfs, size: 20Gi}
database:
  mode: external
  external: {host: mariadb.example.com, existingSecret: snipeit-db}        # key db-password
snipeit:
  existingSecret: snipeit-key                                              # key app-key
  admin: {email: me@example.com, existingSecret: snipeit-admin}            # key admin-password
```

The included MariaDB is one pod with no backups: fine for tests and small sites, not for production.

**Back up three things:** the database, the data volume, and the `app-key`. Without that key, encrypted fields and the
stored mail and LDAP passwords cannot be read. Snipe-IT's own backup task does not run in this chart: it needs a shell
and database tools, which the image leaves out.

**Argo CD and other GitOps tools:** set the `existingSecret` options. They only render the chart, so a generated
password would change on every sync.

## Updates

Back up first: Snipe-IT cannot go back to an older version. Then change `image.tag` (or the chart version) and run `helm
upgrade`. If the new version changes the database, visitors see "This site is being updated" meanwhile; otherwise the
pods are replaced one by one and the site stays open. An image older than the database is refused.

## Uninstall

`helm uninstall` keeps the data volumes and the Secret with the passwords, so installing again with the same name brings
the site back. To remove everything, delete them too. For the release `my-assets` they are the claims
`my-assets-snipeit-data` and `data-my-assets-snipeit-db-0`, and the Secret `my-assets-snipeit`. Delete the `helm test`
pod first if there is one: it holds the volume. Wait until the old claims are really gone before you install under the
same name again.

## Tested on

OpenShift Local 5.0 with the included MariaDB 11.8, one and two replicas, and with an outside MariaDB; the update from
8.8.6 to 8.8.7 with five database changes, everything intact (19 seconds); data kept over a reinstall; an older image
refused while the site goes on; assets with pictures handed out to people, over the API and in the pages; a web pod
deleted under load with no failed request; mail through a server with sign-in. The shared volume was a local folder.

Not tested: CephFS, autoscaling under load, an install or update stopped half way, MySQL, LDAP, plain Kubernetes (only
rendered).

## Not in this version

A cache service, metrics, backup objects, sign-in with LDAP or SAML from the values (set them up in Snipe-IT).
