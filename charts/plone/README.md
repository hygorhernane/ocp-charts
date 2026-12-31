# Plone

[Plone 6](https://plone.org) for OpenShift and Kubernetes: websites, portals and intranets with editing in the page,
publishing workflows and fine-grained permissions. Runs under OpenShift's default `restricted-v2` policy with no extra
permissions: any user ID, no capabilities, read-only root filesystem.

- **Complete.** The website (Volto behind nginx), the backend and PostgreSQL. The database can be your own.
- **One place for everything.** Pages, users, files and images are in PostgreSQL. Several replicas need no shared
  volume, and one database backup has it all.
- **Installs and updates itself.** A Job makes the site and the first administrator, and runs the updates of Plone and
  its add-ons.
- **Closed by default.** Only the website can be reached: the backend accepts only the website, the database only the
  backend. Zope's administration pages are not published.
- **Backups** of the whole site in one step, by a schedule, with a copy in a bucket. A second job brings them back, also
  into a new installation.
- **Optional:** numbers for Prometheus, alerts, a Grafana dashboard, and a demo: an example portal in English or Portuguese.

## Install

```sh
helm install my-site plone --repo https://hygorhernane.github.io/ocp-charts --version 0.1.0 \
  --set exposure.host=portal.apps.example.com --set plone.admin.email=me@example.com \
  --set plone.siteTitle="Portal of our city" --set plone.language=pt-br
kubectl get secret my-site-plone -o jsonpath='{.data.admin-password}' | base64 -d   # password of the user admin
helm test my-site
```

Sign in at `/login`. For a first look add `--set demo.enabled=true`: a portal of an invented town with services, news, events,
pictures and PDF files, one news item that waits for review, and the accounts `editor` and `reader` (passwords in the same
Secret: `demo-editor-password`, `demo-reader-password`). It is only made together with a new site, never in one that exists.

The host and the e-mail address are required. Use HTTPS. On OpenShift the Route does this. On plain
Kubernetes also set `podSecurityContext.fsGroup=65532` and, for the Ingress, `exposure.ingress.className` and
`exposure.ingress.tlsSecretName`.

## Main options

| Key | Default | Meaning |
|---|---|---|
| `image.tag`, `frontend.image.tag` | `6.2.4`, `19.9.0` | Versions of the backend (Plone) and of the website (Volto) |
| `size`, `workers` | `small` | Resources, and requests at the same time per backend pod: small 2, medium 3, large 4 |
| `ha.enabled`, `autoscaling.enabled` | `false` | More replicas of the website and the backend, fixed or by CPU use |
| `plone.siteTitle`, `siteDescription`, `language`, `timezone` | `Plone`, `en`, `UTC` | Used on the first install; later changed in Plone |
| `plone.admin.*` | `admin` | Used once, on the first install |
| `plone.exampleContent` | `true` | Plone's welcome page and first folders |
| `plone.addons` | `[]` | Add-ons to install in the site; they must be in the image |
| `plone.settings` | `{}` | Any record of Plone's configuration registry, by name |
| `plone.maxUploadSizeMB`, `requestTimeoutSeconds` | `100`, `120` | Limits of uploads and slow pages |
| `plone.smtp.*` | off | Mail server (STARTTLS, SSL or none) |
| `cron.pack.*` | weekly, 7 days | Removes old states of the content, kept for "undo" |
| `database.mode` | `bundled` | `external` for your own PostgreSQL |
| `exposure.type` | `auto` | Route on OpenShift, Ingress elsewhere |
| `backup.*`, `objectStorage.*` | off | Copies of the database by a schedule, and of these in a bucket (S3) |
| `monitoring.*` | off | Numbers, alerts, a Grafana dashboard |
| `demo.enabled` | `false` | An example portal in a new site; in Portuguese when `plone.language` starts with `pt` |

All options: `values.yaml`, checked by `values.schema.json`. What you set in `plone.addons`, `plone.settings` and
`plone.smtp` is applied on every `helm upgrade`, over changes made in Plone.

**Add-ons and themes.** The backend image has no shell and no `pip`, so an add-on is installed in a build image and copied:

```dockerfile
FROM registry.access.redhat.com/hi/python:3.13-builder AS build
USER 0
COPY --from=quay.io/hygorhernane/plone:6.2.4 /opt/plone /opt/plone
RUN python3 -m pip --python /opt/plone/bin/python install --no-cache-dir -c /opt/plone/requirements.lock my.addon
FROM quay.io/hygorhernane/plone:6.2.4
COPY --from=build /opt/plone /opt/plone
```

A theme or an add-on for the website needs your own Volto project, built into an image that answers on port 3000. Then:

```yaml
image: {registry: registry.example.com, repository: portal/plone, tag: 6.2.4-1}
frontend:
  image: {registry: registry.example.com, repository: portal/website, tag: 1.0.0}
plone:
  addons: [my.addon]
  settings: {plone.enable_self_reg: false}
```

## Production

```yaml
size: medium
ha: {enabled: true}
exposure: {host: portal.example.com}
database:
  mode: external
  external: {host: postgresql.example.com, existingSecret: plone-db}       # key db-password
plone:
  admin: {email: me@example.com, existingSecret: plone-admin}              # key admin-password
backup: {enabled: true, keep: 14}
persistence: {backup: {size: 100Gi}}
objectStorage: {enabled: true, endpoint: "https://s3.example.com", bucket: backups, existingSecret: plone-bucket}
monitoring:
  exporter: {enabled: true}
  serviceMonitor: {enabled: true}
  rules: {enabled: true}
```

The included PostgreSQL is one pod: fine for tests and small sites. When it is replaced, the site is away for a moment. The
database holds the whole site, files included, so give it enough space.

**Argo CD and other GitOps tools:** set the `existingSecret` options. They only render the chart, so a generated
password would change on every sync.

## Backup and restore

`backup.enabled=true` copies the database every night with `pg_dump`; the site stays open. A backup is a full copy, so the
volume needs about the size of the database, times `backup.keep`. For one at once:

```sh
kubectl create job backup-now --from=cronjob/my-site-plone-backup
```

To bring the newest one back (or another: `backup.restore=<name>`):

```sh
kubectl scale deployment my-site-plone-backend --replicas=0
kubectl create job restore-now --from=cronjob/my-site-plone-restore
kubectl wait --for=condition=complete job/restore-now --timeout=30m
kubectl scale deployment my-site-plone-backend --replicas=1        # or as many as before
```

- Everything in the database is replaced. If what is there now still matters, make a backup first.
- The restore refuses to work while the site runs, when the backup is damaged, and when it belongs to a newer Plone. A backup
  of an older one is updated on the way. If the restore breaks off, the site stays closed: run it again.
- **Into a new installation:** install with the same `objectStorage` values and the first site's `objectStorage.prefix`
  (`<namespace>/<name>`), then the steps above. The site takes the new address. People sign in with the passwords of the first
  site, the administrator too: keep a copy of its Secret. It is not part of the backup.
- **An outside database:** the user must own the database. `pg_dump` in `database.image` must not be older than your server.

## Monitoring

The chart brings no Prometheus. On OpenShift, monitoring for user projects must be on. `monitoring.exporter` adds a small
helper beside nginx (port 9113) and opens port 9180 of the backend: is the site open, does the database answer and how large
is it, answers by status code, time to answer, busy threads and waiting requests. These two ports show numbers only, to
everybody inside the cluster.

Alerts: website, backend or database down, requests that wait, a failed setup, volumes almost full, a backup that failed, is
too old (`monitoring.rules.backupMaxAgeHours`) or never worked. Most of them need only the cluster's own numbers.

## Updates

Back up first: Plone cannot go back to an older version. Then change both image tags (or the chart version) and run
`helm upgrade`. If the new version changes the content, visitors see "This site is being updated" meanwhile; otherwise
the pods are replaced one by one and the site stays open. An update that fails or is killed changes nothing. An image
older than the database is refused.

## Uninstall

`helm uninstall` keeps the database volume and the Secret with the passwords, so installing again with the same name
brings the site back. To remove everything, delete them too: for the release `my-site` they are the claim
`data-my-site-plone-db-0`, the Secret `my-site-plone` and, with backups, the claim `my-site-plone-backup`.

## Tested on

OpenShift 5.0 (one node), 2026-12-30 and 31:

- **Three forms**, each with `helm test`: the demo; two pods of each part with backups, bucket and monitoring; PostgreSQL 16
  and a mail server with sign-in outside the chart, with own passwords.
- **Demo:** visitors see 23 published items and find the PDF by its text, not the private page or the waiting news. The
  reader changes nothing; the editor writes but cannot publish. A second setup changes nothing, and in a site that already
  exists `demo.enabled` adds nothing.
- **While pods are deleted:** 220 pages read and 48 written while a website pod went, 53 and 12 while a backend pod went. None
  failed.
- **Update from the first version of this chart:** all 73 page views answered meanwhile; pages, pictures, files, users,
  settings and passwords as before.
- **Backup and restore:** in place, from a backup of a restored site, into PostgreSQL 16, and into a new installation from the
  bucket alone. A running site and a damaged backup are refused. A restore that was killed left the site closed, and the next
  one brought it back.
- **Alerts seen firing:** website, backend, included and outside database down, setup failed, database volume almost full,
  backup failed, backup too old.
- **From other projects** only the page and the two ports with numbers can be reached.

OpenShift Local 5.0, earlier: the update from Plone 6.1.7 with Volto 18.36 to 6.2.4 with 19.9, also when it was killed while
it wrote; an older image refused; data kept over a reinstall; signing in, writing and editing a page in Chrome.

Not tested: autoscaling under load, large sites, add-ons outside Plone's own, sites made by other installs, a bucket with a
company's own certificate, the alerts for waiting requests, the backup volume and a backup that never worked, the dashboard in
Grafana, plain Kubernetes (only rendered).

## Not in this version

A cache such as Varnish, an outside search server, sign-in with OpenID Connect or LDAP (possible with add-ons), several
sites in one release.
