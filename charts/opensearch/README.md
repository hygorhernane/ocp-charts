# OpenSearch

[OpenSearch](https://opensearch.org), the open-source engine for search, logs and analytics (it began as a copy of
Elasticsearch 7), with OpenSearch Dashboards, for OpenShift and Kubernetes. Runs under OpenShift's default
`restricted-v2` policy with no extra permissions: any user ID, no capabilities, read-only root filesystem.

- **Encrypted everywhere.** The API, the pages and the traffic between the servers. Every server makes its own certificate
  at each start, so there is nothing to renew by hand.
- **Closed by default.** Generated passwords, none of the well-known example users, and a monitoring user that sees
  numbers but no data.
- **No change on the nodes.** OpenSearch usually asks for a kernel setting and a privileged container. This chart uses
  the setting where a node has it, and works without it where not.
- **High availability** with one option: three servers with copies of all data. Updates go one server at a time, and the
  next one waits until all copies are back.
- **Backups to S3**, made by OpenSearch itself, with a schedule and a number of days to keep.
- **Optional:** company sign-in (OpenID Connect) with roles by group, an audit log, metrics, alerts, a Grafana dashboard,
  and a demo.

## Install

```sh
helm install my-search opensearch --repo https://hygorhernane.github.io/ocp-charts --version 0.1.0 \
  --set exposure.host=search.apps.example.com
helm test my-search      # checks sign-in, encryption, the servers, and stores and finds a document
```

For a first look add `--set demo.enabled=true`: a web shop's orders and its access log, with finished dashboards.
On plain Kubernetes also set `podSecurityContext.fsGroup=65532`.

```sh
kubectl get secret my-search-opensearch -o jsonpath='{.data.admin-password}' | base64 -d      # user: admin
```

Programs in the same namespace use `https://my-search-opensearch.<namespace>.svc:9200`, and trust the certificate
authority in the ConfigMap `my-search-opensearch-ca`.

## Main options

| Key | Default | Meaning |
|---|---|---|
| `exposure.host` | required | Public name of Dashboards; a Route on OpenShift, an Ingress elsewhere |
| `size` | `small` | Memory per server: small 3 GB, medium 8 GB, large 24 GB |
| `ha.enabled`, `ha.replicas` | `false`, 3 | Several servers with copies of the data |
| `persistence.data.size` | 30Gi | Disk per server |
| `auth.type`, `auth.oidc.*` | `local` | `oidc`: sign-in with Keycloak, Entra ID and others; groups decide who may do what |
| `backup.*`, `objectStorage.*` | off | Backups to S3: schedule, days to keep, bucket |
| `apiExposure.*` | off | The API for programs outside the cluster |
| `networkPolicy.from` | same namespace | Who may use the API |
| `setup.requests` | `[]` | Index templates, retention policies and roles, created after every install and update |
| `opensearch.config`, `dashboards.config` | `{}` | Any other setting by its own name |
| `opensearch.audit`, `opensearch.jsonLogs` | off | Audit log; logs as JSON |
| `tls.http.existingSecret` | | Your own certificate for the API |
| `monitoring.*` | off | Metrics, alerts, dashboard |

All options: `values.yaml`, checked by `values.schema.json`.

## Production

```yaml
size: large
ha: {enabled: true}
exposure: {host: search.example.com}
persistence: {data: {size: 500Gi, storageClass: fast-block}}
auth:
  type: oidc
  oidc:
    issuer: https://sso.example.com/realms/main
    existingSecret: search-oidc                  # key oidc-client-secret
    adminGroups: [platform]
    readGroups: [developers]
backup: {enabled: true, keepDays: 30}
objectStorage: {endpoint: https://s3.example.com, bucket: search-backup, existingSecret: search-s3}
opensearch: {audit: true}
setup:
  requests:
    - path: /_plugins/_ism/policies/delete-old-logs
      body:
        policy:
          description: Logs older than 30 days go
          default_state: keep
          ism_template: [{index_patterns: ["logs-*"], priority: 100}]
          states:
            - {name: keep, actions: [], transitions: [{state_name: delete, conditions: {min_index_age: 30d}}]}
            - {name: delete, actions: [{delete: {}}], transitions: []}
monitoring:
  serviceMonitor: {enabled: true}
  rules: {enabled: true}
  dashboards: {enabled: true}
```

- **Sign-in service:** the redirect address to allow there is `https://<host>/auth/openid/login`, and the token must carry
  the groups. The user `admin` keeps working, for emergencies.
- **From one server to three:** set `ha.enabled=true`. Indexes that exist keep zero copies until you raise
  `number_of_replicas` in their settings; new ones get one copy. Going back to fewer servers is not automatic: data would
  be lost.
- **Disk:** block storage, not NFS. OpenSearch takes no new data when a disk is 95% full.
- **Backup:** the bucket, and the two Secrets `my-search-opensearch` and `my-search-opensearch-ca`.
- **Argo CD and other GitOps tools:** set `opensearch.existingSecret` and `tls.existingSecret`. They only render the
  chart, so generated values would change on every sync.
- **Certificates** of the servers are valid for a bit more than two years from the last start of each pod; every update
  renews them. The chart's authority is valid for ten years.

## Updates and uninstall

`helm upgrade` to a newer chart. Make a backup first: data that a newer OpenSearch has written cannot be read by an older
one. With one server there is a break of about a minute; with three there is none. `helm uninstall` keeps the claims with the
data and the two Secrets.

## Tested on

- OpenShift 5.0 (one node), 2026-12-29: the demo (one server) and the production form (three servers, sign-in with Dex, copies
  in an S3 bucket from Ceph). Each time: strangers and the well-known example password refused, nothing answers without
  encryption, a document stored and found, the monitoring user reads numbers but no data.
- A restart, and growing from one server to three: all example data kept. The servers cannot be reached from another project.
- Updates of the three servers one by one, while a program stored a document about every tenth of a second. Five runs: in three
  no write was refused and the longest pause was one second. In two there was a pause of 42 seconds, in which eight and nine
  writes were not answered. In the run that was looked at closely, the storage of the test server had stopped (one write to
  the disk took 25 seconds), not OpenSearch. No confirmed document was lost. Slow storage hurts OpenSearch more than anything
  else: give it fast disks, and let your programs try again.
- Not tested: plain Kubernetes, more than one node, the alerts in a running Prometheus, an HTTP certificate of your own.

## Not in this version

Separate groups of servers (only leading, only data), spreading over zones by label, a cluster across two data centers,
SAML and LDAP from the values (`setup.requests` and `opensearch.config` can do parts of it), Logstash or Fluent Bit.
