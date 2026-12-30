# Vector

[Vector](https://vector.dev) as a central collector: programs, servers and devices send their logs to one address. Vector
hides the secrets in them, keeps them on disk while a receiver is away, and forwards them to one or more places. For
OpenShift and Kubernetes. Runs under OpenShift's default `restricted-v2` policy with no extra permissions: any user ID, no
capabilities, read-only root filesystem. The image has no shell.

- **Closed by default.** One input is on, and it asks for a password. Protocols that know no password are off; switched on,
  only pods of the same namespace reach them.
- **Secrets are hidden** before an event is stored or sent on: fields like `password` or `token` at any depth, and
  `password=...` inside texts. Mail addresses and patterns of your own are optional.
- **Nothing is lost** when a receiver is away or a pod is killed: a sender gets its confirmation when the event is on the
  volume, not before.
- **Senders keep their protocol:** JSON by HTTP, Splunk, syslog, OpenTelemetry, Fluent Bit and Fluentd, Datadog agents, Vector.
- **Any output of Vector:** S3, Loki, OpenSearch, Kafka, Splunk, Datadog and about 50 more, several at the same time.
- **Optional:** encryption, client certificates, two or more pods, a public address, metrics, alerts, a Grafana dashboard,
  and a demo with example events.

This chart does not read the logs of the cluster's own pods. On OpenShift the Logging operator does that, and it can
forward them [to this Vector](#with-openshift-logging).

## Install

```sh
helm install my-vector vector --repo https://hygorhernane.github.io/ocp-charts --version 0.1.0 --set demo.enabled=true
helm test my-vector
kubectl logs my-vector-0 --tail=8 -f       # example events of a small shop, their secrets hidden
```

On plain Kubernetes also set `podSecurityContext.fsGroup=1001`. Send an event yourself, from a pod of the same namespace:

```sh
kubectl get secret my-vector-inputs -o jsonpath='{.data.http-password}' | base64 -d
curl -u sender:<password> http://my-vector:8080/ -d '{"message": "hello", "token": "not for everybody"}'
```

Without `outputs` events are printed in the pod's own log. That is for a first look, not for work.

## Inputs

| Option | Port | Who may send |
|---|---|---|
| `inputs.http` (on) | 8080 | User and password. One JSON event or a list of them |
| `inputs.splunk` | 8088 | A token. Splunk's HTTP Event Collector |
| `inputs.syslog` | 6514 | `networkPolicy.from`, or a certificate. By TCP |
| `inputs.otlp` | 4317, 4318 | the same. OpenTelemetry by gRPC and HTTP |
| `inputs.fluent` | 24224 | the same. Fluent Bit and Fluentd, protocol "forward" |
| `inputs.datadog` | 8282 | the same. Datadog agents only: events with other fields than theirs are refused. Vector does not check their key |
| `inputs.vector` | 6000 | the same. Other Vectors |

- **Other namespaces:** name them in `networkPolicy.from`.
- **Senders outside the cluster:** `exposure.type=auto` and `exposure.host` give the inputs `http` and `splunk` a public
  address with HTTPS. For syslog and the others use `service.type=LoadBalancer`; the chart then insists on
  `networkPolicy.from`, because they know no password.
- **Another Vector as the sender:** with `tls.enabled` here, its output needs `tls: {enabled: true, ca_file: ...}`. Without
  `enabled` some outputs ignore the file and refuse the connection.
- **Certificates:** with `tls.enabled` and `tls.verifyClients` every sender must show a certificate of the same authority.

## Outputs

`outputs` takes the settings of any [sink of Vector](https://vector.dev/docs/reference/configuration/sinks/) under a name of
your own. The chart adds the input, the waiting room on the volume and the confirmation. Secrets stay in a Secret: write
`SECRET[outputs.<key>]` and name it in `outputsSecret`.

To Datadog, for a team that does not use the cluster's own monitoring:

```yaml
outputsSecret: log-outputs         # with the key datadog-api-key
outputs:
  datadog:
    type: datadog_logs
    site: datadoghq.eu
    default_api_key: "SECRET[outputs.datadog-api-key]"
```

To Loki, and everything also to a bucket for later:

```yaml
outputs:
  loki:
    type: loki
    endpoint: https://loki.example.com
    labels: {service: "{{ service }}", level: "{{ level }}"}
    encoding: {codec: json}
  archive:
    type: aws_s3
    bucket: logs
    region: eu-west-1
    key_prefix: "day=%F/"
    encoding: {codec: json}
    framing: {method: newline_delimited}
    auth: {access_key_id: "SECRET[outputs.s3-key]", secret_access_key: "SECRET[outputs.s3-secret]"}
```

An output with `inputs` of its own takes only what you name there, for example `[otlp.traces]` or `[otlp.metrics]`, which the
masking does not touch. Without such an output, traces and metrics are thrown away.

## What the masking can and cannot do

`masking.fields` hides the value of a field with that name, in any case and at any depth, also in lists. `masking.inText`
hides `password=abc`, `token: abc` and `Authorization: Bearer abc` inside texts. `helm test` proves it with your settings.

- A field that contains further fields is not hidden as a whole: for `"token": {"id": 1, "value": "abc"}` add `value`.
- A secret without a name next to it cannot be recognised: `the password is abc` stays readable. Add a pattern of your own.
- Masking is a safety net. Programs should not write secrets into their logs in the first place.

`processing.program` changes events with [VRL](https://vector.dev/docs/reference/vrl/) before the masking. When it fails for
an event, that event is sent on unchanged, still with its secrets hidden, and an alert counts it.

## When a receiver is away

Every output has a waiting room of `buffer.maxSizeMiB` on the volume of each pod. While a receiver is away, events wait there,
also through restarts, and are sent when it is back. An event can arrive twice then; it does not get lost.

- **`whenFull: block`:** when the waiting room is full, senders get no confirmation and must wait. One dead output then stops
  the others too: watch the alert `VectorWaitingRoomAlmostFull`, or use `drop_newest` for outputs that may lose events (set
  `buffer` in that output).
- **A sender must wait for the answer** and send again when none comes. HTTP, Splunk, Vector and Datadog do. Syslog has no
  confirmation at all: what is on its way when a pod stops is gone.
- **Scaling down** leaves the volume of the removed pod behind, with the events that still wait there. Scale down when
  nothing waits.

## Main options

| Key | Default | Meaning |
|---|---|---|
| `size` | `small` | Memory: small 256 MiB, medium 1 GiB, large 4 GiB |
| `inputs.*` | only `http` | Where events come in |
| `inputs.existingSecret` | generated | Your own `http-password` and `splunk-token` |
| `outputs`, `outputsSecret` | none | Where events go, and their secrets |
| `masking.*` | on | Which secrets are hidden |
| `processing.program` | none | Your own changes, in VRL |
| `buffer.maxSizeMiB`, `buffer.whenFull` | 1024, `block` | The waiting room of each output |
| `ha.enabled`, `ha.replicas` | `false`, 2 | Several pods |
| `tls.*` | off | Encryption and client certificates |
| `exposure.*` | `none` | A public address for `http` and `splunk` |
| `trustedCA.existingConfigMap` | none | Authorities for the outputs, in the key `ca-bundle.crt`. The list replaces the built-in one: on OpenShift use a ConfigMap with the label `config.openshift.io/inject-trusted-cabundle: "true"`, which holds the public ones too |
| `persistence.data.size` | 5Gi | Volume of each pod |
| `networkPolicy.from` | same namespace | Who may send |
| `monitoring.*` | off | ServiceMonitor, alerts, dashboard |
| `config` | `{}` | Any other setting of Vector |
| `demo.enabled` | `false` | Example events |

All options: `values.yaml`, checked by `values.schema.json`.

## Production

```yaml
size: medium
ha: {enabled: true}
tls: {enabled: true}
inputs:
  existingSecret: log-inputs
  syslog: {enabled: true}
outputsSecret: log-outputs
outputs:
  archive: {type: aws_s3, bucket: logs, region: eu-west-1, encoding: {codec: json}, framing: {method: newline_delimited}}
buffer: {maxSizeMiB: 4096}
persistence: {data: {storageClass: fast-block-storage, size: 10Gi}}
networkPolicy:
  from:
    - namespaceSelector: {matchLabels: {kubernetes.io/metadata.name: shop}}
monitoring:
  serviceMonitor: {enabled: true}
  rules: {enabled: true}
  dashboards: {enabled: true}
```

- **Changed passwords or certificates** are read at the start: `kubectl rollout restart statefulset my-vector`.
- **Argo CD and other GitOps tools:** set `inputs.existingSecret`, and `tls.existingSecret` with `tls.enabled`. They only
  render the chart, so generated values would change on every sync.
- **Look inside:** `kubectl exec my-vector-0 -- vector top` shows every part at work, `vector tap events` the events that
  pass right now. Both answer only inside the pod.

## With OpenShift Logging

The Logging operator reads the logs of all pods. To bring them here, switch on `inputs.http` or `inputs.splunk`, allow the
namespace `openshift-logging` in `networkPolicy.from`, and add an output of the type `http` or `splunk` to the
`ClusterLogForwarder`. **Set an output here first.** Without one this Vector prints every event in its own log, the operator
reads that log, and the same events go round and round.

## Tested on

OpenShift 5.0, one node, policy `restricted-v2`, storage of OpenShift Data Foundation:

| What | Result |
|---|---|
| Demo | Installs in seconds; passwords and card numbers in the example events are readable nowhere |
| Two pods, encryption, all inputs on | `helm test` passes. Events by HTTP, Splunk, syslog, OpenTelemetry, Fluent, Datadog and Vector's own protocol arrive at the receiver, with the secrets hidden |
| Receiver switched off, one pod killed, both killed, an update | 4,975 numbered events sent meanwhile, 4,975 arrived. In an earlier run 5,085 of 5,085 were in the bucket, 286 of them twice: after a hard kill Vector sends the last batch again |
| Senders without a password | Refused (401), inside and through the public address |
| `tls.verifyClients` | Without a certificate nobody is let in |
| Other pods | Only the ports of the inputs are open, and only for the same namespace |
| Memory | 94 MB for each pod, idle |

Not tested: plain Kubernetes, more than one node, a load balancer in front of the TCP inputs, a real Splunk or Datadog
account, very large amounts of events.

## Limits

No UDP syslog, because it loses events without anybody noticing. One user for the HTTP input. The chart does not collect the
logs of the cluster's pods.
