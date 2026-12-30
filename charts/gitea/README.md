# Gitea

[Gitea](https://about.gitea.com), a light Git service with code reviews, issues, projects, packages and large files, for
OpenShift and Kubernetes. Runs under OpenShift's default `restricted-v2` policy with no extra permissions: any user ID, no
capabilities, read-only root filesystem.

- **Closed by default.** Strangers see nothing and cannot make an account; new repositories are private; generated
  passwords; metrics behind a token of their own.
- **Passwords stay in memory.** The configuration file is made anew at every start, in memory. No password of the chart is
  written to the volume.
- **HTTPS and SSH.** A Route or Ingress for the web, and a service of its own for `git` over SSH.
- **Company sign-in** (OpenID Connect): accounts are made at the first sign-in, and groups decide who is an administrator.
- **Grows with you.** From one pod with its own PostgreSQL to several pods with a database, Valkey and an S3 bucket outside.
- **Optional:** e-mail, metrics, alerts, a Grafana dashboard, and a demo.

## Install

```sh
helm install code gitea --repo https://hygorhernane.github.io/ocp-charts --version 0.1.0 \
  --set exposure.host=git.apps.example.com
helm test code      # checks sign-in, and sends code and a large file there and back
```

For a first look add `--set demo.enabled=true`: a company with a repository, issues, a milestone and a proposed change.
On plain Kubernetes also set `podSecurityContext.fsGroup=65532`.

```sh
kubectl get secret code-gitea -o jsonpath='{.data.admin-password}' | base64 -d      # user: gitea-admin
```

The password in the Secret is that of the first install. Change it later in Gitea, not here.

## Main options

| Key | Default | Meaning |
|---|---|---|
| `exposure.host` | required | Public name; part of every clone address |
| `ssh.type`, `ssh.host`, `ssh.port` | `ClusterIP`, 22 | `LoadBalancer` or `NodePort`: Git over SSH for people outside. A Route cannot carry it |
| `gitea.publicAccess`, `gitea.registration` | `false` | Open to strangers: public repositories, making an account |
| `auth.type`, `auth.oidc.*` | `local` | `oidc`: sign-in with Keycloak, Entra ID and others |
| `ha.enabled`, `ha.replicas` | `false`, 2 | Several pods; needs a ReadWriteMany volume and a cache |
| `database.mode`, `cache.mode` | `bundled`, `none` | PostgreSQL and Valkey: in the chart or outside |
| `objectStorage.*` | off | Large files, attachments, packages and pictures in an S3 bucket |
| `gitea.smtp.*` | off | E-mail |
| `gitea.config` | `{}` | Any setting of `app.ini` by its section and name |
| `monitoring.*` | off | Metrics, alerts, dashboard |

All options: `values.yaml`, checked by `values.schema.json`.

## Production

```yaml
size: medium
ha: {enabled: true}
exposure: {host: git.example.com}
ssh: {type: LoadBalancer, host: git-ssh.example.com}
persistence: {data: {accessMode: ReadWriteMany, storageClass: shared-files, size: 200Gi}}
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
gitea:
  smtp: {enabled: true, host: smtp.example.com, from: "Code <git@example.com>", existingSecret: git-smtp}
  config:
    webhook: {ALLOWED_HOST_LIST: "external,*.svc"}      # let webhooks reach Jenkins and others inside the cluster
```

- **Sign-in service:** the redirect address to allow there is `https://<host>/user/oauth2/company/callback`, and the token
  must carry the groups.
- **Webhooks** reach only addresses outside the cluster by default, so nobody can use Gitea to look around inside it.
- **Backup:** the volume, the database and the Secret `code-gitea` (or your own), taken together. Without `secret-key` from
  that Secret, stored passwords of mirrors cannot be read any more.
- **Argo CD and other GitOps tools:** set `gitea.existingSecret`. They only render the chart, so generated values would
  change on every sync.
- **Gitea Actions:** `gitea.actions=true` is only the switch. Runners are not part of this chart: they need more rights than
  `restricted-v2` gives. Tekton or Jenkins can build instead, started by a webhook.

## Updates and uninstall

`helm upgrade` to a newer chart. The database is brought up to date before the new version starts. Make a backup first: an
older Gitea cannot read a newer database. With one pod there is a break of some seconds; with several there is none.
`helm uninstall` keeps the volumes and the Secret.

## Tested on

- OpenShift 5.0 (one node), 2026-12-29: the demo and the production form (two pods, PostgreSQL and Valkey outside, S3 bucket from
  Ceph, sign-in with Dex and a certificate authority of its own). Each time: strangers and wrong passwords refused, code and
  large files sent and fetched, SSH answers.
- An update of both pods while a program sent code without pause: 113 pushes, none refused, the longest pause two seconds.
- Not tested: plain Kubernetes, e-mail, more than one node.

## Not in this version

Runners for Gitea Actions, LDAP from the values (set it up in Gitea's administration), search inside code with several pods,
MySQL and MariaDB.
