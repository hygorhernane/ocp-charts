# NetBox

[NetBox](https://netboxlabs.com/oss/netbox/), the inventory of your networks, IP addresses, racks, cables, circuits, virtual machines
and devices, with background workers, PostgreSQL and Valkey, for OpenShift and Kubernetes. Runs under OpenShift's default
`restricted-v2` policy with no extra permissions: any user ID, no capabilities, read-only root filesystem.

- **Closed at the start.** Every page, API endpoint, GraphQL and uploaded file requires a sign-in or token. Metrics stay on port
  9100 and are never served on the public address.
- **Nothing leaves your cluster** until you switch it on: no census report, no update check, no plugin list from outside, no
  remote assistant.
- **Accounts** in NetBox, company sign-in (OpenID Connect, also as the only way in), or a directory (LDAP / Active Directory) with
  nested groups mapped to NetBox roles.
- **PostgreSQL and Valkey** in the chart or outside, with encrypted connections, checked certificates, and server-side keepalives so
  a killed pod never leaves address-allocation locks behind.
- **Backup and restore** of the database, uploaded pictures and custom scripts together, on a volume and in a bucket (S3).
- **Optional:** high availability with several web pods and workers, files in a bucket, custom plugins, mail, metrics, alerts, a
  Grafana dashboard, and a demo network.

## One Secret to keep safe

`api-token-pepper` signs every API token. Backups never contain Secrets: if you restore into a new installation with a different
pepper, everything else comes back, but old API tokens stop working until you put the old pepper back. Keep a copy of the Secret
outside the cluster on the first day:

```sh
kubectl get secret netbox -o yaml
```

`helm uninstall` keeps the Secrets and volumes. If the Secret is deleted while the database volume is still there, the chart
refuses to generate a new one.

## Install

```sh
helm install netbox netbox --repo https://hygorhernane.github.io/ocp-charts --version 0.1.0 \
  --set exposure.host=netbox.apps.example.com
helm test netbox      # checks login, API, worker queue, file storage and migrations
```

The first start runs Django's migrations and takes about 3 to 9 minutes depending on storage speed. For a first look add
`--set demo.enabled=true`: a small example network (sites, racks, devices, prefixes, cables) and a non-admin user `demo`; only a
new installation gets them. On plain Kubernetes also set `podSecurityContext.fsGroup=65532`.

Open `https://netbox.apps.example.com` and sign in as `admin`:

```sh
kubectl get secret netbox -o jsonpath='{.data.admin-password}' | base64 -d
```

## Main options

| Key | Default | Meaning |
|---|---|---|
| `exposure.host` | required | Public name; NetBox answers only to this name (and `netbox.extraHosts`) |
| `netbox.existingSecret` | generated | Your own Secret: `secret-key`, `api-token-pepper`, `admin-password` |
| `netbox.plugins`, `netbox.pluginsConfig` | `[]`, `{}` | Python plugin modules (must be installed in the image) and their settings |
| `netbox.config`, `netbox.pythonConfig` | `{}`, `""` | Any NetBox setting by its own name, or raw Python for complex settings |
| `netbox.smtp.*` | off | Mail server for error reports and custom scripts |
| `netbox.updateCheck` | `false` | Ask GitHub and netbox.dev for releases and news |
| `auth.type` | `local` | `local`, `oidc` (OpenID Connect) or `ldap` (directory) |
| `auth.oidc.*` | off | Issuer, client ID, Secret, groups (`allowedGroups`, `adminGroups`, `editGroups`, `readGroups`), `only: true` |
| `auth.ldap.*` | off | Host, port, TLS (`ssl`, `starttls`, `none`), bind DN, user/group search and role groups |
| `database.mode` | `bundled` | PostgreSQL in the chart, or yours (`external`, PostgreSQL 14+) |
| `cache.mode` | `bundled` | Valkey in the chart, or yours (`external`, Valkey/Redis 6.2+) |
| `media.storage` | `volume` | Uploaded pictures and scripts on a PVC (`volume`) or in `objectStorage` (`bucket`) |
| `ha.enabled`, `ha.replicas` | `false`, `2` | Multiple web pods and workers; requires `media.storage=bucket` or `ReadWriteMany` PVC |
| `worker.replicas`, `worker.queues` | `0`, `[high, default, low]` | Background workers for webhooks, scripts, reports and housekeeping (`0`: 1, or 2 with `ha.enabled`) |
| `backup.*`, `objectStorage.*` | off | Scheduled backups (database + media + scripts) to a volume and/or S3 bucket |
| `size` | `small` | Resource presets and web worker processes: `small`, `medium`, `large` |
| `monitoring.*` | off | Metrics on port 9100, ServiceMonitor, PrometheusRule alerts, Grafana dashboard |

All options: `values.yaml`, checked by `values.schema.json`.

## Production

```yaml
size: medium
exposure: {host: netbox.example.com}
netbox:
  existingSecret: netbox-keys
  timezone: Europe/Berlin
  jsonLogs: true
  smtp: {enabled: true, host: smtp.example.com, username: netbox, existingSecret: netbox-smtp, from: netbox@example.com, errorsTo: [network-team@example.com]}
ha: {enabled: true}
auth:
  type: oidc
  oidc:
    issuer: https://keycloak.example.com/realms/main
    existingSecret: netbox-oidc                                                # key oidc-client-secret
    allowedGroups: [network-readers]
    adminGroups: [network-admins]
    editGroups: [network-team]
    readGroups: [network-readers]
database:
  mode: external
  external: {host: postgresql.example.com, existingSecret: netbox-db}          # key db-password
cache:
  mode: external
  external: {host: valkey.example.com, existingSecret: netbox-cache}           # key cache-password
media: {storage: bucket}
objectStorage: {enabled: true, endpoint: https://s3.example.com, bucket: netbox, existingSecret: netbox-s3}
trustedCA: {existingConfigMap: company-ca}
backup: {enabled: true}
monitoring:
  metrics: {enabled: true}
  serviceMonitor: {enabled: true}
  rules: {enabled: true}
  dashboards: {enabled: true}
```

- **Company sign-in (OIDC):** allow the redirect URI `https://netbox.example.com/oauth/complete/oidc/`. With `auth.oidc.only=true`
  the password form is hidden and password logins and password-created tokens are refused; at least one `adminGroups` entry is
  required.
- **Directory (LDAP):** supports `ssl` (LDAPS), `starttls` and nested groups (`member` or `uniqueMember`). Users with a local
  NetBox password are refused from signing in via LDAP to prevent account collisions.
- **Argo CD and GitOps:** set `netbox.existingSecret` and external database/cache, because Helm templating without cluster lookup
  would regenerate Secrets on every sync.

### Plugins

NetBox plugins are Python packages installed in the image (never downloaded at pod start). Build a small site image on top of ours:

```dockerfile
FROM quay.io/hygorhernane/netbox:4.7.8-2
USER 0
RUN /opt/venv/bin/pip install --no-cache-dir netbox-plugin-dns==1.7.4
USER 65532
```

Then point `image.*` at your build and enable the module in `netbox.plugins` and `netbox.pluginsConfig`. The setup Job runs the
plugin's migrations automatically while NetBox shows a maintenance page.

## Restore

The restore CronJob is suspended and never runs on its own. **It replaces the database, uploaded pictures and custom scripts** with
the chosen backup. Stop the web and worker pods first:

```sh
kubectl scale deployment netbox netbox-worker --replicas=0
kubectl create job restore-1 --from=cronjob/netbox-restore
kubectl wait job/restore-1 --for=condition=complete --timeout=60m
kubectl scale deployment netbox netbox-worker --replicas=1      # or 2 with ha.enabled
```

It restores the newest backup, or the one named in `backup.restore`. If a checksum fails or NetBox is still running, nothing is
changed (`kubectl logs job/restore-1 -c fetch`). After loading the database and files, the restore Job runs `setup.py` so a backup
from an older NetBox version is migrated automatically.

For **a new installation from a bucket alone**:

1. Create a Secret with your saved `secret-key`, `api-token-pepper` and `admin-password`, and name it in `netbox.existingSecret`.
2. Set `backup.enabled=true`, `persistence.backup.enabled=false`, `objectStorage.*`, and `backup.restorePrefix=<old-ns>/<old-name>`.
3. Install, wait until ready, stop the deployments, run the restore Job, and start the deployments again.

### Move to another database or from a volume to a bucket

Make a backup first (`kubectl create job before-move --from=cronjob/netbox-backup`), stop NetBox and the workers, delete the old
bundled StatefulSet (`netbox-db`) or media PVC (`netbox-media`), upgrade with `database.mode=external` or `media.storage=bucket`,
stop the deployments again, run the restore Job, and scale back up.

### An existing NetBox database

Use `database.mode=external` with your existing database and set `netbox.adoptDatabase=true` once so the chart accepts a database
that does not yet have its `chart_state` table.

## Updates and uninstall

Back up before upgrading with `helm upgrade`. During schema migrations NetBox serves a 503 maintenance page instead of failing
requests against half-migrated tables. `helm uninstall` keeps PVCs and Secrets.

## Tested on

OpenShift 5.0 (one node, OpenShift Data Foundation), `restricted-v2`, 2026-12-31 and 2027-01-01.

| What | Result |
|---|---|
| Demo installation | Ready in 8 to 9 minutes on slow Ceph storage (2:17 locally in Podman); `helm test` all checks pass |
| Production form | Two web pods, two workers, external PostgreSQL and Valkey with verified TLS, S3 bucket for media and scripts, Dex OIDC (admin/edit/read/refused groups), STARTTLS mail, signed HTTPS webhook with company CA, Prometheus metrics from all four pods |
| Directory sign-in (LDAPS) | Verified TLS against glauth; admin, edit, read, refused group, wrong password and local admin tested |
| `auth.oidc.only` | Login form hidden, password login and password token creation refused, OIDC works |
| Writing without pause (2 web + 2 workers) | Settings updated twice, web pod deleted/killed: 0.6 to 0.9 s pause; worker killed: 5.3 s; external Valkey deleted: 3.8 s. 0 of 5,733 changes lost |
| Writing without pause (1 web + 1 worker) | Settings update 8 s, web killed 18 to 21 s, web deleted 47 s, Valkey deleted 11.5 s, database deleted 21 s / killed 15 s. Nothing lost |
| Killed web pod holding IPAM advisory lock | PostgreSQL terminated the dead session via TCP keepalives in 15 to 30 s (instead of 2 hours) |
| Custom plugin | Built site image with `netbox-plugin-dns` 1.7.4; migrations applied cleanly (~25 s maintenance window) |
| Backup and restore | Volume and bucket; refused while running; in-place restore, damaged backup refused without changes, restore into a new installation from bucket alone (old API tokens worked), restore into PostgreSQL 16 (containers) |
| Browser test (headless Chrome) | 189 requests across devices, racks, prefixes, cable trace, search, API and GraphQL: all to NetBox itself, zero script errors |
| Network policies | From another namespace: only port 8080 when `networkPolicy.from` is empty; database, cache, status and metrics ports closed |
| Alerts | All 19 kinds seen firing, in the demo form and the production form; for five of them the waiting time was made shorter in the test. After the recovery only the one for a script that was made to fail was left |
| Memory | 430 to 460 MB per web process, 460 to 480 MB per worker, up to 850 MB during setup |

Not tested: plain Kubernetes, multi-node clusters, `ReadWriteMany` media PVC, SAML, updates from an older NetBox release.

## Licences

This chart is under Apache-2.0. NetBox is under Apache-2.0.
