# Valkey

[Valkey](https://valkey.io), the open-source Redis: cache, queues, sessions and fast data in memory, for OpenShift and
Kubernetes. Apps and libraries made for Redis work without a change. Runs under OpenShift's default `restricted-v2`
policy with no extra permissions: any user ID, no capabilities, read-only root filesystem.

- **One address, always the right server.** With `ha.enabled` there are a primary and two replicas. Sentinel replaces
  a primary that fails, and the Service follows. Apps need no Sentinel support.
- **Nothing lost in planned work.** For updates and node maintenance the primary hands over first: it stops taking
  writes, waits until the replica has all of them, and only then changes roles.
- **Closed by default.** The password is generated, only pods of the same namespace may connect, and one option
  encrypts everything, also between the servers.
- **Optional:** metrics, alerts, a Grafana dashboard, and a demo with example data.

## Install

```sh
helm install my-valkey valkey --repo https://hygorhernane.github.io/ocp-charts --version 0.1.0
helm test my-valkey
```

For a first look add `--set demo.enabled=true`: it loads a small shop, and the notes after the install say what to try.
On plain Kubernetes also set `podSecurityContext.fsGroup=1001`.

Apps connect to `my-valkey:6379` with the password:

```sh
kubectl get secret my-valkey -o jsonpath='{.data.valkey-password}' | base64 -d
```

## Main options

| Key | Default | Meaning |
|---|---|---|
| `size` | `small` | Data in memory: small 160 MB, medium 700 MB, large 3 GB |
| `valkey.maxMemory`, `valkey.maxMemoryPolicy` | from `size`, `noeviction` | What happens when memory is full: `noeviction` refuses writes, `allkeys-lru` removes what was not used for longest |
| `valkey.config` | `{}` | Any setting of `valkey.conf` by its own name |
| `valkey.existingSecret`, `valkey.existingSecretKey` | generated | Your own password |
| `ha.enabled`, `ha.replicas` | `false`, 3 | Primary and replicas with automatic takeover: 3, 5 or 7 pods |
| `ha.downAfterSeconds` | 10 | How long the primary may be silent before it is replaced |
| `tls.enabled`, `tls.existingSecret` | `false` | Encryption, with the chart's own certificate or yours |
| `persistence.data.enabled`, `.size` | `true`, 5Gi | Every write goes to disk within a second. `false`: a pure cache |
| `networkPolicy.from` | same namespace | Who may connect |
| `service.type` | `ClusterIP` | `LoadBalancer` to reach it from outside the cluster; then switch `tls` on |
| `monitoring.*` | off | Metrics, ServiceMonitor, alerts, dashboard |
| `demo.enabled` | `false` | Example data |

All options: `values.yaml`, checked by `values.schema.json`.

## Production

```yaml
size: medium
ha: {enabled: true}
tls: {enabled: true}
persistence:
  data: {storageClass: fast-block-storage, size: 20Gi}
valkey: {existingSecret: shop-valkey}          # key valkey-password
networkPolicy:
  from:
    - namespaceSelector: {matchLabels: {kubernetes.io/metadata.name: shop}}
monitoring:
  exporter: {enabled: true}
  serviceMonitor: {enabled: true}
  rules: {enabled: true}
  dashboards: {enabled: true}
```

- **What a takeover means for apps.** Open connections break and libraries connect again; writes fail until then. A
  planned handover took 2 to 4 seconds in our tests; a crash takes `ha.downAfterSeconds` plus a few seconds. The same
  holds when a killed primary is back before the takeover: replicas give up its dead connection after that time.
- **After a crash,** writes of the last moment can be missing: replicas get them a little later than the primary. Apps
  that cannot accept this use the command `WAIT`.
- **Read only:** `my-valkey-replicas:6379` spreads reads over the replicas. Apps with Sentinel support can use
  `my-valkey-sentinel:26379`; the primary's name there is `primary`.
- **Storage:** fast block storage. When it hangs for longer than `ha.downAfterSeconds`, the primary is replaced
  although it is healthy.
- **Three nodes:** pods are spread over the nodes when there are enough.
- **Permissions:** with `ha.enabled` the pods may change their own labels, by name, and nothing else.
- **Argo CD and other GitOps tools:** set `valkey.existingSecret`, and `tls.existingSecret` with `tls.enabled`. They
  only render the chart, so generated passwords and certificates would change on every sync.

## From Redis to this chart

Apps keep their settings; only the address changes. To keep the password of Bitnami's Redis chart, name its Secret:

```yaml
valkey: {existingSecret: my-redis, existingSecretKey: redis-password}
```

Data can be copied while the old server runs: make the new server a replica of the old one with `REPLICAOF`, wait until
`INFO replication` shows `master_link_status:up`, then stop the apps, run `REPLICAOF NO ONE` and start them with the new
address. That works with Redis up to 7.2; later versions write files that Valkey does not read. This chart's tests do not
cover the copy.

## Changes later

- **One server to three:** set `ha.enabled` and run `helm upgrade`; the data stays.
- **Settings and new versions:** `helm upgrade` replaces the pods one by one, replicas first.
- **A new password:** change the Secret and delete all pods together; a few seconds without service.
- **`persistence.data.*`** cannot be changed on an existing installation; Kubernetes does not allow it.

`helm uninstall` keeps the volumes and the Secret with the password. For the release `my-valkey` these are the claims
`data-my-valkey-0` (and `-1`, `-2`) and the Secrets `my-valkey` and `my-valkey-tls`.

## Tested on

OpenShift 5.0 (one node, Ceph block storage), Valkey 9.2.2, December 2026. Besides `helm test`:

| Test | Result |
|---|---|
| Demo, metrics, restart, then one server to three | Data kept |
| Connection from another namespace | Blocked |
| Primary stopped as in node maintenance, while an app writes | 341 of 341 accepted writes kept, longest pause 3.7 s |
| Primary killed, while an app writes | 273 of 273 kept, longest pause 13.9 s |
| All pods replaced by an update, while an app writes | 893 of 893 kept, longest pause 2.3 s |
| All three pods killed at once | Data kept, same primary |
| Existing Secret with special characters; pure cache | Work |

Not tested yet: several nodes, plain Kubernetes, `LoadBalancer`.

## Not in this version

Valkey Cluster (data divided over several primaries), users with different rights (ACL) from the values, extension
modules, backup objects, and new certificates without a restart.
