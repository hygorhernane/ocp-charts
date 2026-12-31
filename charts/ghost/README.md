# Ghost

[Ghost](https://ghost.org), a site for articles, newsletters and members, for OpenShift and Kubernetes. Runs under OpenShift's
default `restricted-v2` policy with no extra permissions: any user ID, no capabilities, read-only root filesystem, no shell in
the image.

- **No open first page.** A new Ghost belongs to whoever opens it first. Here a job makes the owner before the site is open,
  and that way in stays closed afterwards.
- **Your readers stay yours.** Ghost normally loads scripts from a public network and pictures from ghost.org, which then see
  every visitor. Here they come from your own site. The search for updates and other calls home are off.
- **An encrypted, checked connection** to the database, also to the one that the chart brings along.
- **Backups** of texts, members, settings and pictures in one step, by a schedule, with a copy in a bucket. A second job
  brings them back, also into a new installation.
- **Optional:** e-mail, codes for new browsers, members, administration from your own network only, numbers for Prometheus,
  alerts, a Grafana dashboard, and a demo with example posts.

## Install

```sh
helm install blog ghost --repo https://hygorhernane.github.io/ocp-charts --version 0.1.0 \
  --set exposure.host=blog.example.com \
  --set ghost.admin.email=you@example.com
helm test blog      # checks the page, the closed doors and where the scripts come from
```

The first start takes two to eight minutes, because the database makes about 120 tables: the slower the disk, the longer. With
Helm's `--wait` also give `--timeout 15m`. For a first look add `--set demo.enabled=true`: five example posts. On plain
Kubernetes also set `podSecurityContext.fsGroup=65532`.

```sh
kubectl get secret blog-ghost-admin -o jsonpath='{.data.admin-password}' | base64 -d      # sign in at /ghost
```

The password in the Secret is that of the first install. Change it later in Ghost, not here.

## Main options

| Key | Default | Meaning |
|---|---|---|
| `exposure.host` | required | Public name |
| `ghost.admin.email` | required | The owner's address, to sign in with |
| `ghost.title`, `description`, `language`, `timezone` | | At the first installation; later in Ghost's Settings |
| `ghost.registration` | `none` | Who may become a member: `none`, `invite` or `all`. At the first installation |
| `ghost.smtp.*` | off | Mail server: invitations, new passwords, codes, sign-in links for members |
| `ghost.deviceVerification` | `auto` | A code by e-mail for a new browser of an author; `auto`: when `smtp` is on |
| `ghost.adminNetworks` | `[]` | Only these addresses reach `/ghost` |
| `ghost.config` | `{}` | Any other setting of Ghost |
| `database.mode` | `bundled` | MySQL 8.4 in one pod, or `external`. MariaDB does not work with Ghost |
| `backup.*` | off | Schedule, how many to keep |
| `objectStorage.*` | off | A copy of every backup in a bucket (S3) |
| `trustedCA.existingConfigMap` | | Certificate authorities of your own |
| `monitoring.*` | off | Numbers, alerts, a Grafana dashboard |

All options: `values.yaml`, checked by `values.schema.json`.

## Production

```yaml
size: medium
exposure: {host: www.example.com}
ghost:
  title: Example
  admin: {name: Web team, email: web@example.com, existingSecret: site-admin}                 # key admin-password
  registration: all
  adminNetworks: [203.0.113.0/24]
  smtp: {enabled: true, host: smtp.example.com, username: site, existingSecret: site-smtp}    # key smtp-password
database:
  mode: external
  external: {host: mysql.example.com, existingSecret: site-db}                                # key db-password
trustedCA: {existingConfigMap: company-ca}
backup: {enabled: true, keep: 30}
objectStorage: {enabled: true, endpoint: "https://s3.example.com", bucket: backups, existingSecret: site-bucket}
monitoring:
  exporter: {enabled: true}
  serviceMonitor: {enabled: true}
  rules: {enabled: true}
```

- **One pod, always.** Ghost cannot run in two. An update is a break of half a minute to a minute.
- **Wrong passwords:** after five from one address, Ghost refuses that address for ten minutes. An office behind one address
  counts as one. Behind another proxy, set `ghost.trustedProxies`, or all visitors count as one. To let people in at once:
  `kubectl exec blog-ghost-db-0 -c mysql -- mysql -uroot ghost -e 'delete from rate_limits'`.
- **`adminNetworks`** also covers the part of Ghost's API that programs with an administration key use. What the pages of the
  site ask for stays open.
- **Newsletters** to many people need an account at Mailgun, in Ghost's Settings. `smtp` is for single messages.
- **Messages to members** come from `noreply@<exposure.host>`, not from `ghost.smtp.from`, until you enter another address in
  Ghost's Settings. Your mail server must allow it.
- **`database.external.tls: false`** only works with a user that signs in the old way (`mysql_native_password`).
- **A password of your own for the administrator** needs 10 characters or more, without words such as "password" or the name
  of the site. When Ghost refuses it, the setup job says so and waits; correct the Secret, and it goes on.
- **One of your own** for the bundled database may have letters, digits and most signs, but no quotes, spaces, backslashes
  or square and curly brackets: the MySQL image does not take them and says so in its log.
- **A router certificate of your own authority:** set `trustedCA.existingConfigMap` too. Ghost opens its own address to
  measure pictures, and otherwise writes an error to its log each time.
- **Argo CD and other GitOps tools** only render the chart, so generated values would change on every sync. Set
  `ghost.admin.existingSecret`, and with the bundled database `database.existingSecret` and `database.tls.existingSecret`.

## Backup and restore

```sh
kubectl create job backup-now --from=cronjob/blog-ghost-backup
```

To bring the newest one back (or `backup.restore=<name>`):

```sh
kubectl scale deployment blog-ghost --replicas=0
kubectl create job restore-now --from=cronjob/blog-ghost-restore
kubectl wait --for=condition=complete job/restore-now --timeout=15m
kubectl scale deployment blog-ghost --replicas=1
```

- The restore refuses to work while the site runs, and when a file of the backup is damaged. It keeps the database as it was
  in `.before-restore.sql.gz` on the volume with the backups.
- **Into a new installation:** install with the same `objectStorage` values and the first site's `objectStorage.prefix`
  (`<namespace>/<name>`), then the three steps above. Sign in with the first site's password.
- The Secrets are not part of the backup.

## Updates and uninstall

`helm upgrade` to a newer chart. Make a backup first: Ghost changes its tables at the start, and an older version cannot read
them any more. `helm uninstall` keeps the volumes and the generated Secrets.

## Tested on

OpenShift 5.0 (one node), 2026-12-30:

- **Three forms**, each with `helm test`: the demo; backups, bucket and monitoring; MySQL 8.4 outside with own passwords and
  e-mail.
- **While somebody writes post after post:** an update, Ghost killed at once, the database killed at once. All 230, 703 and 1,075
  confirmed posts were there afterwards. The site was away for 36, 27 and 27 seconds.
- **Closed doors:** nobody else can become the owner, by six ways of writing the address. Wrong passwords block the address,
  also with an invented `X-Forwarded-For`. `adminNetworks` refuses strangers, and the site stays open to them.
- **Backup and restore:** posts and pictures deleted and brought back, and a new installation made from the bucket alone. A
  damaged backup and a running site are refused.
- **MySQL outside** that takes encrypted connections only: a wrong name in the certificate is refused.
- **E-mail:** the code for a new browser, a wrong code, and a member's sign-up by link.
- **Monitoring:** numbers in Prometheus, and the alerts for a stopped site and a stopped database.
- **From other projects** only the page and the numbers can be reached, not Ghost itself or the database.
- **Removed and installed again:** the site is as before.

Not tested: plain Kubernetes, the sizes `medium` and `large`, newsletters through Mailgun, a real mail server with encryption,
the social web, the backup alerts, the Grafana dashboard in Grafana, an update to a newer Ghost.

## Not in this version

Several pods, Ghost's own traffic analytics (needs the service Tinybird), pictures in a bucket instead of the volume, the
social web on a server of your own.
