# GLPI

[GLPI](https://glpi-project.org) service desk and IT inventory for OpenShift and Kubernetes. Runs under OpenShift's
default `restricted-v2` policy with no extra permissions: any user ID, no capabilities, read-only root filesystem.

- **Installs and upgrades itself.** A Job installs GLPI on an empty database and upgrades it when the image is newer.
  Visitors see "GLPI is being updated" meanwhile. The web pods start only when that Job is done.
- **Closed by default.** GLPI's web installer is blocked, and its extra default accounts (`tech`, `normal`,
  `post-only`) are disabled with random passwords. Database and Valkey accept only GLPI's pods.
- **Complete or connected.** MariaDB and Valkey are included, or use your own MariaDB or MySQL and Redis.
- **Scheduled tasks in their own pod**, so mail and inventory work do not slow the site down.

## Install

```sh
helm install my-glpi glpi --repo https://hygorhernane.github.io/ocp-charts --version 0.1.0 \
  --set exposure.host=glpi.apps.example.com
```

`exposure.host` is required: GLPI must know its public address. The first install takes about 1 minute. Then:

```sh
kubectl get secret my-glpi -o jsonpath='{.data.admin-password}' | base64 -d   # password of the user glpi
helm test my-glpi
```

Use HTTPS: GLPI's session cookies need it. On OpenShift the Route does this. On plain Kubernetes also set
`podSecurityContext.fsGroup=65532` and, for the Ingress, `exposure.ingress.className` and
`exposure.ingress.tlsSecretName`.

## Main options

| Key | Default | Meaning |
|---|---|---|
| `image.tag` | `12.0.3` | GLPI version |
| `size` | `small` | PHP resources and workers: small 10, medium 20, large 40 |
| `ha.enabled` | `false` | 2 or more web replicas, disruption budget, spread over nodes |
| `autoscaling.enabled` | `false` | Web replicas follow CPU use |
| `glpi.language`, `glpi.admin.*` | `en_GB`, `glpi` | Used once, on the first install |
| `glpi.timezone` | `UTC` | Time zone of PHP and the database sessions |
| `glpi.settings` | `{}` | Any GLPI setting: `name: value`, or `context/name: value` |
| `glpi.smtp.*` | off | Mail notifications |
| `glpi.marketplace` | `true` | Plugin shop in the web interface |
| `plugins.*` | none | Plugins the chart installs; see below |
| `database.mode` | `bundled` | `external` for your own server (`database.type`: mariadb, mysql) |
| `cache.mode` | `bundled` | Sessions and cache in Valkey; `external` or `none` |
| `persistence.data.*` | 10Gi, ReadWriteOnce | Documents, plugins, encryption key; more than one replica needs `ReadWriteMany` |
| `exposure.type` | `auto` | Route on OpenShift, Ingress elsewhere |
| `networkPolicy.enabled` | `true` | Only the web port is open; database and cache only to GLPI |

All options: `values.yaml`, checked by `values.schema.json`.

To let inventory agents report without a sign-in:

```yaml
glpi:
  settings: {inventory/enabled_inventory: 1, inventory/auth_required: none}
```

## Production

```yaml
size: medium
ha: {enabled: true}
exposure: {host: glpi.example.com}
persistence:
  data: {accessMode: ReadWriteMany, storageClass: ocs-storagecluster-cephfs, size: 50Gi}
database:
  mode: external
  external: {host: mariadb.example.com, existingSecret: glpi-db}      # key db-password
glpi:
  admin: {existingSecret: glpi-admin}                                  # key admin-password
```

The included MariaDB is one pod with no backups: fine for tests and small sites, not for production.

An external server needs its time zone tables loaded, and `GRANT SELECT ON mysql.time_zone_name` for GLPI's user.
Without them set `database.timezones=false`.

**Back up both** the database and the data volume. The volume holds `config/glpicrypt.key`: without it, passwords
stored in GLPI (mail, LDAP) cannot be read, and the setup Job refuses to start.

**Argo CD and other GitOps tools:** set the `existingSecret` options. They only render the chart, so a generated
password would change on every sync.

## Plugins

- **Production:** build them into your own image and name them in the list.

  ```dockerfile
  FROM quay.io/hygorhernane/glpi-fpm:12.0.3
  COPY --chown=0:0 --chmod=g=u plugins/ /var/www/html/plugins/
  ```
  ```yaml
  image: {registry: registry.example.com, repository: glpi, tag: 12.0.3-1}   # start the tag with GLPI's version
  plugins: {mode: image, list: [{name: fields}]}
  ```
- **Labs:** `plugins.mode: startup` downloads them to the data volume, checked by SHA-256.

  ```yaml
  plugins:
    mode: startup
    list:
      - name: fields
        url: https://github.com/pluginsGLPI/fields/releases/download/1.25.2/glpi-fields-1.25.2.tar.bz2
        sha256: 0dd23f3090f02c1bbc031894818e77172c86ca777264be385caf433c9288951d
  ```

A wrong address or checksum stops the setup Job and leaves the site as it is. A plugin removed from the list stays
installed: remove it in GLPI. If an administrator suspended the plugins in GLPI, the chart does not touch them.

## Upgrades

Back up first: GLPI cannot go back to an older version. Then change `image.tag` (or the chart version) and run
`helm upgrade`. An image older than the database is refused, and the running pods keep serving.

**A new major version (11 to 12) and plugins:** list versions that fit the new GLPI in the same `helm upgrade`. The
chart updates and starts those. Active plugins that are not in the list are switched off, because one that does not
fit could break the site: update them in GLPI and switch them on again. With an empty list, all plugins stay
suspended until you resume them in GLPI.

If the database upgrade or a plugin fails, the site stays closed and the Job's log says why:
`kubectl logs -l app.kubernetes.io/component=setup -c setup`. Fix the values and run `helm upgrade` again.

## Uninstall

`helm uninstall` keeps the data volumes and the Secret with the passwords, so installing again with the same name
brings the site back. To remove everything, delete them too. For the release `my-glpi` they are the claims
`my-glpi-data` and `data-my-glpi-db-0`, and the Secret `my-glpi`.

## Tested on

OpenShift 5.0 (Kubernetes 1.36): small install with and without Valkey; two replicas with an upgrade from 11.0 to 12.0;
external MariaDB and Valkey; plugins downloaded and in the image, upgraded together with GLPI; an install stopped
half way; data kept over a reinstall; mail; inventory agent. The upgrade from 11 to 12 closed an almost empty site
for about 25 seconds, and about 75 seconds with a large plugin; big databases take longer. On plain Kubernetes the
chart is only rendered so far, not installed.

## Not in this version

Metrics, alerts, backup objects, a MariaDB operator, and sign-in with OpenID Connect or LDAP from the values (set
those up in GLPI).
