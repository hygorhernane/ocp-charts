# Synapse

[Synapse](https://github.com/element-hq/synapse), a chat server of your own that speaks [Matrix](https://matrix.org), with
[Element Web](https://github.com/element-hq/element-web) as an optional page for the browser, for OpenShift and Kubernetes. Runs
under OpenShift's default `restricted-v2` policy with no extra permissions: any user ID, no capabilities, read-only root
filesystem.

- **Closed at the start.** Nobody can make an account alone, no guests, and no other Matrix server is let in or asked. The
  administrator's interface cannot be reached from outside.
- **Nothing leaves your cluster** until you switch it on: no usage report, no identity server, no key server, no push service, no
  opening of links. Element Web asks only your server; its page rules (CSP) do not let it ask anybody else.
- **The identity of the server is guarded.** Another server name or signing key in the settings stops the start before anything
  is changed.
- **Accounts** with a password, or company sign-in (OpenID Connect), also as the only way in.
- **PostgreSQL** in the chart or outside, with encrypted connections and a checked certificate.
- **Backup and restore** of messages and media together, on a volume and in a bucket (S3).
- **Optional:** mail, federation with chosen partners, calls through your TURN server, metrics, alerts, a Grafana dashboard, and a
  demo.

## Two things that last forever

**The name of the server.** It is part of every address (`@ana:example.com`) and every message, and can never be changed. The
short name of your company is a good one: `synapse.serverName=example.com`, with the server itself at `exposure.host=matrix.example.com`.
Without it, the server is called like its public address. That address may change later.

**The signing key.** It proves that this is your server. Backups don't contain it and are refused without it. Put a copy of the
Secret in a safe place on the first day, outside the cluster:

```sh
kubectl get secret chat-synapse -o yaml
```

`helm uninstall` keeps the Secret. If it is gone while the data is still there, the chart refuses to make a new one.

## Install

```sh
helm install chat synapse --repo https://hygorhernane.github.io/ocp-charts --version 0.1.0 \
  --set synapse.serverName=example.com \
  --set exposure.host=matrix.apps.example.com \
  --set element.enabled=true,element.exposure.host=chat.apps.example.com
helm test chat      # signs in, and checks that everything is closed that should be
```

For a first look add `--set demo.enabled=true`: three people, a few rooms and messages; only a new installation gets them. On
plain Kubernetes also set `podSecurityContext.fsGroup=65532`.

Open `https://chat.apps.example.com` and sign in as `admin`:

```sh
kubectl get secret chat-synapse -o jsonpath='{.data.admin-password}' | base64 -d
```

Other Matrix apps work too; type the address of the server (`https://matrix.apps.example.com`) into them.

### People

```sh
kubectl exec -it chat-synapse-0 -c synapse -- python /scripts/people.py add ana --name "Ana Costa"      # shows a password once
kubectl exec -it chat-synapse-0 -c synapse -- python /scripts/people.py list                            # also: password, remove, invite
```

Or let people sign in with their company account (`auth.oidc`), or make their own account with a code from you
(`synapse.registration=invite` and `people.py invite`).

## Main options

| Key | Default | Meaning |
|---|---|---|
| `exposure.host` | required | Public name of the server, for the apps |
| `synapse.serverName` | `exposure.host` | The part after the colon in every address. **Never changes** |
| `synapse.existingSecret` | generated | Your own Secret: `signing-key`, `registration-shared-secret`, `macaroon-secret-key`, `form-secret`, `admin-password` |
| `synapse.registration` | `none` | Who may make an account: `none`, `invite` (with a code), `all` (with a confirmed mail address) |
| `synapse.federation.*` | off | Talk with other Matrix servers: all, or only `allowedDomains` |
| `synapse.push.*` | off | Wake up phones. See below |
| `synapse.urlPreviews.*` | off | Small pictures of links. The server opens them itself; private addresses are never opened |
| `synapse.turn.*` | off | Calls between two people, through a TURN server of yours |
| `synapse.smtp.*` | off | Mail: forgotten passwords, confirmed addresses |
| `synapse.config` | `{}` | Any setting of Synapse by its own name |
| `element.*` | off | Element Web on its own host; `element.config` takes any of its settings |
| `auth.oidc.*` | off | Company sign-in; `only: true` ends passwords, `allowedGroups` limits who comes in |
| `database.mode` | `bundled` | PostgreSQL in the chart, or yours (`external`) |
| `uploadMaxSize` | `50M` | The largest file |
| `backup.*`, `objectStorage.*` | off | Backups by a schedule, also to a bucket |
| `size` | `small` | Memory, processors and caches: `small`, `medium`, `large` |
| `monitoring.*` | off | Metrics, alerts, dashboard |

All options: `values.yaml`, checked by `values.schema.json`.

## Production

```yaml
size: medium
exposure: {host: matrix.example.com}
synapse:
  serverName: example.com
  existingSecret: synapse-keys
  jsonLogs: true
  smtp: {enabled: true, host: smtp.example.com, username: synapse, existingSecret: synapse-smtp, from: chat@example.com}   # key smtp-password
element: {enabled: true, replicas: 2, exposure: {host: chat.example.com}}
auth:
  oidc: {enabled: true, issuer: https://keycloak.example.com/realms/main, existingSecret: synapse-oidc}                   # key oidc-client-secret
database:
  mode: external
  external: {host: postgresql.example.com, existingSecret: synapse-db}                                                    # key db-password
trustedCA: {existingConfigMap: company-ca}
backup: {enabled: true}
objectStorage: {enabled: true, endpoint: https://s3.example.com, bucket: backups, existingSecret: synapse-s3}
monitoring:
  metrics: {enabled: true}
  serviceMonitor: {enabled: true}
  rules: {enabled: true}
```

Your own Secret, once and for all:

```sh
kubectl create secret generic synapse-keys \
  --from-literal=signing-key="ed25519 a_$(openssl rand -hex 3) $(openssl rand -base64 32 | tr -d =)" \
  --from-literal=registration-shared-secret=$(openssl rand -hex 24) --from-literal=macaroon-secret-key=$(openssl rand -hex 24) \
  --from-literal=form-secret=$(openssl rand -hex 24) --from-literal=admin-password='...'
```

- **The database must exist**, and must sort by `C`, or Synapse would damage its own indexes later. The chart checks it:
  `createdb --encoding=UTF8 --locale=C --template=template0 --owner=synapse synapse`.
- **Company sign-in:** allow the address `https://matrix.example.com/_synapse/client/oidc/callback` at your sign-in service. The
  name of the claim `usernameClaim` becomes the person's address forever.
- **Whoever has `registration-shared-secret` can make administrators.** It works only inside the cluster, but protect the Secret.
- **Limits against guessing** go by the visitor's address. On OpenShift the router passes on the real one. With another ingress
  controller, make sure that it replaces `X-Forwarded-For` and does not add to what the visitor sent.
- **Argo CD and other GitOps tools:** set `synapse.existingSecret` and an outside database. They only render the chart, so
  generated values would change on every sync.

### One pod

Synapse runs as **one process in one pod**. Two on the same database would damage it, so there is no switch for more. When the pod
moves or is updated, apps wait and then go on: 7 to 16 seconds in our tests, longer when a new version has to change tables.
No message that an app showed as sent was lost.

One process uses little more than one processor core. In our lab, 20 people in one room who wrote 5 messages a second had each message
after 0.8 seconds; with 60 people and 10 messages a second it was 2.1 seconds and the core was full. Fast storage for PostgreSQL helps
most. For thousands of busy people you need Synapse's workers, which are not part of this chart.

### Phones, links and calls

- **Phones** are only woken up through the maker of the app, matrix.org for Element. With `synapse.push.enabled=true` that service
  learns which phone gets a message and when, but not the text, unless `synapse.push.content` is on too. Without push, the phone shows new
  messages when the app is opened.
- **Encryption** happens in the apps, and the server cannot read those messages; neither can a backup. Whoever loses all devices
  and has no recovery key loses the old encrypted messages. Ask people to create the recovery key that Element offers.
- **Calls** need a TURN server, for example coturn, with `use-auth-secret`. Group calls (Element Call, Jitsi) are not set up.

### Federation

With `synapse.federation.enabled=true` your people can talk with those of other Matrix servers. Name your partners in
`allowedDomains`, or it is every server in the world. If `serverName` is not `exposure.host`, the web site of `serverName` must
answer two addresses, with the header `Access-Control-Allow-Origin: *`:

```
https://example.com/.well-known/matrix/server   {"m.server": "matrix.example.com:443"}
https://example.com/.well-known/matrix/client   {"m.homeserver": {"base_url": "https://matrix.example.com"}}
```

The second one lets apps find the server by the short name, also without federation. Synapse never connects to
private addresses; name the network of a partner that has one in `allowedNetworks`.

## Restore

The restore job never runs by itself. **It replaces everything** by what the backup has: people, messages, media. Stop Synapse first:

```sh
kubectl scale statefulset chat-synapse --replicas=0
kubectl create job restore-1 --from=cronjob/chat-synapse-restore
kubectl wait job/restore-1 --for=condition=complete --timeout=60m
kubectl scale statefulset chat-synapse --replicas=1
```

It takes the newest backup, or the one named in `backup.restore`. If it refuses, nothing was changed, and
`kubectl logs job/restore-1 -c fetch` tells why. If it breaks off half-way, Synapse does not start until a restore went through. If
only some pictures or files are damaged in the backup, `backup.restoreIncomplete=true` brings back everything else.

**Devices that signed in after the backup are signed out**, and such an app deletes its keys for encrypted messages. People with a
recovery key get them back. In some apps old messages look strange until "Clear cache and reload".

For **a new installation from the bucket alone**, keep people away until it is done, or their apps meet an empty server and are all
signed out:

1. Put the old keys into a Secret, from your safe copy, and name it in `synapse.existingSecret`. Keep `synapse.serverName`; if it
   was never set, it is the old `exposure.host`.
2. Set `backup.enabled=true` and the bucket, with `objectStorage.prefix` as the folder of the old installation (`<namespace>/<name>`).
3. Install with `exposure.type=none`, wait until the pod is ready, and restore as above.
4. `helm upgrade` without `exposure.type=none`.

### Move to another database

From the bundled PostgreSQL to yours: make a backup, stop Synapse, take the bundled database out of the way, and restore.

```sh
kubectl create job before-move --from=cronjob/chat-synapse-backup      # needs backup.enabled; wait until it is complete
kubectl scale statefulset chat-synapse --replicas=0
kubectl delete statefulset chat-synapse-db                             # its volume stays
helm upgrade chat ... --set database.mode=external,...                 # with your other values. Synapse does not start with the empty database
kubectl scale statefulset chat-synapse --replicas=0
kubectl create job move --from=cronjob/chat-synapse-restore            # wait until it is complete
kubectl scale statefulset chat-synapse --replicas=1
```

### A Synapse you already have

Put its keys into your Secret (the signing key as one line, `ed25519 a_XXXX ...`), copy its folder `media_store` to the media volume,
use its database with `database.mode=external`, its name as `synapse.serverName`, and set `synapse.adoptDatabase=true` once. Make a
copy of the database before. Not tried with a server from outside.

## Updates and uninstall

`helm upgrade` to a newer chart, after a backup. Synapse changes its tables at the start and cannot go back to an older version
without a restore. `helm uninstall` keeps the volumes and Secrets.

## Tested on

OpenShift 5.0 (one node, OpenShift Data Foundation), `restricted-v2`, 2026-12-31 and 2027-01-01.

| What | Result |
|---|---|
| Install with the demo and Element Web | Ready in 33 to 55 seconds |
| Strangers | Sign-up and guests refused; rooms and people not shown; the administrator's interface, metrics and the federation paths closed from outside, also with tricks in the path; three wrong passwords, then "too many requests", also when each try invents another address |
| Two people in Element Web, headless Chrome | They read each other in an open and in an encrypted room. The page asked only the two hosts of this installation |
| Writing and reading without pause | Longest pause: pod deleted 20 s, pod killed 10 s, program killed 8 s, bundled database killed 8 s, update 16 s. Bundled database deleted: 13 to 16 s in three tries, 42 s once while the storage stood still. All 2471 confirmed messages are there, none twice |
| Production form | PostgreSQL outside with a checked certificate (another name is refused), mail with STARTTLS and password, a new password by mail, two pods of Element Web without a missing answer while one was deleted |
| Company sign-in with Dex | Account with name and mail address; a person outside `allowedGroups` is refused; `only: true` |
| Sign-up with a code, and with a mail address | A code works once; no account before the link in the mail was opened |
| Pictures of links | Two public pages work; seven addresses inside the cluster are refused |
| Federation between two installations | Messages both ways; a server that is not in `allowedDomains` gets none |
| Backup to a volume and a bucket | A second backup copies no file again. Restored in place, and into a new installation from the bucket alone, where people stayed signed in |
| Restore while Synapse runs, with another signing key, of a damaged backup, with an error in the middle | Refused, nothing changed. Damaged on the volume but good in the bucket: taken from the bucket |
| Restore into PostgreSQL 16 | The restore commands with the lab's database, then Synapse started with it; in containers, not on OpenShift |
| From the bundled database to one outside, with the steps above | All messages and files are there |
| Another server name or signing key, Secret gone, database empty | Refused with a sentence that says what to do |
| Alerts | All 13 kinds seen firing; for four of them the waiting time was made shorter in the test. With the database away for two minutes Synapse answered with errors and did not restart |
| Memory | 95 to 150 MB for Synapse, 60 to 135 MB for the bundled database, 45 MB for Element Web |

Not tested: plain Kubernetes, more than one node, phones and push, calls through a TURN server, federation with the open internet, other
sign-in services than Dex, an existing Synapse with `adoptDatabase`, an update from an older Synapse.

## Not in this version

Workers, media in a bucket (Synapse's storage provider for it is not in the image), bridges and other application services,
Element Call and Jitsi, Matrix Authentication Service, an operator for PostgreSQL.

## Licences

This chart is under Apache-2.0. Synapse and Element Web are programs of Element (New Vector Ltd) under the **AGPL-3.0**, or under a
commercial licence from Element. Whoever changes one of them and lets others use it over the network must offer them the changed
source. This chart runs both unchanged; their sources are at the addresses above.
