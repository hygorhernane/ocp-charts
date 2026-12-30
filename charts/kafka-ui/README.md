# Kafka UI (Kafbat UI)

[Kafbat UI](https://ui.docs.kafbat.io), a web page for Apache Kafka: clusters, topics, messages, readers, schemas and Kafka Connect, for
OpenShift and Kubernetes. Runs under OpenShift's default `restricted-v2` policy with no extra permissions: any user ID, no
capabilities, read-only root filesystem.

- **Never open.** Upstream starts without any sign-in. Here there is always one: an account with a generated password, your company's
  sign-in (OpenID Connect), or a directory (LDAP).
- **Read-only unless you say otherwise.** For each cluster you decide with `readOnly: false` whether topics and messages may be changed.
- **Roles by group.** One group administrates, another only looks. Who is in no group sees nothing.
- **Made for Strimzi and Streams for Apache Kafka.** Name the Secrets that the operator makes, for its authority, users with a password
  and users with a certificate. No copying.
- **Hidden fields.** Card numbers and the like can be masked before anybody sees them.
- **Every change is in the log**, with the name of the person.
- **Optional:** metrics, alerts, a dashboard, and a demo with a Kafka of its own.

## Install

For a first look, with a small Kafka and the orders of a web shop:

```sh
helm install look kafka-ui --repo https://hygorhernane.github.io/ocp-charts --version 0.1.0 --set demo.enabled=true,exposure.host=kafka-ui.apps.example.com
helm test look      # closed without sign-in, clusters in reach
kubectl get secret look-kafka-ui -o jsonpath='{.data.password}' | base64 -d      # user: admin
```

For a cluster `events` made by Strimzi or Streams for Apache Kafka in the same namespace, make a user first:

```yaml
apiVersion: kafka.strimzi.io/v1
kind: KafkaUser
metadata: {name: kafka-ui, labels: {strimzi.io/cluster: events}}
spec: {authentication: {type: scram-sha-512}}
```

```yaml
# values.yaml
exposure: {host: kafka-ui.apps.example.com}
kafka:
  clusters:
    - name: events
      bootstrapServers: events-kafka-bootstrap:9093
      tls: {enabled: true, caSecret: events-cluster-ca-cert}
      auth: {type: scram-sha-512, existingSecret: kafka-ui}
```

With `authorization: simple` in the Kafka, give the user rights for what the page shows (describe and read), or it stays empty.
Secrets can only be used from the same namespace. On plain Kubernetes also set `podSecurityContext.fsGroup=65532`.

## Main options

| Key | Default | Meaning |
|---|---|---|
| `kafka.clusters` | required | The clusters: address, encryption, user, schema registry, Kafka Connect, `masking`, `config` for anything else |
| `kafka.clusters[].readOnly` | `true` | `false`: topics can be made, changed and deleted, messages sent |
| `kafka.clusters[].auth.type` | `none` | `scram-sha-512`, `scram-sha-256`, `plain`, `tls` |
| `auth.type` | `local` | `local`, `oidc`, `ldap` |
| `auth.oidc.adminGroups/readGroups`, `auth.ldap.…` | `[]` | Who may do everything, who may look |
| `auth.authenticated` | `none` | What everybody else who signs in may do: `none`, `read`, `admin` |
| `auth.roles` | `[]` | Roles of your own, for some topics or clusters only |
| `ui.config`, `ui.envFrom` | `{}`, `[]` | Any setting of Kafbat UI; variables that it may use as `${NAME}` |
| `trustedCA.*` | off | Your authorities, for the sign-in service, the directory, schema registry and Kafka Connect |
| `monitoring.*` | off | Metrics, alerts, dashboard; `monitoring.rules.maxWaiting` for readers that fall behind |

All options: `values.yaml`, checked by `values.schema.json`.

## Production

`ci/production-values.yaml` is a complete example: a user with a password and one with a certificate, company sign-in with two groups,
masked card numbers, monitoring.

- **Sign-in with OpenID Connect:** permit the address `https://<host>/login/oauth2/code/company` at your sign-in service, and let it send
  the groups (`auth.oidc.groupsClaim`; some services want `groups` in `auth.oidc.scopes`).
- **Own users with a password:** set `auth.username`, and the Secret needs only the key `password`. It must not contain `"` or `\`.
- **One pod.** Who is signed in is only in its memory: after an update people sign in again.
- **A Secret that changes** (Strimzi renews certificates) is read at the next start: `kubectl rollout restart deployment/<name>`.
- **Argo CD and other GitOps tools:** set `auth.local.existingSecret`. They only render the chart, so a generated password would change on every sync.

## Tested on

OpenShift 5.0, one node, 2026-12-30, with Streams for Apache Kafka 3.2.

| What | Result |
|---|---|
| Demo | Topics, messages and readers shown; `helm test` passes; metrics not on the public address |
| User with a password (SCRAM), user with a certificate, both encrypted | Both clusters online |
| Company sign-in (Dex), two groups | The administrator makes a topic, but not where the cluster is read-only; the reader is refused and reads messages; the card number is hidden |
| A directory (LDAP, encrypted), three people | Administrator, reader, and one in no group who sees nothing; a wrong password is refused |
| Wrong password for Kafka; a Kafka that is not there | `helm test` names both; the alert fired for both after ten minutes |
| Readers that fall behind (`monitoring.rules.maxWaiting`) | The alert fired, with the group and the number of messages |
| Missing or contradicting options | A clear message before anything is installed |

Not tested: plain Kubernetes, schema registry and Kafka Connect with passwords, Active Directory, Kafka with `authorization: simple`.

## Not in this version

More than one pod, adding clusters on the page itself (they belong into the values), sign-in with Google, GitHub or Cognito through options
of their own (possible with `ui.config`).
