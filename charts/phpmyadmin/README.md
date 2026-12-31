# phpMyAdmin

[phpMyAdmin](https://www.phpmyadmin.net), the web page for MySQL and MariaDB, for OpenShift and Kubernetes. Runs under
OpenShift's default `restricted-v2` policy with no extra permissions: any user ID, no capabilities, read-only root filesystem.

- **Prepared servers.** List your databases once; everybody finds them. People sign in with a database user of their own, so
  the chart holds no passwords of your databases.
- **Secure by default.** Root stays out, cookies only over HTTPS, no calls home. Sign-ins are limited to 12 a minute for each
  visitor's address, and only the sign-in page accepts them.
- **Checked certificates** for the databases, also from your own authority.
- **Several pods**, which share who is signed in, so an update does not interrupt anybody.
- **Optional:** saved queries and settings, own networks only, numbers for Prometheus, alerts, a dashboard, and a demo with an
  example shop.

## Install

```sh
helm install phpmyadmin phpmyadmin --repo https://hygorhernane.github.io/ocp-charts --version 0.1.0 \
  --set exposure.host=phpmyadmin.apps.example.com \
  --set servers[0].name=Shop,servers[0].host=shop-db.shop.svc
helm test phpmyadmin
```

For a first look use `--set demo.enabled=true` instead of the servers: a MariaDB with a small shop. The notes after the
installation say how to sign in. On plain Kubernetes also set `podSecurityContext.fsGroup=65532`.

## Main options

| Key | Default | Meaning |
|---|---|---|
| `exposure.host` | required | Public name |
| `servers` | `[]` | The databases everybody finds: `name`, `host`, `port`, `sslMode`, `databases` |
| `servers[].sslMode` | `disable` | `require`: encrypted; `verify-full`: encrypted, and certificate and name are checked |
| `phpmyadmin.allowRoot` | `false` | May people sign in as root? |
| `phpmyadmin.allowedNetworks` | `[]` | Visitors from these addresses only |
| `phpmyadmin.anyServerPattern` | off | People may type another server, if its name matches |
| `phpmyadmin.sessionMinutes` | `30` | Signed out after so long without a click |
| `phpmyadmin.config` | `{}` | Any setting of phpMyAdmin by its name |
| `ha.enabled`, `ha.replicas` | `false`, `2` | Several pods, with a Valkey for who is signed in |
| `database.mode` | `none` | Where saved queries and settings are kept: `none`, `bundled` or `external` |
| `php.uploadMaxSize` | `64M` | Largest file to import |
| `trustedCA.*` | off | Certificate authorities of your own |
| `monitoring.*` | off | Numbers, alerts, a Grafana dashboard |

All options: `values.yaml`, checked by `values.schema.json`.

## Production

```yaml
size: medium
exposure: {host: phpmyadmin.example.com}
ha: {enabled: true}
servers:
  - {name: Shop, host: shop-db.shop.svc, sslMode: verify-full}
  - {name: Library, host: library-db.library.svc, sslMode: verify-full, databases: [library]}
phpmyadmin:
  allowedNetworks: [10.20.0.0/16]
  existingSecret: phpmyadmin-keys      # encryption-key (32 characters), db-password, db-root-password, cache-password
database: {mode: bundled}
trustedCA: {existingConfigMap: company-ca}
monitoring: {exporter: {enabled: true}, serviceMonitor: {enabled: true}, rules: {enabled: true}}
```

- **Rights** come from the database user alone. `servers[].databases` only shortens the list; it protects nothing.
- **Databases with a network policy** must let phpMyAdmin's pods in.
- **When people have to sign in again:** after a restart of the only pod (without `ha`), after a restart of Valkey, and when
  the database server refuses or drops one of their connections. That last one is phpMyAdmin's own rule.
- **Without the storage for saved queries** everything else works. Pods that start in that time do so without saved queries,
  and find them again at their next start.
- **Saved queries belong to the server's `name`** in the list. With another name they are not shown.
- **Argo CD and other GitOps tools:** set `phpmyadmin.existingSecret`. They only render the chart, so generated values would
  change on every sync.

### Backup of the saved queries

```sh
kubectl exec phpmyadmin-db-0 -- bash -c \
  'mariadb-dump -S /run/mariadb/mariadb.sock -uroot -p"$(cat /secrets/db-root-password)" phpmyadmin' > saved.sql
kubectl exec -i phpmyadmin-db-0 -- bash -c \
  'mariadb -S /run/mariadb/mariadb.sock -uroot -p"$(cat /secrets/db-root-password)" phpmyadmin' < saved.sql
```

`helm uninstall` keeps the volume and the generated Secrets.

## Tested on

OpenShift 5.0 (one node), 2026-12-30:

- **The demo and the production form** with two pods, `helm test` in both.
- **An update while somebody works:** in four of five runs, none of 257 to 321 queries was lost. In the first run the person was
  signed out, probably after one refused connection to the database; it did not happen again. A pod killed at once: in two of
  four runs the query under way got no answer.
- **Certificates:** a checked certificate is accepted; a wrong name and an unknown authority are refused.
- **Sign-in:** of 14 wrong passwords in a row, 9 got through to the database and the others were turned away. Root, invented
  addresses and ways around the sign-in page do not help.
- **An import** of 42 MB in 8 seconds, all 42,000 rows right.
- **Saved queries** after a restart of their database, after a copy and its return, and in a database outside.
- **An alert** when the storage for saved queries was away, and the numbers in Prometheus.
- **Closed ports:** from other projects only the page and the numbers can be reached.

Not tested: plain Kubernetes, MySQL (only MariaDB), more than two pods, the Grafana dashboard in Grafana.

## Not in this version

Company sign-in (phpMyAdmin has no OpenID Connect of its own; put a proxy with sign-in in front), an encrypted connection to a
Valkey outside, automatic scaling.
