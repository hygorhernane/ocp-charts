# Moodle

[Moodle](https://moodle.org) LMS for OpenShift and Kubernetes. Runs under OpenShift's default `restricted-v2` policy
with no extra permissions: any user ID, no capabilities, read-only root filesystem.

- **Installs and upgrades itself.** A Job installs Moodle on an empty database and upgrades it when the image is
  newer, with maintenance mode on during the upgrade. The web pods start only when that Job is done.
- **One chart for Moodle 5.3 and 4.5 LTS.** Set `image.tag`.
- **Complete or connected.** PostgreSQL and Valkey are included, or use your own PostgreSQL, MariaDB or MySQL and Redis.
- **Scheduled tasks in their own pod**, so heavy tasks do not slow the site down.

## Install

```sh
helm install my-moodle moodle --repo https://hygorhernane.github.io/ocp-charts --version 0.1.0 \
  --set exposure.host=moodle.apps.example.com
```

`exposure.host` is required: Moodle must know its public address. The first install takes about 3 minutes. Then:

```sh
kubectl get secret my-moodle -o jsonpath='{.data.admin-password}' | base64 -d   # password of the user admin
helm test my-moodle
```

On plain Kubernetes also set `podSecurityContext.fsGroup=65532` and, for the Ingress, `exposure.ingress.className`.

## Main options

| Key | Default | Meaning |
|---|---|---|
| `image.tag` | `5.3.2` | Moodle version; `4.5.17` for the LTS |
| `size` | `small` | PHP resources and workers: small 10, medium 20, large 40 |
| `ha.enabled` | `false` | 2 or more web replicas, disruption budget, spread over nodes |
| `autoscaling.enabled` | `false` | Web replicas follow CPU use |
| `moodle.site.*` | | Name, language and admin user, used once on the first install |
| `moodle.settings` | `{}` | Any Moodle setting: `name: value`, or `plugin/name: value` |
| `moodle.languages` | `[]` | Language packs, for example `[pt_br, nl]` |
| `moodle.smtp.*` | off | Outgoing mail |
| `plugins.*` | none | Plugins with a checksum; see below |
| `database.mode` | `bundled` | `external` for your own server (`database.type`: postgresql, mariadb, mysql) |
| `cache.mode` | `bundled` | Sessions in Valkey; `external` or `none` |
| `persistence.data.*` | 10Gi, ReadWriteOnce | Uploaded files; more than one replica needs `ReadWriteMany` |
| `exposure.type` | `auto` | Route on OpenShift, Ingress elsewhere |
| `networkPolicy.enabled` | `true` | Only the web port is open; database and cache only to Moodle |

All options: `values.yaml`, checked by `values.schema.json`.

## Production

```yaml
size: medium
ha: {enabled: true}
exposure: {host: learning.example.com}
persistence:
  data: {accessMode: ReadWriteMany, storageClass: ocs-storagecluster-cephfs, size: 200Gi}
database:
  mode: external
  external: {host: postgres.example.com, existingSecret: moodle-db}      # key db-password
moodle:
  site: {admin: {existingSecret: moodle-admin}}                          # key admin-password
```

The included PostgreSQL is one pod with no backups: fine for tests and small sites, not for production.

**Argo CD and other GitOps tools:** set the `existingSecret` options. They only render the chart, so a generated
password would change on every sync.

## Plugins

Each plugin has a component name, an https address and a SHA-256. Get an entry with:

```sh
podman run --rm --entrypoint moodle-plugins quay.io/hygorhernane/moodle-fpm:5.3.2 lookup block_xp --moodle 5.3
```

- **Production:** build them into your own image and set `image.*` to it (see the image's README).
- **Labs:** `plugins.mode: startup` downloads them each time a pod starts. Pods start more slowly and need internet access.

## Upgrades

Back up the database and the data volume first: Moodle cannot go back to an older version. Then change `image.tag`
(or the chart version) and run `helm upgrade`. Visitors see Moodle's maintenance page during the database upgrade
(about 1 minute from 4.5 to 5.3 on an empty site; large sites take longer).

If the upgrade fails, the site stays in maintenance mode and the Job's log says why:
`kubectl logs -l app.kubernetes.io/component=setup -c setup`. An image older than the database is refused, and the
running pods keep serving.

## Uninstall

`helm uninstall` keeps the data volumes and the Secret with the passwords, so installing again with the same name
brings the site back. To remove everything, delete them too: the claims `<name>-data` and `data-<name>-db-0`, and
the Secret `<name>`.

## Tested on

OpenShift 5.0 (Kubernetes 1.36): small install, two replicas with an upgrade from 4.5 to 5.3, and external MariaDB and
Valkey with a start-up plugin. On plain Kubernetes the chart is only rendered so far, not installed.

## Not in this version

Metrics, alerts, backup objects, the PostgreSQL operator, and Moodle's own cache in Valkey (only sessions use it).
