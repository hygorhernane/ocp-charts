# Forgejo

[Forgejo](https://forgejo.org), a light Git service with code reviews, issues, projects, packages and large files, for
OpenShift and Kubernetes. Runs under OpenShift's default `restricted-v2` policy with no extra permissions: any user ID, no
capabilities, read-only root filesystem.

- **Closed by default.** Strangers see nothing and cannot make an account; new repositories are private; generated
  passwords; metrics behind a token of their own.
- **Passwords stay in memory.** The configuration file is made anew at every start, in memory. No password of the chart is
  written to the volume.
- **HTTPS and SSH.** A Route or Ingress for the web, and a service of its own for `git` over SSH.
- **Company sign-in** (OpenID Connect): accounts are made at the first sign-in, and groups decide who is an administrator.
- **Grows with you.** From one pod with its own PostgreSQL to a database, Valkey and an S3 bucket outside.
- **Optional:** e-mail, metrics, alerts, a Grafana dashboard, and a demo.

## Install

```sh
helm install code forgejo --repo https://hygorhernane.github.io/ocp-charts --version 0.1.0 \
  --set exposure.host=git.apps.example.com
helm test code      # checks sign-in, and sends code and a large file there and back
```

For a first look add `--set demo.enabled=true`: a company with a repository, issues, a milestone and a proposed change.
On plain Kubernetes also set `podSecurityContext.fsGroup=65532`.

```sh
kubectl get secret code-forgejo -o jsonpath='{.data.admin-password}' | base64 -d      # user: forgejo-admin
```

The password in the Secret is that of the first install. Change it later in Forgejo, not here.

## Main options

| Key | Default | Meaning |
|---|---|---|
| `exposure.host` | required | Public name; part of every clone address |
| `ssh.type`, `ssh.host`, `ssh.port` | `ClusterIP`, 22 | `LoadBalancer` or `NodePort`: Git over SSH for people outside. A Route cannot carry it |
| `forgejo.publicAccess`, `forgejo.registration` | `false` | Open to strangers: public repositories, making an account |
| `auth.type`, `auth.oidc.*` | `local` | `oidc`: sign-in with Keycloak, Entra ID and others |
| `database.mode`, `cache.mode` | `bundled`, `none` | PostgreSQL and Valkey: in the chart or outside |
| `objectStorage.*` | off | Large files, attachments, packages and pictures in an S3 bucket |
| `forgejo.smtp.*` | off | E-mail |
| `forgejo.config` | `{}` | Any setting of `app.ini` by its section and name |
| `monitoring.*` | off | Metrics, alerts, dashboard |

All options: `values.yaml`, checked by `values.schema.json`.

## Production

```yaml
size: medium
exposure: {host: git.example.com}
ssh: {type: LoadBalancer, host: git-ssh.example.com}
persistence: {data: {storageClass: fast, size: 200Gi}}
database:
  mode: external
  external: {host: postgresql.example.com, sslMode: verify-full, existingSecret: git-db}      # key db-password
cache:
  mode: external
  external: {host: valkey.example.com, tls: true, existingSecret: git-cache}                  # key cache-password
objectStorage: {enabled: true, endpoint: s3.example.com, bucket: git, existingSecret: git-s3}
auth:
  type: oidc
  oidc:
    issuer: https://sso.example.com/realms/main
    existingSecret: git-oidc                                                                  # key oidc-client-secret
    adminGroup: platform
    allowedGroup: developers
forgejo:
  smtp: {enabled: true, host: smtp.example.com, from: "Code <git@example.com>", existingSecret: git-smtp}
  config:
    webhook: {ALLOWED_HOST_LIST: "external,*.svc"}      # let webhooks reach Jenkins and others inside the cluster
```

- **Sign-in service:** the redirect address to allow there is `https://<host>/user/oauth2/company/callback`, and the token
  must carry the groups.
- **Webhooks** reach only addresses outside the cluster by default, so nobody can use Forgejo to look around inside it.
- **Backup:** the volume, the database and the Secret `code-forgejo` (or your own), taken together. Without `secret-key` from
  that Secret, stored passwords of mirrors cannot be read any more.
- **Argo CD and other GitOps tools:** set `forgejo.existingSecret`. They only render the chart, so generated values would
  change on every sync.
- **Forgejo Actions:** `forgejo.actions=true` is only the switch. Runners are not part of this chart: they need more rights than
  `restricted-v2` gives. Tekton or Jenkins can build instead, started by a webhook.

## Updates and uninstall

`helm upgrade` to a newer chart. The database is brought up to date before the new version starts. Make a backup first: an
older Forgejo cannot read a newer database. There is a break of about 20 seconds.
`helm uninstall` keeps the volumes and the Secret.

## Tested on

OpenShift 5.0, one node, Ceph block storage, 2026-12-29. `helm test` passed in both forms below.

| What | Result |
|---|---|
| The demo; and the production form: PostgreSQL and Valkey outside, S3 bucket from Ceph, sign-in with Dex, an authority of its own | Works, `restricted-v2`, read-only root, no restarts |
| Strangers and wrong passwords | Refused: pages, repositories, metrics |
| Company sign-in | The account is made at the first sign-in; its group makes it an administrator |
| Code over HTTP, large files (LFS), SSH | Go in and come back; SSH answers |
| Restart, and settings changed with `helm upgrade` | Taken over; no password is written to the volume |
| Update while a program sends code without pause | 18 s break, 46 of 99 pushes refused in it; the last state of both sides is the same |
| Renovate from this catalog as a user | See the chart `renovate` |

Not tested: plain Kubernetes, e-mail, `LoadBalancer` for SSH, Forgejo Actions with a runner.

## Not in this version

Runners for Forgejo Actions, LDAP from the values (set it up in Forgejo's administration), MySQL and MariaDB.

**One server only.** Forgejo keeps its locks for merges and pushes in its own memory, so two servers on the same repositories
could damage them. The chart therefore has no option for more. If the pod or its machine stops, Kubernetes starts it again.
