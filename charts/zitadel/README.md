# ZITADEL

[ZITADEL](https://zitadel.com), one sign-in for all your applications (OpenID Connect, SAML, passkeys, second factors), for
OpenShift and Kubernetes. Runs under OpenShift's default `restricted-v2` policy with no extra permissions: any user ID, no
capabilities, read-only root filesystem.

- **The master key is guarded.** ZITADEL starts with a wrong master key as if all were well, and then nobody can sign in. This
  chart notices another key before anything starts, and changes nothing.
- **Closed at the start.** Nobody can make an account alone, the sign-in page doesn't tell which names exist, and ten wrong
  passwords lock a person. The first administrator gets a generated password and must change it.
- **Nothing is sent home.** By itself ZITADEL reports its version, its public names and the number of people to its makers every
  day. Here that is off; `zitadel.config: {ZITADEL_SERVICEPING_ENABLED: true}` switches it on.
- **Several pods**, replaced one after the other while the others go on answering.
- **Rules from the values.** Sign-up, second factor, locking and the mail server are kept as written.
- **PostgreSQL** in the chart or outside, with encrypted connections and a checked certificate.
- **Backup and restore**, on a volume and in a bucket (S3). A backup that belongs to another master key is refused.
- **Optional:** mail, metrics, alerts, a Grafana dashboard, traces, and a demo.

## Keep the master key

**Everything secret in the database is encrypted with the master key. It can never be changed. Without it nobody can sign in
any more, and no backup helps.** Put a copy in a safe place on the first day, outside the cluster and not beside the backups:

```sh
kubectl get secret id-zitadel -o jsonpath='{.data.masterkey}' | base64 -d
```

`helm uninstall` keeps the Secret. If it is gone while the data is still there, the chart refuses to make a new one.

## Install

```sh
helm install id zitadel --repo https://hygorhernane.github.io/ocp-charts --version 0.1.0 \
  --set exposure.host=id.apps.example.com \
  --set zitadel.admin.email=you@example.com
helm test id      # checks the sign-in page, the public address, the closed doors and the rules
```

For a first look add `--set demo.enabled=true`: an organisation with three people, a project with roles, and an application. On
plain Kubernetes also set `podSecurityContext.fsGroup=65532`.

Open `https://id.apps.example.com` and sign in with your mail address and the password of the first start:

```sh
kubectl get secret id-zitadel -o jsonpath='{.data.admin-password}' | base64 -d
```

## Main options

| Key | Default | Meaning |
|---|---|---|
| `exposure.host` | required | Public name. ZITADEL answers only to it, and your applications trust it |
| `zitadel.admin.*` | | Mail address (required) and name of the first administrator |
| `zitadel.existingSecret` | generated | Your own Secret: `masterkey` (exactly 32 characters), `admin-password`, `system-key` (private RSA key) |
| `zitadel.organization`, `language` | Main, `en` | Only for the first start |
| `zitadel.registration` | `false` | `true`: everybody who reaches the page can make an account; needs mail |
| `zitadel.requireMfa` | `false` | Everybody needs a second factor |
| `zitadel.lockAfter` | `10` | Wrong passwords until a person is locked |
| `zitadel.smtp.*` | off | Mail: invitations, forgotten passwords |
| `zitadel.config` | `{}` | Any ZITADEL setting by the name of its variable |
| `ha.enabled`, `ha.replicas` | `false`, 2 | Several pods |
| `database.mode` | `bundled` | PostgreSQL in the chart, or yours (`external`) |
| `backup.*`, `objectStorage.*` | off | Backups by a schedule, also to a bucket |
| `size` | `small` | Memory and processors: `small`, `medium`, `large` |
| `monitoring.*`, `tracing.otlp.*` | off | Metrics, alerts, dashboard, traces |

All options: `values.yaml`, checked by `values.schema.json`.

## Production

```yaml
size: medium
exposure: {host: id.example.com}
zitadel:
  existingSecret: id-keys                              # keys masterkey, admin-password, system-key
  organization: Example Ltd
  admin: {email: admin@example.com}
  requireMfa: true
  jsonLogs: true
  smtp: {enabled: true, host: smtp.example.com, username: id, existingSecret: id-smtp, from: id@example.com}      # key smtp-password
ha: {enabled: true, replicas: 3}
database:
  mode: external
  external: {host: postgresql.example.com, existingSecret: id-db}                                                 # key db-password
trustedCA: {existingConfigMap: company-ca}
backup: {enabled: true}
objectStorage: {enabled: true, endpoint: https://s3.example.com, bucket: backups, existingSecret: id-s3}
monitoring:
  rules: {enabled: true}
```

Your own Secret, once and for all:

```sh
openssl rand -hex 16 | tr -d '\n' > masterkey; openssl genrsa -out system-key 4096
kubectl create secret generic id-keys --from-file=masterkey --from-file=system-key --from-literal=admin-password='...'
```

- **The database must exist**, with its owner as `database.user`. The chart needs no database administrator.
- **`system-key`** lets the chart's jobs administrate ZITADEL. Whoever has it can do everything, so protect the Secret. It may
  be changed; restart the pods afterwards.
- **Choose the public name well.** Another name later works, but every application and every passkey is tied to the old one.
- **The rules in the values win.** What you change in ZITADEL under sign-in rules or locking is set back at the next change of
  the values. New mail password in the Secret: `kubectl create job mail-1 --from=cronjob/id-zitadel-rules`.
- **Metrics are readable from outside.** ZITADEL has them on its only port, at `/debug/metrics`. They show how much is going on
  and the addresses inside ZITADEL, but no names of people. That's why they are off; block the path before your router if you
  need them and that is too much.
- **Argo CD and other GitOps tools:** set `zitadel.existingSecret` and an outside database. They only render the chart, so
  generated values would change on every sync.

### The administrator cannot sign in

After too many wrong passwords, also by a stranger who knows the address, or a lost password:

```sh
kubectl create job rescue-1 --from=cronjob/id-zitadel-rescue
```

It unlocks the administrator of `zitadel.admin.email` and gives them `admin-password` from the Secret, which they must change.

## Restore

The restore job never runs by itself. **It replaces everything** by what the backup has. Stop ZITADEL first:

```sh
kubectl scale deployment id-zitadel --replicas=0
kubectl create job restore-1 --from=cronjob/id-zitadel-restore
kubectl wait job/restore-1 --for=condition=complete --timeout=30m
kubectl scale deployment id-zitadel --replicas=1      # or your number of pods
```

It takes the newest backup, or the one named in `backup.restore`. If it refuses, nothing was changed, and
`kubectl logs job/restore-1 -c fetch` tells why.

For **a new installation from the bucket alone**: put the old master key into a Secret and name it in `zitadel.existingSecret`,
keep the old `exposure.host`, set `objectStorage.prefix` to the folder of the old installation (`<namespace>/<name>`), install,
and do the same.

### Move to another database

From the bundled PostgreSQL to yours: make a backup, stop ZITADEL, take the bundled database out of the way, and restore.

```sh
kubectl create job before-move --from=cronjob/id-zitadel-backup      # needs backup.enabled; wait until it is complete
kubectl scale deployment id-zitadel --replicas=0
kubectl delete statefulset id-zitadel-db                             # its volume stays
helm upgrade id ... --set database.mode=external,...                 # with your other values; wait until the setup job is complete
kubectl scale deployment id-zitadel --replicas=0                     # the upgrade started it again, empty
kubectl create job move --from=cronjob/id-zitadel-restore            # wait until it is complete
kubectl scale deployment id-zitadel --replicas=1
```

### A database that another ZITADEL used

Put that ZITADEL's master key into your Secret, set `database.mode=external` and, once, `zitadel.adoptDatabase=true`. Keep the
public name. Make a copy of the database before.

## Updates and uninstall

`helm upgrade` to a newer chart, after a backup. A job checks the master key and updates the tables; then the pods are replaced
one after the other. `helm uninstall` keeps the volumes and Secrets.

## Tested on

OpenShift 5.0 (one node, OpenShift Data Foundation), `restricted-v2`, 2026-12-30.

| What | Result |
|---|---|
| Install with the demo | Ready in 45 to 60 seconds. An application gets a signed token with the right roles for each of the three people |
| Strangers | Sign-up refused, also when the form is sent by hand. A wrong password and an unknown name get the same answer |
| Whole sign-ins without pause, two pods | Pod deleted: longest time without one 1.6 s. Pod killed: 2.4 s. Update: 1.7 s, once 36 s while the storage was slow. Bundled database deleted: 22 s |
| Another master key in the Secret | The new pod stops with a clear message, the old pods go on. With the Secret gone, the upgrade is refused |
| Locked administrator | Locked after ten wrong passwords, once only after twelve; let in again by the rescue job |
| Another public name and back | The person signs in under the new name, the old one gets no answer |
| Production form | Three pods, PostgreSQL outside with a checked certificate and a plain owner, mail with STARTTLS, a new password by mail, second factor required |
| Backup to a volume and a bucket | Restored into a new installation from the bucket alone: all 21 accounts and the keys that sign the tokens |
| Restore into PostgreSQL 16 | The restore commands with a new ZITADEL database (988 events), in containers, not on OpenShift |
| Restore with another master key, or while ZITADEL runs | Refused, nothing changed |
| From the bundled database to one outside, with the steps above | All accounts and keys are there, the person signs in |
| Alerts | Seen firing: server away, fewer pods, restarts, memory, failed answers, unfinished update, database away, database volume, backup failed, too old (in real time) and missing (with a shortened time). The one for the backup volume has the same rule as the database volume and was not tried |
| Another `system-key` in the Secret | After a restart of the pods the new key works and the old one is refused |
| Memory | 90 to 140 MB for each pod, 70 to 140 MB for the bundled database |

Not tested: plain Kubernetes, more than one node, SAML, passkeys, traces, the administration page in a browser by hand, an
update from an older ZITADEL.

## Not in this version

ZITADEL's new sign-in page (Login V2, a second program), several addresses in one installation, sign-in services such as
Google or LDAP from the values (add them in ZITADEL), an operator for PostgreSQL.
