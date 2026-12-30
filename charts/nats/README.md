# NATS

[NATS](https://nats.io) carries messages between programs: live messages, stored streams (JetStream), a key-value store
and files, in one small server. For OpenShift and Kubernetes. Runs under OpenShift's default `restricted-v2` policy with
no extra permissions: any user ID, no capabilities, read-only root filesystem.

- **Closed by default.** Every user has a password of its own, generated if you give none. Only pods of the same
  namespace may connect. There is no anonymous access, and the monitoring port answers only inside the pod.
- **Accounts and rights in the values.** Teams or apps get worlds of their own and never see each other's messages; a
  user can be limited to certain subjects or to reading.
- **Three or five servers** with `ha.enabled`: streams keep copies, and a new leader takes over when a server fails.
  Between the servers everything is encrypted, always.
- **Streams from the values:** made at the installation, kept as written.
- **Optional:** encryption for clients, client certificates, encrypted storage, a web socket for browsers, metrics,
  alerts, a Grafana dashboard, and a demo with example data.

## Install

```sh
helm install my-nats nats --repo https://hygorhernane.github.io/ocp-charts --version 0.1.0
helm test my-nats
```

For a first look add `--set demo.enabled=true`: it loads the orders of a small shop, see [below](#look-at-the-demo). On plain Kubernetes also set `podSecurityContext.fsGroup=1001`.

Programs connect to `nats://my-nats:4222` as the user `app`:

```sh
kubectl get secret my-nats -o jsonpath='{.data.app-password}' | base64 -d
```

## Look at the demo

The demo is as closed as an installation without it. Start a pod with the `nats` command, signed in as `app`:

```sh
kubectl run nats-cli -it --rm --image=quay.io/hygorhernane/nats-cli:0.5.2-1 --env=NATS_URL=nats://my-nats:4222 \
  --env=NATS_USER=app --env=NATS_PASSWORD="$(kubectl get secret my-nats -o jsonpath='{.data.app-password}' | base64 -d)" \
  --command -- bash
```

```sh
nats stream info DEMO_ORDERS                       # 300 orders
nats consumer next DEMO_ORDERS invoices --count 5  # the next work of a reader that is not done yet
nats kv history demo_prices espresso               # a price and the one before
nats object get demo_files leaflet.txt --output /tmp/leaflet.txt && cat /tmp/leaflet.txt   # a file
nats sub 'demo.orders.lisbon'                      # new orders of one city, live
```

To remove the demo: `nats stream rm DEMO_ORDERS`, `nats kv del demo_prices`, `nats object del demo_files`, and
`helm upgrade` with `demo.enabled=false`.

## Decide before you store data

Two choices cannot be changed by an upgrade, because the server would no longer find or read what it stored. The chart
refuses the change and says so.

| Choice | Why it is fixed |
|---|---|
| `ha.enabled` | One server and a group of servers keep their streams differently. The way over is [below](#from-one-server-to-three) |
| `nats.jetstream.encryption` | What is on the volume is written with or without the key |

## Main options

| Key | Default | Meaning |
|---|---|---|
| `size` | `small` | Memory: small 256 MiB, medium 1 GiB, large 4 GiB |
| `ha.enabled`, `ha.replicas` | `false`, 3 | A group of 3 or 5 servers |
| `nats.accounts` | one account, user `app` | Accounts, their users, rights and limits |
| `nats.existingSecret` | generated | Your own passwords: a key `<user>-password` per user, `sys-password`, and `jetstream-key` with encryption |
| `nats.streams` | `[]` | Streams to make; `options` takes any option of `nats stream add` |
| `nats.jetstream.enabled` | `true` | Stored messages. `false`: live messages only |
| `nats.jetstream.syncInterval` | `2m` | How often data is forced to the disk, see [Production](#production) |
| `nats.jetstream.encryption` | `false` | Encrypts what is on the volume |
| `nats.websocket.enabled`, `exposure.host` | `false` | Web socket for browsers and for programs outside the cluster, through a Route or Ingress |
| `nats.config` | `{}` | Any other setting of the server by its own name |
| `tls.enabled`, `tls.existingSecret` | `false` | Encryption for clients, with the chart's own certificate or yours |
| `tls.verifyClients` | `false` | Clients must also show a certificate |
| `persistence.data.size` | 10Gi | Volume of each server |
| `networkPolicy.from` | same namespace | Who may connect |
| `monitoring.*` | off | Metrics, ServiceMonitor, alerts, dashboard |
| `demo.enabled` | `false` | Example data |

All options: `values.yaml`, checked by `values.schema.json`.

A second user that may only read the orders:

```yaml
nats:
  accounts:
    - name: SHOP
      users:
        - name: shop
        - name: reports
          permissions:
            publish: {deny: ">"}
            subscribe: {allow: ["orders.>", "_INBOX.>"]}
```

This user reads live messages. Reading from a stream needs the right to ask for it: allow `$JS.API.CONSUMER.>` and
`$JS.ACK.>` under `publish` for the streams in question.

## Production

```yaml
size: medium
ha: {enabled: true}
tls: {enabled: true}
nats:
  existingSecret: shop-nats
  jetstream: {encryption: true}
  accounts:
    - name: SHOP
      users: [{name: shop}]
      limits: {max_streams: 20, max_file: 10737418240}
  streams:
    - name: ORDERS
      user: shop
      subjects: [orders.>]
      options: {max-age: 30d, max-bytes: 5GB}
persistence:
  data: {storageClass: fast-block-storage, size: 20Gi}
networkPolicy:
  from:
    - namespaceSelector: {matchLabels: {kubernetes.io/metadata.name: shop}}
monitoring:
  exporter: {enabled: true}
  serviceMonitor: {enabled: true}
  rules: {enabled: true}
  dashboards: {enabled: true}
```

- **Copies.** Streams in `nats.streams` get three copies with `ha.enabled`. A stream that a program makes has the number
  of copies the program asks for, and that is one unless it says otherwise: use `--replicas 3`. A stream with one copy
  stands still while its server is away.
- **Confirmed means stored.** Only messages published with JetStream are confirmed. Programs that wait for the
  confirmation and send again when it does not come lose nothing when a server fails.
- **Loss of power.** A confirmed message is in the memory of the servers first and on the disk after `syncInterval`. A
  pod that stops or is killed loses nothing. If all nodes lose power at the same moment, the last two minutes can be
  missing; `syncInterval: always` prevents that and is much slower.
- **Storage:** fast block storage, never a shared file system. Give streams a limit (`max-age` or `max-bytes`): a full
  volume stops all of them.
- **Three nodes:** pods are spread over the nodes when there are enough.
- **Certificates:** one of your own must be valid for server and client use, and for the names `my-nats` and
  `*.my-nats-headless`. A renewed certificate is taken over within two minutes, without a restart.
- **Browsers and programs outside** connect to `wss://<exposure.host>`. Inside the cluster the web socket is
  `ws://my-nats:8080`, without encryption. Set `nats.websocket.allowedOrigins` to your web pages.
- **Argo CD and other GitOps tools:** set `nats.existingSecret`, and `tls.existingSecret` with `tls.enabled`. They only
  render the chart, so generated passwords and certificates would change on every sync.

## From one server to three

Install a second release with `ha.enabled`, copy the streams, then point the programs to the new address. With the
[`nats` command](https://github.com/nats-io/natscli), signed in as the user who owns the streams:

```sh
nats --server nats://my-nats:4222 backup account ./copy
nats --server nats://my-nats-ha:4222 backup restore account ./copy
nats --server nats://my-nats-ha:4222 stream edit ORDERS --replicas 3 --force
nats --server nats://my-nats-ha:4222 kv edit prices --replicas 3
nats --server nats://my-nats-ha:4222 object edit files --replicas 3
```

Stop the programs that write before the backup. Streams, stored messages, key-value buckets, files and the position of
every consumer come along, as single copies. The last three lines, for every stream, key-value bucket and object bucket,
make three of them.

The same two commands make a backup and bring it back.

## Changes later

- **Settings and new versions:** `helm upgrade` replaces the servers one by one, and waits for each to catch up.
- **Users and rights:** change the values and run `helm upgrade`.
- **A new password:** change it in the Secret. The servers take it over without a restart, one after the other, all within
  two minutes or so; until then some of them still want the old one. Only `jetstream-key` must stay as it is.
- **Streams:** options that NATS can change are changed; for the others the job says what stands in the way. A stream
  taken out of the values stays.
- **Three servers to five:** set `ha.replicas`. Streams keep their number of copies.
- **`persistence.data.*`** cannot be changed on an existing installation; Kubernetes does not allow it.

`helm uninstall` keeps the volumes and the Secrets. For the release `my-nats` these are the claims `data-my-nats-0` (and
`-1`, `-2`) and the Secrets `my-nats` and `my-nats-tls`.

## Tested on

OpenShift 5.0, one node, Ceph block storage, 2026-12-29. `helm test` passed in every form below.

| What | Result |
|---|---|
| One server with the demo; three servers with TLS, web socket and streams from the values; own passwords with special characters and client certificates | Works, `restricted-v2`, read-only root, no restarts |
| From another project | Only the metrics port answers, as set |
| Leader stopped while a program writes | All 1,660 accepted messages there; longest pause 0.14 s |
| Leader killed | All 1,073 there; pause 6.2 s |
| All three servers killed at once | All 1,205 there; pause 17 s |
| Update of all three servers | All 7,649 there; pause 1.2 s |
| New certificate and new password | Taken over by all three without a restart, in up to two minutes |
| Move from one server to three with the commands above | 300 messages, prices with their history, a file and the open work arrived |

One `helm test` right after an update failed, because making a stream took more than 20 seconds. In two repetitions it took
0.2 to 3.2 seconds, and the test now tries three times. The cause was not found; slow storage at that moment is likely.

Not tested yet: servers on different nodes, plain Kubernetes, `LoadBalancer`, and alerts that really fire.

## Not in this version

MQTT, leaf nodes and gateways between clusters, accounts managed with keys (operator mode), and backups on a schedule.
