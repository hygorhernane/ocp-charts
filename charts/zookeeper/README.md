# Apache ZooKeeper

[ZooKeeper](https://zookeeper.apache.org) is a small shared memory for programs that run on several servers. They keep their
settings in it, see who is alive and agree on who leads. Solr, ClickHouse, HBase, NiFi and older versions of Kafka need it. For
OpenShift and Kubernetes. Runs under OpenShift's default `restricted-v2` policy with no extra permissions: any user ID, no
capabilities, read-only root filesystem.

- **Closed.** ZooKeeper itself lets everybody read, change and delete everything. This chart gives every program an account of
  its own, or asks for a certificate, and lets only pods of the same namespace connect.
- **Encrypted between the servers, always,** and each must show the certificate of the installation.
- **An emptied volume never wins.** A server that lost its data has no vote until it has a copy from the others. If all lost
  theirs, they wait for you instead of starting with nothing.
- **Backups while it runs,** to a volume and a bucket, and a job that restores them.
- **Optional:** encryption for clients, metrics, alerts, a Grafana dashboard, a demo.

**Do you need it?** Kafka 4 works without ZooKeeper. For new programs of your own, look at what Kubernetes offers first (Leases,
ConfigMaps). ZooKeeper is for software that asks for it.

## Install

```sh
helm install my-zookeeper zookeeper --repo https://hygorhernane.github.io/ocp-charts --version 0.1.0 --set demo.enabled=true
helm test my-zookeeper
```

On plain Kubernetes also set `podSecurityContext.fsGroup=1001`. Look into it, as the administrator:

```sh
kubectl exec -it my-zookeeper-0 -- bash /scripts/zk.sh ls -R /
kubectl exec -it my-zookeeper-0 -- bash /scripts/zk.sh            # a prompt; "help" shows the commands
```

The demo makes a few entries under `/demo`, as an app with two servers would. To remove it: `deleteall /demo` in the prompt, and
`helm upgrade` with `demo.enabled=false`.

## One server or three

One server is enough to try things, and for programs that may stand still for some seconds. For all else `ha.enabled=true`: three
servers, of which one may be away. **Decide before the first installation.** The chart refuses to change the number later,
because ZooKeeper could lose data on the way. To change it: make a backup, install a second release with the new number, restore
the backup there (see below), and give your programs the new address.

## How programs sign in

```yaml
auth:
  accounts:
    - {name: solr}                                      # the chart makes the Secret my-zookeeper-solr
    - {name: hbase, existingSecret: hbase-zookeeper}    # yours, with the key password
```

A Java program needs the file `jaas.conf` from that Secret and two settings. The second one is needed because ZooKeeper 3.9
counts passwords as too weak for its strict mode (FIPS) and switches them off:

```
-Djava.security.auth.login.config=/etc/zookeeper/jaas.conf -Dzookeeper.fips-mode=false
```

Not every program can do this. **ClickHouse and others that do not speak SASL:** use certificates, or set `auth.enabled=false` and
`networkPolicy.from` to exactly the pods that need it. Without sign-in the network policy is the only lock.

**Certificates instead of passwords:** `auth.enabled=false`, `tls.enabled=true` and `tls.verifyClients=true`. The strict mode
stays on. Every program needs a certificate from the same authority; let cert-manager make them all, with
`privateKey: {encoding: PKCS8}`, because ZooKeeper's Java client reads no other.

**Everybody who is signed in can do everything,** as long as an entry has no rights of its own. Programs set those themselves
(`sasl:solr:cdrwa`); Solr does it when it is told to. The administrator `super` passes all of them.

## Main options

| Key | Default | Meaning |
|---|---|---|
| `size` | `small` | Small: 512 MiB. Medium: 1 GiB. Large: 4 GiB. All entries must fit in memory |
| `ha.enabled`, `ha.replicas` | `false`, 3 | Several servers: 3, 5 or 7 |
| `auth.enabled`, `auth.accounts` | `true`, `client` | Accounts with passwords |
| `auth.existingSecret` | generated | Your own `super-password` |
| `tls.enabled` | `false` | Clients connect encrypted, to port 2281; port 2181 is closed |
| `tls.verifyClients` | `false` | Clients must show a certificate |
| `zookeeper.config` | `{}` | Any other setting of `zoo.cfg` |
| `persistence.data.size` | 5Gi | Volume of each server. ZooKeeper waits for the disk at every change: fast block storage |
| `backup.*`, `objectStorage.*` | off | When, how many are kept, and a copy in a bucket (S3) |
| `networkPolicy.from` | same namespace | Who may connect |
| `monitoring.*` | off | ServiceMonitor, alerts, dashboard |
| `demo.enabled` | `false` | Example entries |

All options: `values.yaml`, checked by `values.schema.json`.

## Production

```yaml
size: medium
ha: {enabled: true}
auth:
  existingSecret: zookeeper-admin
  accounts: [{name: solr, existingSecret: solr-zookeeper}]
tls: {enabled: true}
persistence: {data: {storageClass: fast-block-storage}}
backup: {enabled: true}
objectStorage: {enabled: true, endpoint: https://s3.example.com, bucket: zookeeper, existingSecret: zookeeper-s3}
monitoring:
  serviceMonitor: {enabled: true}
  rules: {enabled: true}
  dashboards: {enabled: true}
```

- **The session timeout of your programs** decides how long they wait when a server goes away. With 15 seconds the longest wait
  in our test was 21 seconds, with 6 seconds it was 3. During an update of all servers a program can lose its session once: it
  must open a new one, as the official client libraries tell it.
- **Give programs all servers by name,** not only the Service: `NOTES` shows the full address. A program then goes on with
  another server by itself.
- **Accounts and certificates** are read at the start. After a change: `kubectl rollout restart statefulset my-zookeeper`. One
  server after the other, each waits until the group works again.
- **A certificate of your own** must be valid for server and client use, and for the names `my-zookeeper`,
  `my-zookeeper.<namespace>.svc` and `*.my-zookeeper-headless.<namespace>.svc`.
- **Argo CD and other GitOps tools:** set `auth.existingSecret`, `tls.existingSecret` and an `existingSecret` for every account.
  They only render the chart, so generated values would change on every sync, and every sync looks like a first
  installation to the chart: set `zookeeper.allowEmptyStart=false` after the first one.
- **Its own administration port** (8080) can hand out all data. It asks for the certificate of the installation and the
  administrator's password, and only the backup job reaches it.

## Restore

The restore job never runs by itself. **It replaces all entries on all servers** by the ones of the backup:

```sh
kubectl create job restore-1 --from=cronjob/my-zookeeper-restore
kubectl logs -f job/restore-1
```

It takes the newest backup, or the one named in `backup.restore`, and changes nothing unless all servers run. Restart the programs
that use ZooKeeper afterwards. For **a new installation from the bucket alone**, set `objectStorage.prefix` to the folder of the old
one (`<namespace>/<name>`). The number of servers may differ, and the passwords may be new; accounts whose entries have rights of
their own must keep their names.

**All servers lost their data:** they log that they have no data and wait. Set `zookeeper.allowEmptyStart=true` with `helm upgrade`:
they start within two minutes, empty. Restore the backup, then set it back to `auto`.

## Tested on

OpenShift 5.0, one node, policy `restricted-v2`, storage of OpenShift Data Foundation:

| What | Result |
|---|---|
| Demo, three servers with encryption, certificates instead of passwords | Ready in one to two minutes. `helm test` checks writing, reading on every server, wrong and missing sign-in, closed ports |
| Other projects | Reach none of its ports |
| Leader deleted, leader killed, and an update of all servers, while a program writes | 7,831 of 7,831 confirmed entries are on every server. Longest wait 2.6, 1.1 and 22.6 s with a session of 6 seconds |
| One server loses its volume | It gets a copy from the others, 24 s |
| All servers lose their volumes | They wait, start empty only when told to, and the restore brings back all entries |
| Backup to a volume and a bucket | Restored into a new installation from the bucket alone, nothing missing |
| Alerts | Seen firing: group down, server missing, numbers missing, backup failed, elections too often |

Not tested: plain Kubernetes, more than one node, programs with millions of entries.
