# WordPress

[WordPress](https://wordpress.org), for sites and blogs, with nginx and MariaDB, for OpenShift and Kubernetes. Runs under
OpenShift's default `restricted-v2` policy with no extra permissions: any user ID, no capabilities, read-only root filesystem.

- **Closed doors.** The old remote interface, making an account, comments and the list of authors are off, and nobody can
  install plugins or change code on the web. You open what you need. Generated passwords; many wrong ones in a row are slowed
  down.
- **Code apart from content.** WordPress's own files are read-only and come from the image. Files that visitors upload are
  never run as programs.
- **Ready without the installer page.** A job installs the site, brings the database up to date and applies your values. Until
  it is done, no visitor reaches the new version.
- **Plugins and themes from the values,** so every environment has the same ones.
- **Background tasks in a pod of their own:** planned posts appear on time, also without visitors.
- **Grows with you.** From one pod with its own MariaDB to several pods, or a number that follows the load, with a database
  outside.
- **Optional:** e-mail, metrics, alerts, a Grafana dashboard, and a demo.

## Install

```sh
helm install site wordpress --repo https://hygorhernane.github.io/ocp-charts --version 0.1.0 \
  --set exposure.host=www.apps.example.com \
  --set wordpress.admin.email=you@example.com
helm test site      # checks the page, the closed doors, the sign-in and the background tasks
```

For a first look add `--set demo.enabled=true`: a small coffee shop with pages, posts and pictures.
On plain Kubernetes also set `podSecurityContext.fsGroup=65532`.

```sh
kubectl get secret site-wordpress -o jsonpath='{.data.admin-password}' | base64 -d      # user: siteadmin, at /wp-admin/
```

The password in the Secret is that of the first install. Change it later in WordPress, not here.

## Main options

| Key | Default | Meaning |
|---|---|---|
| `exposure.host` | required | Public name of the site |
| `wordpress.admin.*` | `siteadmin` | Name, mail address (required) and, if you like, a Secret with the password |
| `wordpress.title`, `language`, `timezone` | My site, `en_US`, `UTC` | Used at the first install only |
| `wordpress.plugins`, `wordpress.themes` | `[]` | Names from wordpress.org, `name@version`, or `https` addresses of `.zip` files |
| `wordpress.options` | `{}` | Any WordPress setting by its name |
| `wordpress.fileMods`, `xmlrpc`, `comments`, `registration`, `userListing` | `false` | The closed doors |
| `wordpress.smtp.*` | off | E-mail |
| `ha.enabled`, `autoscaling.enabled` | `false` | Several web pods; both need a ReadWriteMany volume |
| `database.mode` | `bundled` | MariaDB in the chart, or your own MariaDB or MySQL |
| `size` | `small` | Resources and number of PHP workers: `small`, `medium`, `large` |
| `monitoring.*` | off | Metrics, alerts, dashboard |

All options: `values.yaml`, checked by `values.schema.json`.

## Production

```yaml
size: medium
ha: {enabled: true}
exposure: {host: www.example.com}
persistence: {data: {accessMode: ReadWriteMany, storageClass: shared-files, size: 50Gi}}
wordpress:
  title: Example & Sons
  timezone: Europe/Lisbon
  admin: {email: web@example.com, existingSecret: site-admin}                                  # key admin-password
  plugins: [wordpress-seo@24.1, contact-form-7]
  smtp: {enabled: true, host: smtp.example.com, username: site, existingSecret: site-smtp}     # key smtp-password
database:
  mode: external
  external: {host: mariadb.example.com, tls: true, existingSecret: site-db}                    # key db-password
trustedCA: {existingConfigMap: company-ca}
monitoring:
  exporter: {enabled: true}
  serviceMonitor: {enabled: true}
  rules: {enabled: true}
```

- **Fix the plugin versions** (`name@version`) when you want to decide yourself when they change. Without a version, a plugin
  is brought up to date when the lists or the chart's version change, not by itself. Security fixes of plugins need such an
  update too: most break-ins at WordPress sites come through old plugins.
- **`database.external.tls`** encrypts the connection and checks the server's certificate and name. With an authority of your
  own, also set `trustedCA.existingConfigMap`.
- **Behind another proxy or a content network,** set `wordpress.trustedProxies`. Otherwise the slowing down of wrong
  passwords counts all visitors as one.
- **Without internet access:** plugins, themes and languages are downloaded from wordpress.org. Give `https` addresses of
  your own server instead.
- **Backup:** the volume, the database and the Secret, taken together. The volume also holds WordPress's own keys.
- **Argo CD and other GitOps tools:** set `wordpress.admin.existingSecret` and an outside database. They only render the chart,
  so generated values would change on every sync.

## Updates and uninstall

`helm upgrade` to a newer chart. The job brings the database up to date, then the pods are replaced one by one. Make a backup
first: an older WordPress may not work with a newer database. With a volume that only one node can use, all pods stay on that
node. `helm uninstall` keeps the volumes and the Secret.

## Tested on

- OpenShift 5.0 (one node), 2026-12-29: the demo and the production form (two pods on a shared volume, MariaDB outside that takes
  encrypted connections only, plugins, e-mail). Each time: the page answers, the closed doors are closed, wrong passwords and
  a fast series of them refused, the administrator signs in, background tasks on time.
- PHP programs put among the pictures are not run and not shown. A database whose certificate comes from an unknown authority
  is refused. The bundled database cannot be reached from another project.
- An update of both pods while visitors read: 796 pages, none refused.
- Both ways for nginx to get the files (`codeVolume.type`), and the numbers for Prometheus at their addresses.
- Not tested: plain Kubernetes, the alerts in a running Prometheus, MySQL, more than one node.

## Not in this version

Networks of several sites (multisite), a cache for objects (Valkey), pictures in an S3 bucket (a plugin can do it),
company sign-in (a plugin too), backups made by the chart.
