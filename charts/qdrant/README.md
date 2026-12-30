# Qdrant

[Qdrant](https://qdrant.tech) finds things that are alike: texts with the same meaning, similar pictures, products that go
together. AI assistants use it as their memory. An AI model turns every text into a list of numbers, a vector; Qdrant stores
the vectors and finds the nearest ones. For OpenShift and Kubernetes. Runs under OpenShift's default `restricted-v2` policy
with no extra permissions: any user ID, no capabilities, read-only root filesystem. The image has no shell.

- **Never open.** Qdrant itself starts without any key. This chart always sets two, one for everything and one for reading,
  and lets only pods of the same namespace connect.
- **Rights for every program:** tokens limited to certain collections. A token that forgets to name its rights has none.
- **Three or more servers** with `ha.enabled`, at the start or later. Between the servers everything is encrypted, always.
- **Backups** of every collection by a schedule, to a volume or a bucket.
- **Does not fetch files from other addresses.** Qdrant can load backups from any address it is told, also internal ones;
  that is off until you want it.
- **Optional:** encryption for clients, a log of who did what, a public address, metrics, alerts, a Grafana dashboard, a demo.

## Install

```sh
helm install my-qdrant qdrant --repo https://hygorhernane.github.io/ocp-charts --version 0.1.0 --set demo.enabled=true
helm test my-qdrant
```

On plain Kubernetes also set `podSecurityContext.fsGroup=1001`. The key, and the web page:

```sh
kubectl get secret my-qdrant -o jsonpath='{.data.api-key}' | base64 -d
kubectl port-forward svc/my-qdrant 6333        # http://localhost:6333/dashboard asks for the key
```

## Look at the demo

The demo is as closed as an installation without it. The collection `demo_coffees` holds twelve coffees. The taste of each is
four numbers: sweet, bitter, fruity, strong. Real vectors come from an AI model and have hundreds, but the search is the same.
Ask for something sweet and a little fruity for less than 12 euros:

```sh
curl -s localhost:6333/collections/demo_coffees/points/query -H "api-key: <key>" -H 'Content-Type: application/json' \
  -d '{"query": [0.8, 0.2, 0.5, 0.3], "limit": 2, "with_payload": ["name", "price"],
       "filter": {"must": [{"key": "price", "range": {"lt": 12}}]}}'
```

To remove the demo: delete the collection on the web page, and `helm upgrade` with `demo.enabled=false`.

## Keys and tokens

| Who | Signs in with |
|---|---|
| An administrator | `api-key` |
| A program that only searches | `read-only-api-key`: reads all collections |
| A program with a collection of its own | A token, made on the web page under "Access Tokens", or by any JWT library: signed with the `api-key` (HS256) |

```json
{"exp": 1830000000, "access": [{"collection": "shop_products", "access": "rw"}]}
```

`r` reads, `rw` also writes. Give tokens an end (`exp`): a single token cannot be taken back, only all of them, with a new
`api-key`.

**A new key without a break:** put the new key into the Secret as `alt-api-key` and restart (`kubectl rollout restart
statefulset my-qdrant`): both work. Change the programs. Then make the new one `api-key`, remove `alt-api-key` and restart again.

## Who did what

With `qdrant.audit.enabled` every request is written down: when, what, from which address, with which kind of key or token, and
whether it was allowed. Not the contents. Only the `api-key` may read it, and one question covers all servers:

```sh
curl -X POST https://<address>/audit/logs -H "api-key: <key>" -H 'Content-Type: application/json' \
  -d '{"limit": 20, "filters": {"method": "delete_collection"}}'
```

The log is on the storage volume, about 200 bytes for each request, and is kept for `keepDays` days. Plan room for it: a million
requests a day are 200 MB a day.

## Main options

| Key | Default | Meaning |
|---|---|---|
| `size` | `small` | Small: 2 processors, 1 GiB. Medium: 4 and 4 GiB. Large: 8 and 16 GiB |
| `ha.enabled`, `ha.replicas`, `ha.copies` | `false`, 3, 2 | Several servers, and how many of them keep each part of a new collection |
| `qdrant.existingSecret` | generated | Your own `api-key` and `read-only-api-key` |
| `qdrant.tokens` | `true` | Tokens with limited rights |
| `qdrant.recoverFromUrl` | `false` | Load backups from any address |
| `qdrant.audit.enabled` | `false` | A log of who did what, on the storage volume |
| `qdrant.config` | `{}` | Any other setting of Qdrant by its own name |
| `tls.*` | off | Encryption for clients, with the chart's own certificate or yours |
| `persistence.data.size` | 10Gi | Volume of each server. Fast block storage, never a shared file system |
| `snapshots.*`, `backup.*` | a volume, no schedule | Where backups go, and when |
| `exposure.*` | `none` | A public address for the API and the web page |
| `networkPolicy.from` | same namespace | Who may connect |
| `monitoring.*` | off | ServiceMonitor, alerts, dashboard |
| `demo.enabled` | `false` | Example data |

All options: `values.yaml`, checked by `values.schema.json`.

**Memory:** plan about 6 KB for each vector of 1,024 numbers, for each copy: a million of them is 6 GB. A collection can keep
its vectors on the disk instead (`"on_disk": true` when it is made). If you set `resources` yourself, keep a processor limit:
Qdrant starts a worker for every processor it may use, and without a limit that is every processor of the node.

## Production

```yaml
size: large
ha: {enabled: true, copies: 2}
tls: {enabled: true}
qdrant:
  existingSecret: qdrant-keys
  audit: {enabled: true}
persistence: {data: {storageClass: fast-block-storage, size: 50Gi}}
snapshots:
  volume: {size: 50Gi}
  s3: {enabled: true, endpoint: https://s3.example.com, bucket: qdrant, existingSecret: qdrant-s3}
backup: {enabled: true}
networkPolicy:
  from:
    - namespaceSelector: {matchLabels: {kubernetes.io/metadata.name: assistant}}
monitoring:
  serviceMonitor: {enabled: true}
  rules: {enabled: true}
  dashboards: {enabled: true}
```

- **Copies.** A collection has as many copies as its maker asks for (`replication_factor`), otherwise `ha.copies`. With one
  copy, a part of it is away while its server is away.
- **Certificates** are read at the start. After a change: `kubectl rollout restart statefulset my-qdrant`. One of your own
  must be valid for server and client use, and for the names `my-qdrant`, `my-qdrant.<namespace>.svc` and
  `*.my-qdrant-headless.<namespace>.svc`.
- **Argo CD and other GitOps tools:** set `qdrant.existingSecret` and `tls.existingSecret`. They only render the chart, so
  generated keys and certificates would change on every sync.
- **gRPC** (port 6334) answers inside the cluster. The public address is for REST and the web page.
- **Updates** replace one server after the other. Go from one minor version to the next, do not skip any.

## From one server to three

`helm upgrade` with `ha.enabled=true`. New collections get their copies by themselves. Collections from before keep one; add
a copy for each of their parts, on the web page under the collection's "Cluster", or:

```sh
curl -X POST https://<address>/collections/<name>/cluster -H "api-key: <key>" -H 'Content-Type: application/json' \
  -d '{"replicate_shard": {"shard_id": 0, "from_peer_id": <has it>, "to_peer_id": <shall have it>}}'
```

`GET /cluster` shows the numbers of the servers, `GET /collections/<name>/cluster` who has which part.

### Fewer servers

The chart refuses it, because the data on a server that goes away would be gone. Move its parts to the others
(`move_shard`, the same way as above), take it out of the group (`DELETE /cluster/peer/<number>`), and tell the chart:

```sh
kubectl annotate statefulset my-qdrant qdrant/may-shrink-to=3
```

## Restore

A backup has one file for each server: `<collection>-<number of the server>-<date>.snapshot`. In a bucket they are under
`<namespace>/<name>/qdrant/snapshots/<collection>/`, on a volume under `/qdrant/snapshots/<collection>/`. Qdrant's own API lists
and downloads them too, as long as the collection exists.

**Give every server every file of the same backup.** After a loss, the parts of a collection may be placed on other servers than
before, and a server takes only its own parts out of a file. In our test, giving each server only its own file brought two of three
servers back with a third of the points missing, and every answer still said "ok".

```sh
aws s3 cp --recursive s3://qdrant/shop/my-qdrant/qdrant/snapshots/products/ . --exclude '*' --include '*-2027-01-31-*.snapshot'
for i in 0 1 2; do
  kubectl port-forward my-qdrant-$i 6333 & sleep 3
  for f in products-*.snapshot; do
    curl -X POST "http://localhost:6333/collections/products/snapshots/upload?priority=snapshot" -H "api-key: <key>" -F "snapshot=@$f"
  done
  kill %%
done
```

With `tls.enabled` it is `https://`, and `curl` needs `--cacert ca.crt`. Afterwards count the points on every server
(`POST /collections/products/points/count` with `{"exact": true}`), and look at `GET /collections/products/cluster`: all parts
must be `Active`. What was written after the backup is not in it.

## Tested on

OpenShift 5.0, one node, policy `restricted-v2`, storage of OpenShift Data Foundation:

| What | Result |
|---|---|
| Demo, one server | Ready in seconds. `helm test`: keys, read-only key, limited tokens and expired tokens are all kept apart |
| Other pods | Only the ports for clients are open, only for the same namespace. The port between the servers is closed for clients |
| From one server to three | The demo stays, new collections get two copies, a second copy for the old one added by the API |
| Three servers, encryption, audit log, public address | `helm test` passes; without a key 401 |
| A server stopped, killed, all three killed, and an update, while a program writes | 16,716 confirmed points, all on all three servers. A stopped or killed server: longest wait 5 s. All three killed at once: writing again after 5 s |
| Backup to a bucket, collection deleted, restored | 16,716 of 16,716 points on every server |
| Memory | 60 to 220 MB for each server with little data |

The storage of our test server is slow and at times stood still: in those minutes an average write to the disk took up to 6.7
seconds, and writes to Qdrant waited up to 107 seconds. Give Qdrant fast storage. **Making a collection** takes longest, because
it makes many small files: on slow storage ask with `?timeout=120`, or it gives up after 10 seconds.

Not tested: plain Kubernetes, more than one node, millions of vectors, taking servers away.
