# Trino

[Trino](https://trino.io) answers SQL questions about data that stays where it is: PostgreSQL, MySQL, SQL Server, data lakes in buckets,
Kafka and many others, also several of them in one question. For OpenShift and Kubernetes. Runs under OpenShift's default
`restricted-v2` policy with no extra permissions: any user ID, no capabilities, read-only root filesystem.

- **Never open.** Trino itself lets everybody in under any name. Here everybody needs a password or your company sign-in (OpenID
  Connect), all traffic is encrypted, also between the nodes, and passwords for databases stay in Secrets.
- **Rights from the start.** Whoever signs in sees nothing until a rule in `access.catalogs` says so. New rules and new passwords count
  after about a minute, without a restart.
- **Workers come and go in an orderly way.** A worker that has to leave takes no new work and finishes what it has. After a crash it is
  used again within half a minute.
- **Large questions** put data on disk, encrypted, before they fail for lack of memory. With a bucket, a question also survives the loss
  of a worker.
- **Optional:** one node for small use, workers that follow the load, metrics, alerts, a dashboard, and a demo.

## Install

```sh
helm install data trino --repo https://hygorhernane.github.io/ocp-charts --version 0.1.0 --set demo.enabled=true
helm test data      # wrong and missing passwords refused, all nodes there, every catalog answers
kubectl get secret data-trino -o jsonpath='{.data.admin-password}' | base64 -d      # user: admin
```

The demo adds the catalog `tpch` with made-up orders. For small use, one node for everything: `--set workers.replicas=0`.

## Connect your data

Each entry of `catalogs` is one place to read from. The names under `properties` are those of
[Trino's connectors](https://trino.io/docs/current/connector.html); a value under `secrets` comes from a Secret:

```yaml
catalogs:
  sales:
    properties:
      connector.name: postgresql
      connection-url: jdbc:postgresql://sales-db:5432/sales
    secrets:
      connection-user: {name: sales-db, key: username}
      connection-password: {name: sales-db, key: password}
access:
  catalogs:
    - {catalog: sales, groups: [analysts], allow: read}      # none | read | write
auth:
  groups: {analysts: [ana, bob]}
```

- A password in clear under `properties` stops the installation with a message.
- For a database with a certificate of your own authority, set `trustedCA.existingConfigMap` and add
  `?sslmode=verify-full&sslfactory=org.postgresql.ssl.DefaultJavaSSLFactory` to PostgreSQL's address.
- A change of the catalogs restarts all nodes, and running questions end.

## Ask

```sh
trino --server https://trino.example.com --user ana --password                    # an account with a password
trino --server https://trino.example.com --external-authentication                # the company sign-in, in the browser
```

Programs use `jdbc:trino://trino.example.com:443/sales?SSL=true`. Inside the cluster the address is `https://data-trino.<namespace>.svc:8443`,
with the certificate `ca.crt` from the Secret `data-trino-tls`.

## Main options

| Key | Default | Meaning |
|---|---|---|
| `size` | `small` | Every node: 2 GiB; `medium` 8, `large` 32. Java's memory and the limits for questions follow it, or follow `*.resources` |
| `workers.replicas` | 2 | 0: one node for everything |
| `workers.autoscaling.*` | off | More workers when the processors are busy |
| `workers.stopMinutes` | 10 | How long a worker that leaves may go on with its work |
| `catalogs` | `{}` | Where the data is |
| `auth.accounts`, `auth.groups` | none | More accounts with a password; groups for the rules |
| `auth.oidc.*` | off | The company sign-in; `adminUsers` names its administrators |
| `access.catalogs`, `access.rules` | none | Who may use what; `rules` for schemas, tables, columns and rows as in Trino's own rights file |
| `spill.*` | on, 10Gi | Disk for large questions, for each node |
| `faultTolerance.*`, `objectStorage.*` | off | Survive the loss of a worker, with a bucket for intermediate results |
| `exposure.*` | none | A public address |
| `tls.existingSecret`, `trustedCA.*` | own | Your own certificate; your authorities |
| `trino.config`, `coordinator.config`, `workers.config` | `{}` | Any setting of `config.properties` by its own name |
| `trino.files`, `trino.envFrom` | none | More files for `/etc/trino`, for example resource groups; variables for them from Secrets |
| `networkPolicy.from` | same namespace | Who may connect to the coordinator |
| `monitoring.*` | off | Metrics, alerts, dashboard |

All options: `values.yaml`, checked by `values.schema.json`.

## Production

A complete example is [`ci/production-values.yaml`](ci/production-values.yaml).

- **One coordinator.** Trino has no second one. When it restarts, all running questions end and people ask again.
- **`faultTolerance`** makes short questions slower, and connectors that do not know it refuse some questions (Trino's documentation has
  the list; PostgreSQL, MySQL, Hive and Iceberg know it). Give the bucket a rule that deletes files
  after some days: a coordinator that is killed leaves its intermediate results there.
- **Your own certificate** (`tls.existingSecret`: `tls.crt`, `tls.key`, `ca.crt`) needs the names `data-trino.<namespace>.svc`,
  `*.data-trino-nodes.<namespace>.svc` and `localhost`. On OpenShift also set `exposure.tls.destinationCA`. A renewed certificate is taken
  over without a restart; a new authority needs one.
- **Company sign-in:** its redirect address is `https://<host>/oauth2/callback`. Nobody becomes `admin` or another account of the chart by
  having its name there. Groups come from `auth.groups`: Trino does not read them from the sign-in.
- **`trino.existingSecret`** needs the keys `admin-password`, `metrics-user` (always `trino-metrics`), `metrics-password`, `stop-password`
  and `internal-secret`. Passwords have 12 characters or more, the internal secret 32 or more.
- **Argo CD and other GitOps tools:** set `trino.existingSecret` and `tls.existingSecret`. They only render the chart, so generated values
  would change on every sync.
- **Small nodes** (2 GiB) are for trying out and light use. The chart keeps back more of their memory than Trino does and writes to the bucket
  in fewer pieces: with Trino's own values, large questions ended Java itself on such a node. Now Trino ends a question that does not fit
  and says so.
- **HTTP/2 between the nodes is off.** With it, the coordinator kept talking to the old address of a killed worker and did not use the new
  pod for more than six minutes.

`helm uninstall` removes everything, also the generated passwords; your data was never here.

## Tested on

OpenShift 5.0, one node, 2026-12-31, always with 2 GiB for each Trino node.

| What | Result |
|---|---|
| One node; a coordinator with two workers | Demo and `helm test` pass; ready in about 20 seconds; 0.6 to 1.6 GiB of memory used for each node |
| Rights | An ordinary account sees no catalog without a rule, only its own questions, cannot end others' questions, stop a worker, read the metrics or act as somebody else; the metrics account cannot ask anything |
| New rules, a new password, a renewed certificate | Used after 60 to 90 seconds without a restart |
| A worker removed, all workers updated, while questions ran | Every answer right |
| A worker killed | The running question fails without `faultTolerance`; the new pod is used 15 to 32 seconds after it is ready |
| The same with `faultTolerance` and a bucket (Ceph) | Right answer, also after both workers were killed one after the other; it took 142 instead of 65 seconds. Without a killed worker, six large questions, two at a time, ran without a restart |
| A question larger than the memory | Fails without `spill`, answered with it, 935 MiB on disk |
| PostgreSQL in another namespace, certificate checked | Read, joined with other data, written by administrators only |
| Company sign-in (Dex) through a Route, in the browser and as programs do it | Rights by name and group; somebody called `admin` or like another account of the chart is refused |
| Your own certificate, workers that follow the load | `helm test` passes; a third worker after 45 seconds of load, gone again after 6 minutes of quiet |
| Other namespaces | Cannot reach any port; the same namespace reaches only the coordinator, encrypted |
| Metrics and alerts | Numbers arrive from every node; all eight alerts were seen firing |

Not tested: plain Kubernetes, more than one node, `medium` and `large`, other connectors than PostgreSQL, `tpch` and `memory`, and
`faultTolerance.policy=query`.
