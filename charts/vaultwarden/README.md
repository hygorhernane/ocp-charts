# Vaultwarden

[Vaultwarden](https://github.com/dani-garcia/vaultwarden), a password safe for people and teams that works with the Bitwarden
apps and browser extensions, for OpenShift and Kubernetes. Runs under OpenShift's default `restricted-v2` policy with no extra
permissions: any user ID, no capabilities, read-only root filesystem.

- **Nobody can sign up.** People come in by invitation, or with your company sign-in. You can open sign-up for your mail domain.
- **The administration page has a generated password**, of which the server only gets the Argon2 hash. Switch the page off when
  everybody is in.
- **Guessing is slowed down**, and a visitor cannot get around that by inventing an address.
- **PostgreSQL** in the chart or outside, with encrypted connections and a checked certificate.
- **Backup and restore** of database, attachments and keys together, on a volume and in a bucket (S3). A restore changes
  everything or nothing.
- **Optional:** mail, company sign-in (OpenID Connect), push messages for phones, alerts, a Grafana dashboard, and a demo.

Vaultwarden is an independent project, not made or supported by Bitwarden.

## Install

```sh
helm install safe vaultwarden --repo https://hygorhernane.github.io/ocp-charts --version 0.1.0 \
  --set exposure.host=safe.apps.example.com
helm test safe      # checks the page, the closed doors and the administration page
```

For a first look add `--set demo.enabled=true`: a person with a filled safe and an organisation. On plain Kubernetes also set
`podSecurityContext.fsGroup=65532`.

Invite people at `https://safe.apps.example.com/admin`, or by name in `vaultwarden.invite`. The page's password:

```sh
kubectl get secret safe-vaultwarden -o jsonpath='{.data.admin-token}' | base64 -d
```

In the Bitwarden apps, choose "Self-hosted" on the sign-in page and type the same address.

**A lost master password is lost.** The safes are encrypted on the people's own devices. Nobody can open them from the server,
neither you nor a backup.

## Main options

| Key | Default | Meaning |
|---|---|---|
| `exposure.host` | required | Public name. Apps, links and passkeys are tied to it |
| `vaultwarden.invite` | `[]` | Mail addresses that are invited after the installation |
| `vaultwarden.registration` | `false` | `true`: everybody who reaches the page may open an account |
| `vaultwarden.registrationDomains` | `[]` | People with such a mail address may, after confirming it by mail |
| `vaultwarden.organizations` | `all` | Who may make an organisation: `all`, `none`, or mail addresses |
| `vaultwarden.admin.enabled` | `true` | The page `/admin` |
| `vaultwarden.existingSecret` | generated | Your own Secret with `admin-token`: the password, or its Argon2 hash |
| `vaultwarden.audit.*` | on, 365 days | Who did what in an organisation |
| `vaultwarden.icons` | `false` | `true` lets the server fetch the icons of all web sites in the safes |
| `vaultwarden.smtp.*` | off | Mail. Strongly recommended, see below |
| `vaultwarden.push.*` | off | Changes reach phones at once, through Bitwarden's servers |
| `auth.oidc.*` | off | Company sign-in |
| `vaultwarden.config` | `{}` | Any Vaultwarden setting by its name |
| `database.mode` | `bundled` | PostgreSQL in the chart, or yours (`external`) |
| `backup.*`, `objectStorage.*` | off | Backups by a schedule, also to a bucket |
| `size` | `small` | Memory and processors: `small`, `medium`, `large` |
| `monitoring.*` | off | Alerts and a dashboard |

All options: `values.yaml`, checked by `values.schema.json`.

## Production

```yaml
size: medium
exposure: {host: safe.example.com}
vaultwarden:
  invite: [ana@example.com]
  organizations: ana@example.com                                # only Ana makes organisations
  smtp: {enabled: true, host: smtp.example.com, username: safe, existingSecret: safe-smtp, from: safe@example.com}    # key smtp-password
auth:
  oidc:
    enabled: true
    issuer: https://keycloak.example.com/realms/main
    existingSecret: safe-oidc                                   # key oidc-client-secret
database:
  mode: external
  external: {host: postgresql.example.com, existingSecret: safe-db}                                                   # key db-password
trustedCA: {existingConfigMap: company-ca}
backup: {enabled: true}
objectStorage: {enabled: true, endpoint: https://s3.example.com, bucket: backups, existingSecret: safe-s3}
monitoring:
  rules: {enabled: true}
```

- **Set a mail server before you invite people.** Without one, whoever knows an invited address can take the invitation. With
  one, only the link in the mail opens the account.
- **Change settings in the values, not on `/admin`.** "Save" there shows an error, and the change still works until the next
  restart. That includes sign-up, so look there before you leave the page.
- **Switch `/admin` off** when everybody is in: `vaultwarden.admin.enabled=false`.
- **Memory, if you set `resources` yourself:** each sign-in at `/admin` needs 64 MB, and a safe with 9,000 entries needs about
  130 MB while a device loads it. With too little, Vaultwarden is stopped and started again.
- **One pod.** Vaultwarden keeps files and sessions for one server, so an update or a lost node is a pause. The apps go on
  showing the entries they have.
- **Company sign-in keeps the master password.** The sign-in service decides who gets in; the master password opens the safe, and
  no server may know it. The address to enter at your sign-in service is `https://<host>/identity/connect/oidc-signin`.
- **Backups hold everything**, encrypted entries as well as mail addresses and attachments. Protect the bucket like the server.
- **Argo CD and other GitOps tools:** set `vaultwarden.existingSecret` and an outside database. They only render the chart, so
  generated values would change on every sync.

## Restore

The restore job never runs by itself. **It replaces everything** by what the backup has. Stop Vaultwarden first:

```sh
kubectl scale statefulset safe-vaultwarden --replicas=0
kubectl create job restore-1 --from=cronjob/safe-vaultwarden-restore
kubectl wait job/restore-1 --for=condition=complete --timeout=30m
kubectl scale statefulset safe-vaultwarden --replicas=1
```

It takes the newest backup, or the one named in `backup.restore`. If it refuses, nothing was changed, and
`kubectl logs job/restore-1 -c fetch` tells why.

For **a new installation from the bucket alone**, set `objectStorage.prefix` to the folder of the old one
(`<namespace>/<name>`), install, and do the same. The new one may use another kind of database.

### Move to another database

From the bundled PostgreSQL to yours: make a backup, stop Vaultwarden, take the bundled database out of the way, and restore.

```sh
kubectl create job before-move --from=cronjob/safe-vaultwarden-backup      # needs backup.enabled; wait until it is complete
kubectl scale statefulset safe-vaultwarden --replicas=0
kubectl delete statefulset safe-vaultwarden-db                             # its volume stays
helm upgrade safe ... --set database.mode=external,...                     # with your other values
kubectl scale statefulset safe-vaultwarden --replicas=0                    # the upgrade started it again, empty
kubectl create job move --from=cronjob/safe-vaultwarden-restore            # wait until it is complete
kubectl scale statefulset safe-vaultwarden --replicas=1
```

Nobody should sign in before the last step. Delete the volume `data-safe-vaultwarden-db-0` when all is well.

## Updates and uninstall

`helm upgrade` to a newer chart, after a backup: an older Vaultwarden doesn't start on a newer database. `helm uninstall` keeps
the volumes and Secrets.

## Tested on

OpenShift 5.0 (one node, OpenShift Data Foundation), `restricted-v2`, 2026-12-30.

| What | Result |
|---|---|
| Bitwarden's official command-line program 2026.11.2 | Signs in, reads entries, folders and an organisation's passwords, writes and reads back |
| Strangers | Sign-up refused, an invited address without the mail's link refused, eight wrong guesses at `/admin` stopped from the fourth on, also with invented addresses |
| Writing without pause while the pod was deleted, killed and updated twice, and the database deleted | All 1,476 confirmed entries are there. Pauses: 7 to 21 seconds, once nearly a minute with slow storage |
| Production form | PostgreSQL outside with a checked certificate, mail with STARTTLS, invitation by mail, company sign-in, an attachment of 700,000 bytes |
| Backup to a volume and a bucket | Restored into a new installation from the bucket alone: the person, all 789 entries and the attachment, with the old password |
| Restore into PostgreSQL 16 | The restore commands with an empty Vaultwarden database, in containers, not on OpenShift |
| Restore while Vaultwarden runs | Refused, nothing changed |
| From the bundled database to one outside, with the steps above | All 325 entries and the organisation are there |
| Alerts | Seen firing: server away, restarts, memory, data volume, database away, backup failed, missing and too old, the last two with shortened times. The ones for the database and backup volumes have the same rule as the data volume and were not tried |
| Memory | 15 MB without load; six and a half hours with a limit of 48 MB, without a restart |

Not tested: plain Kubernetes, more than one node, push messages, phones, the web page in a browser by hand, an update from an
older Vaultwarden.

## Not in this version

Several pods (Vaultwarden cannot), numbers of its own for Prometheus (it has none), other databases than PostgreSQL.
