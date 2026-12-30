# Drupal

[Drupal](https://www.drupal.org) websites for OpenShift and Kubernetes. Runs under OpenShift's default `restricted-v2`
policy with no extra permissions: any user ID, no capabilities, read-only root filesystem.

- **Installs and updates itself.** A Job installs Drupal on an empty database and runs its database updates when the
  image is newer. The web pods start only when that Job is done.
- **In your language.** With `drupal.language` the Job also downloads the translated texts.
- **Closed by default.** The installer, `update.php`, settings and code cannot be reached from outside, and Drupal
  answers only to its own host names. The database accepts only Drupal's pods.
- **Your database or the included one.** PostgreSQL is included; your own PostgreSQL, MariaDB or MySQL works too.

## Install

```sh
helm install my-site drupal --repo https://hygorhernane.github.io/ocp-charts --version 0.1.0 \
  --set exposure.host=www.example.com --set drupal.admin.email=me@example.com \
  --set drupal.siteName="Our city" --set drupal.language=pt-br
kubectl get secret my-site-drupal -o jsonpath='{.data.admin-password}' | base64 -d   # password of the user admin
helm test my-site
```

The host and the e-mail address are required. Sign in at `/user/login`. A language other than `en` needs access to
`localize.drupal.org` during the install, which then takes longer.

Use HTTPS. On OpenShift the Route does this. On plain Kubernetes also set `podSecurityContext.fsGroup=65532` and, for
the Ingress, `exposure.ingress.className` and `exposure.ingress.tlsSecretName`.

## Main options

| Key | Default | Meaning |
|---|---|---|
| `image.tag` | `11.5.1` | Drupal version; for own modules build an image `FROM` ours |
| `size` | `small` | PHP resources and workers: small 10, medium 20, large 40 |
| `ha.enabled`, `autoscaling.enabled` | `false` | More web replicas, fixed or by CPU use |
| `drupal.siteName`, `language`, `admin.*` | `Drupal`, `en`, `admin` | Used once, on the first install |
| `drupal.recipe`, `drupal.extraRecipes` | Standard, with pages and articles | What a new site starts with |
| `drupal.theme` | `olivero` | Look of the public pages |
| `drupal.config` | `{}` | Drupal configuration, applied after every install, update or change |
| `drupal.extraSettings` | empty | Lines for `settings.php` |
| `drupal.smtp.*` | off | Mail server |
| `drupal.extraHosts`, `drupal.trustedProxies` | `[]` | Other host names; load balancers in front of the router |
| `database.mode`, `database.type` | `bundled`, `postgresql` | `external` for your own postgresql, mariadb or mysql |
| `persistence.data.*` | 10Gi, ReadWriteOnce | Files; more than one replica needs `ReadWriteMany` |
| `exposure.type` | `auto` | Route on OpenShift, Ingress elsewhere |

All options: `values.yaml`, checked by `values.schema.json`.

A new site opens with the sign-in page, because it has no front page yet. Write one, then choose it, in the pages or
here:

```yaml
drupal:
  config:
    system.site: {name: Our city, slogan: Services for everyone, page: {front: /node/1}}
    system.date: {timezone: {default: America/Sao_Paulo}}
```

A value in this list wins over a change made in the web pages at the next `helm upgrade` that changes something.

## Production

```yaml
size: medium
ha: {enabled: true}
exposure: {host: www.example.com}
persistence:
  data: {accessMode: ReadWriteMany, storageClass: ocs-storagecluster-cephfs, size: 50Gi}
database:
  mode: external
  external: {host: postgresql.example.com, existingSecret: drupal-db}      # key db-password
drupal:
  admin: {email: me@example.com, existingSecret: drupal-admin}             # key admin-password
```

The included PostgreSQL is one pod with no backups: fine for tests and small sites, not for production. **Back up both**
the database and the data volume, which also holds the site's hash salt.

**Argo CD and other GitOps tools:** set the `existingSecret` options. They only render the chart, so a generated
password would change on every sync.

## Updates

Back up first: Drupal cannot go back to an older version. Then change `image.tag` (or the chart version) and run `helm
upgrade`. If the new version changes the database, visitors see "This site is being updated" meanwhile; otherwise the
pods are replaced one by one and the site stays open. An image older than the database is refused.

## Uninstall

`helm uninstall` keeps the data volumes and the Secret with the passwords, so installing again with the same name brings
the site back. To remove everything, delete them too. For the release `my-site` they are the claims
`my-site-drupal-data` and `data-my-site-drupal-db-0`, and the Secret `my-site-drupal`. Delete the `helm test` pod first
if there is one: it holds the volume. Wait until the old claims are really gone before you install under the same name
again.

## Tested on

OpenShift Local 5.0 with the included PostgreSQL 18, one and two replicas, and with an outside MariaDB; the update from
11.4 to 11.5 with pages and files intact; data kept over a reinstall; an older image refused while the site goes on; a
Portuguese site with 10,232 translated texts; pages with pictures; switching a module on; a web pod deleted under load
with no failed request; mail through a server with sign-in. The shared volume was a local folder.

Not tested: CephFS, autoscaling under load, an install or update stopped half way, MySQL, plain Kubernetes (only
rendered).

## Not in this version

A cache service (Valkey), search with Solr, metrics, backup objects, sign-in with OIDC or LDAP from the values.
