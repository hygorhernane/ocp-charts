# ClickHouse

[ClickHouse](https://clickhouse.com/docs) is a database for analytics: logs, measurements, clicks, sales. It stores each column by
itself, and answers questions about billions of rows in seconds, in SQL. For OpenShift and Kubernetes. Runs under OpenShift's default
`restricted-v2` policy with no extra permissions: any user ID, no capabilities, read-only root filesystem.

- **One server, or a cluster.** Copies of every row on several servers, and shards for more rows than one server can hold. ClickHouse
  Keeper, which keeps them in step, comes along; no ZooKeeper is needed.
- **Closed.** There is no user `default`, and nobody gets in without a password. Each program has an account that sees only its own
  databases. Only pods of the same namespace may connect.
- **Encrypted between the servers, always.** Also towards programs with `tls.enabled`.
- **A lost disk repairs itself.** The server finds out that its volume is empty, and gets everything back from the other copy.
- **Optional:** backups to a bucket by ClickHouse itself, a public address, metrics, alerts, a Grafana dashboard, a demo.

## Install

```sh
helm install my-clickhouse clickhouse --repo https://hygorhernane.github.io/ocp-charts --version 0.1.0 --set demo.enabled=true
helm test my-clickhouse
```

On plain Kubernetes also set `podSecurityContext.fsGroup=1001`.

The demo is a table with a million made-up page views. Look at it on ClickHouse's own page for SQL, as the user `admin`:

```sh
kubectl get secret my-clickhouse -o jsonpath='{.data.admin-password}' | base64 -d; echo
kubectl port-forward svc/my-clickhouse 8123      # then open http://localhost:8123/play
```

```sql
SELECT * FROM demo.top_pages
```

## Accounts and databases

```yaml
clickhouse:
  databases: [shop, logs]
auth:
  accounts:
    - {name: loader, write: [shop, logs]}      # reads and writes, makes and drops tables
    - {name: grafana, read: [shop]}
```

The chart makes the databases when a server starts, and a Secret `my-clickhouse-<name>` with `username` and `password` for each account.
With `existingSecret` you bring your own (key `password`). After changing a password in a Secret, restart the servers:
`kubectl rollout restart statefulset -l app.kubernetes.io/instance=my-clickhouse`.

`admin` can also make users with SQL. In a cluster they are the same on all servers. They are not in the backups.

## One server or a cluster

**Decide before the first installation.** Both store their tables differently, and the chart refuses to change one into the other. To
move, install the other form next to it and copy each table: `INSERT INTO shop.sales SELECT * FROM remote('old:9000', shop.sales, 'admin', '...')`.

| | Set | Gives |
|---|---|---|
| One server | nothing | Simple. While it restarts, about a quarter of a minute, nobody can read or write |
| Copies | `ha.enabled=true` | Every row on `ha.replicas` servers. One may fail without anybody noticing much |
| Shards | `shards=2` or more | The rows are spread, for more data or more speed. Each shard can have copies too |

In a cluster, make a table once. It appears on all servers, and **the engine must be a Replicated one**, or else each server would have
other rows. With one shard ClickHouse refuses other engines; with several it cannot, but `helm test` finds them:

```sql
CREATE TABLE shop.sales (time DateTime, article String, price Decimal(10,2)) ENGINE = ReplicatedMergeTree ORDER BY (article, time);
```

With shards, programs read and write through a second table that covers all of them:

```sql
CREATE TABLE shop.sales_all AS shop.sales ENGINE = Distributed(default, shop, sales, cityHash64(article));
```

- **A written row is on one server first,** and on the others a moment later. If a program must read it at once anywhere, or must not
  lose it with a disk, use three copies and `clickhouse.profile: {insert_quorum: auto, select_sequential_consistency: 1, insert_quorum_parallel: 0}`.
- **Try a failed write again with the same rows.** In a cluster, ClickHouse recognises a block that it already has, and stores it once.
  If two blocks are the same on purpose, write them with `SETTINGS insert_deduplicate = 0`.
- More copies: raise `ha.replicas`; the new server fetches everything. More shards: raise `shards`; old rows stay where they are.
- **When ClickHouse Keeper is away,** the servers go on reading, but nothing can be written, and a server that starts waits for it.

## Many small writes

ClickHouse wants many rows at once: thousands, not one. This version helps: it collects small writes for up to 0.2 seconds, stores them
together, and only then confirms them. When that is not enough, the alert `ClickHouseWritesSlowed` tells.

## Main options

| Option | Default | |
|---|---|---|
| `size`, `resources` | `small` | 2, 8 or 32 GiB of memory at most. A query may need as much as it reads columns |
| `clickhouse.logDays` | `14` | How long ClickHouse keeps its own logs, such as `system.query_log` |
| `clickhouse.config`, `clickhouse.profile` | | Any other setting of the server, and of all queries |
| `tls.enabled` | `false` | Programs connect with HTTPS on 8443 or the native protocol on 9440; the open ports are closed |
| `exposure.type`, `exposure.host` | `none` | A public address for HTTP |
| `networkPolicy.from` | same namespace | Who else may connect |
| `trustedCA.existingConfigMap` | | The authority of your bucket, if it is your own |

## Production

```yaml
size: medium
ha: {enabled: true}
tls: {enabled: true}
persistence: {data: {size: 500Gi}}
backup: {enabled: true}
objectStorage: {enabled: true, endpoint: https://s3.example.com, bucket: clickhouse, existingSecret: clickhouse-s3}
exposure: {type: auto, host: clickhouse.example.com}
monitoring: {serviceMonitor: {enabled: true}, rules: {enabled: true}, dashboards: {enabled: true}}
```

- **A certificate of your own** (`tls.existingSecret`) must be valid for server and client use, and for these names: `my-clickhouse`,
  `my-clickhouse.<namespace>.svc`, and with a star in front `my-clickhouse-pods.<namespace>.svc`, `my-clickhouse-keeper.<namespace>.svc`
  and the same two with `.cluster.local` at the end. In a running cluster, changing to another authority needs a moment without any
  server: the old ones do not trust the new ones.
- **Another cluster domain than `cluster.local`:** add the two names with a star and your domain to `tls.extraHosts`.
- **Argo CD and other tools that only render the chart:** set `auth.existingSecret` and an `existingSecret` for every account, and for
  a cluster `tls.existingSecret`. The Secret `my-clickhouse-cluster` is generated in any case: exclude it from the comparison.
- **Dictionaries** that read from this ClickHouse must name a user: `SOURCE(CLICKHOUSE(USER 'app' PASSWORD '...' ...))`.

## Backup and restore

ClickHouse writes the databases of `clickhouse.databases` into the bucket while it works, each backup complete. The restore job never runs by
itself, and **changes nothing when a table with the databases' names has rows**:

```sh
kubectl create job restore-1 --from=cronjob/my-clickhouse-restore
kubectl logs -f job/restore-1
```

It takes the newest backup, or the one named in `backup.restore`. For **a new installation from the bucket alone**, set
`objectStorage.prefix` to the folder of the old one (`<namespace>/<name>`). The number of copies may differ; the number of shards must be
the same. A backup of a cluster is for a cluster, one of a single server for a single server.

**All copies of a shard lost their volumes:** the servers say so and wait. Uninstall, delete the volumes that are left
(`kubectl delete pvc -l app.kubernetes.io/instance=my-clickhouse`), install again and restore.

## Tested on

OpenShift 5.0, one node, policy `restricted-v2`, storage of OpenShift Data Foundation:

| What | Result |
|---|---|
| Demo | A million page views in one server. After a restart of 16 s all of them are there |
| Two copies, encrypted, three Keepers | `helm test`: 10 checks of accounts, rights, copies and encryption. Through the public address only with a password |
| Two shards | A million rows, split 500,238 to 499,762, with the demo in 29 s. An account without admin rights makes and fills its own tables over both |
| A server deleted, then killed, while a program writes | 33,200 rows, none lost, none twice. Longest wait 0.9 and 20.4 s |
| The leader of the Keepers killed; all pods updated; all certificates changed | None lost, none twice. Longest wait 4.3 to 10.7 s, 20.6 s and 8.1 s |
| One server loses its volume | It says so, and fetches all 91,900 rows from the other |
| One Keeper loses its volume | No write failed |
| Both copies lose their volumes | They wait and say so. After the steps under "Backup and restore" all 149,600 rows are back |
| A certificate of another authority | Works between the servers, for programs and through the router, after all pods started anew together |
| All Keepers away | Reading works, writing is refused, a starting server waits. Afterwards everything goes on |
| Backup | A cluster restored into a new installation from the bucket alone: all 149,600 rows on both copies. One server: 3,000,000 rows with the same checksum. A second restore over existing rows is refused |
| Other projects | Reach none of its ports. The same project reaches only the two for programs |
| Alerts | Seen firing: down, server missing, Keeper missing, read only, numbers missing, writes slowed, queries fail, backup failed |

The waits after losing a Keeper or in an update depend on your storage: ours is slow. Not tested: plain Kubernetes, more than one node, an
Ingress controller, shards with copies, more than a few million rows.
