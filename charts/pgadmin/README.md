# pgAdmin

[pgAdmin](https://www.pgadmin.org), the web page for PostgreSQL, for OpenShift and Kubernetes. Runs under OpenShift's default
`restricted-v2` policy with no extra permissions: any user ID, no capabilities, read-only root filesystem, no shell in the image.

- **Prepared servers.** List your databases once; everybody finds them. Each person signs in to them with a database user of
  their own, so the chart holds no database passwords.
- **Company sign-in** (OpenID Connect): groups decide who gets in and who is an administrator.
- **Secure by default.** Generated password, cookies only over HTTPS, passwords of 12 characters or more, no calls home. An
  account is locked after three wrong passwords.
- **Checked certificates** for the databases and the sign-in service, also from your own authority.
- **Optional:** alerts, and a demo with an example database.

## Install

```sh
helm install pgadmin pgadmin --repo https://hygorhernane.github.io/ocp-charts --version 0.1.0 \
  --set exposure.host=pgadmin.apps.example.com
helm test pgadmin
```

For a first look add `--set demo.enabled=true`: a small web shop in PostgreSQL, ready in the list.
On plain Kubernetes also set `podSecurityContext.fsGroup=65532`.

```sh
kubectl get secret pgadmin -o jsonpath='{.data.admin-password}' | base64 -d      # user: admin@example.com
```

The password in the Secret is that of the first install. Change it later in pgAdmin, not here; `helm test` then cannot sign in
any more, and three tries lock the account.

## Main options

| Key | Default | Meaning |
|---|---|---|
| `exposure.host` | required | Public name |
| `servers` | `[]` | The databases everybody finds: `name`, `host`, `database`, `group`, `sslMode` |
| `pgadmin.admin.email` | `admin@example.com` | Administrator of pgAdmin itself |
| `pgadmin.config` | `{}` | Any setting of pgAdmin's `config.py` by its name |
| `auth.type`, `auth.oidc.*` | `local` | `oidc`: sign-in with Keycloak, Entra ID and others |
| `trustedCA.*` | off | Certificate authorities of your own |
| `monitoring.rules.enabled` | `false` | Alerts: down, disk almost full |

All options: `values.yaml`, checked by `values.schema.json`.

## Production

```yaml
exposure: {host: pgadmin.example.com}
pgadmin:
  admin: {email: dba@example.com, existingSecret: pgadmin-keys}      # keys admin-password and encryption-key
servers:
  - {name: Shop, group: Production, host: shop-db.shop.svc, database: shop, sslMode: verify-full}
auth:
  type: oidc
  oidc:
    issuer: https://sso.example.com/realms/main
    existingSecret: pgadmin-oidc                                     # key oidc-client-secret
    adminGroups: [platform]
    allowedGroups: [platform, developers]
trustedCA: {existingConfigMap: company-ca}
monitoring: {rules: {enabled: true}}
```

- **Sign-in service:** the redirect address to allow there is `https://<host>/oauth2/authorize`, and the token must carry the
  groups.
- **`encryption-key`** protects the database passwords that people from the company sign-in save. Keep it: with another key
  they have to enter them again.
- **Databases with a network policy** must let pgAdmin's pods in.
- **One pod, always.** pgAdmin keeps the connections to your databases in its memory. An update is a break of about a minute;
  open queries are lost.
- **A changed list of servers** is loaded anew, and everybody enters their database user once more.
- **Argo CD and other GitOps tools:** set `pgadmin.admin.existingSecret`. They only render the chart, so generated values would
  change on every sync.
- **Backup:** the volume and the Secret, together.

`helm uninstall` keeps the volume and the Secret.

## Tested on

- OpenShift 5.0 (one node), 2026-12-29: the demo, from installation to a connection to the example database; a restart and a
  longer list of servers, with accounts and settings still there; sign-in with Dex, where another group stays out; a database
  with a checked certificate, refused under a name that is not in it.
- Not tested: plain Kubernetes, other sign-in services than Dex.

## Not in this version

LDAP and Kerberos sign-in from the values (possible with `pgadmin.config`), pgAdmin's own data in PostgreSQL instead of the volume.
