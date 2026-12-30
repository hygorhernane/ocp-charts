# Metabase

[Metabase](https://www.metabase.com), questions and dashboards over your databases, for OpenShift and Kubernetes. Runs under
OpenShift's default `restricted-v2` policy with no extra permissions: any user ID, no capabilities, read-only root filesystem.

- **No open first page.** A new Metabase gives its administration to whoever opens it first. Here a job makes the
  administrator before anybody can reach it.
- **Closed doors.** Links that work without signing in, the AI assistant, the interface for AI programs, maps from outside
  addresses, usage statistics and the search for new versions are off. You open what you need.
- **Databases from the values.** They are added by the job and kept as written, with passwords from Secrets. Metabase's own
  copies of these passwords are encrypted.
- **Company sign-in** with LDAP, where a group of the directory decides who is administrator.
- **Grows with you.** From one pod with its own PostgreSQL to several pods with a database outside.
- **Optional:** e-mail, extra database drivers, metrics, alerts, a Grafana dashboard, and a demo.

## Install

```sh
helm install reports metabase --repo https://hygorhernane.github.io/ocp-charts --version 0.1.0 \
  --set exposure.host=reports.apps.example.com \
  --set metabase.admin.email=you@example.com
helm test reports      # checks the page, the closed doors, the sign-in and the databases
```

For a first look add `--set demo.enabled=true`: an example database of a shop with orders, products and people, and a
dashboard. On plain Kubernetes also set `podSecurityContext.fsGroup=65532`.

```sh
kubectl get secret reports-metabase -o jsonpath='{.data.admin-password}' | base64 -d      # user: the mail address above
```

The password in the Secret is that of the first install. Change it later in Metabase, not here.

**Keep the Secret.** Its `encryption-key` is needed to read the passwords of your databases inside Metabase. Without it they
must be typed in again.

## Main options

| Key | Default | Meaning |
|---|---|---|
| `exposure.host` | required | Public name, also used in e-mails and links |
| `metabase.admin.*` | | Mail address (required) and name of the administrator |
| `metabase.existingSecret` | generated | Your own Secret with `admin-password`, `encryption-key`, `session-key` |
| `metabase.title`, `language`, `timezone` | Metabase, `en`, `UTC` | The time zone is used in reports |
| `metabase.databases` | `[]` | Databases to ask questions of; the password is in a Secret |
| `metabase.drivers` | `[]` | More database drivers: address and SHA-256 |
| `metabase.settings` | `{}` | Any Metabase setting by its name |
| `metabase.publicSharing`, `ai`, `updateCheck` | `false` | The closed doors |
| `metabase.smtp.*` | off | E-mail: invitations, reports on a schedule, alerts |
| `auth.type` | `local` | `ldap` for sign-in with your directory |
| `ha.enabled` | `false` | Several pods |
| `database.mode` | `bundled` | Metabase's own PostgreSQL: in the chart, or yours |
| `size` | `small` | Memory and processors: `small`, `medium`, `large` |
| `monitoring.*` | off | Metrics, alerts, dashboard |

All options: `values.yaml`, checked by `values.schema.json`.

## Production

```yaml
size: medium
ha: {enabled: true}
exposure: {host: reports.example.com}
metabase:
  title: Example & Sons
  timezone: Europe/Lisbon
  admin: {email: admin@example.com}
  existingSecret: reports-keys                       # keys admin-password, encryption-key, session-key
  databases:
    - name: Sales
      engine: postgres
      existingSecret: reports-sales                  # key password
      details: {host: postgresql.example.com, port: 5432, dbname: sales, user: reader, ssl: true, ssl-mode: verify-full}
  smtp: {enabled: true, host: smtp.example.com, username: reports, existingSecret: reports-smtp, from: reports@example.com}
auth:
  type: ldap
  ldap:
    host: ldap.example.com
    bindDn: cn=metabase,ou=services,dc=example,dc=com
    existingSecret: reports-ldap                     # key ldap-password
    userBase: ou=people,dc=example,dc=com
    groupBase: ou=groups,dc=example,dc=com
    adminGroup: cn=reports-admins,ou=groups,dc=example,dc=com
database:
  mode: external
  external: {host: postgresql.example.com, sslMode: verify-full, existingSecret: reports-db}      # key db-password
trustedCA: {existingConfigMap: company-ca}
monitoring:
  metrics: {enabled: true}
  serviceMonitor: {enabled: true}
  rules: {enabled: true}
```

- **Give Metabase a database user that can only read.** People who may write SQL can do whatever that user can.
- **Sign-in with OpenID Connect or SAML** is part of Metabase's paid edition, so it is not in this chart. LDAP is free.
- **Memory:** Java needs about 0.6 GB besides the data it works on. If you set `resources` yourself, give at least `3Gi`.
- **Start:** Metabase needs about a minute to start. With one pod, a restart is a pause of that length; use `ha.enabled` where
  that matters.
- **Outgoing calls:** Metabase asks `get.geojs.io` for the place of an address in its list of sign-ins. It has no setting for
  that. Where nothing may go out, block it with your firewall or an egress policy.
- **Backup:** Metabase's own database and the Secret, together.
- **Argo CD and other GitOps tools:** set `metabase.existingSecret` and an outside database. They only render the chart, so
  generated values would change on every sync.

## Updates and uninstall

`helm upgrade` to a newer chart. The job brings the database up to date, then the pods are replaced. With several pods, the old
version still answers for a moment on the newer database. Make a backup first: an older Metabase doesn't start on a newer
database. A database that you remove from the values stays in Metabase, with its questions; delete it there.
`helm uninstall` keeps the volume and the Secret.

## Tested on

- OpenShift 5.0 (one node), 2026-12-29: the demo and the production form (two pods, PostgreSQL outside that takes encrypted
  connections with a checked certificate, a prepared database, LDAP, e-mail). Each time: the first setup is closed, strangers
  and wrong passwords refused, the closed doors closed, the databases answer.
- LDAP: a member of the administrators' group becomes administrator, another person doesn't.
- An update of both pods while questions came in without pause: 4,772 answered, none refused.
- A restart (55 seconds for one pod) and changed values: questions kept, new title shown.
- Metabase's own database cannot be reached from another project. The numbers for Prometheus are at their address.
- Not tested: plain Kubernetes, extra drivers, a bundled database with several pods, the alerts in a running Prometheus, an
  update from an older Metabase.

## Not in this version

Metabase's paid functions, dashboards and questions from files, backups made by the chart.
