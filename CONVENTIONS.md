# Conventions

## Images

- Bases: Red Hat Hardened Images (`registry.access.redhat.com/hi/*`) for every image. UBI only when the app needs a package
  the hardened ones do not have, and then trimmed to what the app loads. No Fedora, never RHEL subscription images.
- No package manager in any image. A shell only when a start script needs one: bash and the few programs it calls. Charts, probes and
  helm tests must not count on `curl`, `grep` or `sh` being there.
- Run as non-root with any UID (OpenShift `restricted-v2`): group 0 owns writable paths, `chmod g=u`, no fixed
  `USER` assumptions, no root-only ports (listen on 8080/8443).
- Tags: `<app version>-<build number>` plus a moving `<app version>`; charts always pin the digest.
- Every image: OCI labels, SBOM (SPDX), signature, scan report; rebuilt weekly for base fixes.

## Pod defaults (every chart)

- `enableServiceLinks: false`: Kubernetes would otherwise add `<SERVICE>_PORT=tcp://...` variables for every Service
  in the namespace, and a Service named like an app setting (`db` gives `DB_PORT`) overrides it.
- `automountServiceAccountToken: false` unless the app calls the Kubernetes API.
- NetworkPolicy ports are numbers, never port names: with a name, OpenShift 5.0's network (OVN-Kubernetes) let other
  ports of the same pod through. Test with a pod that must be blocked.
- PHP-FPM listens on `127.0.0.1`: only nginx in the same pod may reach it (FastCGI runs any PHP file it is asked to).
- `helm test` asks the app through its Service and must not follow redirects to the public address, which a pod may not reach.
- Setup Jobs carry a hash of their content in the name, and other pods wait until the Job is done, not until the
  database looks complete.
- `restricted-v2` security context: non-root, any UID, no capabilities, read-only root filesystem, `RuntimeDefault`
  seccomp.

## Every chart is ready for a company

- **Secure by default.** No default passwords: the chart generates them, or reads your Secret. No anonymous access and
  no open sign-up. Network policies on. Only the permissions that are needed, by name. Nothing leaves the cluster
  unless you switch it on.
- **Demo mode** (`demo.enabled`, off): a small installation with example content, to show the app at once. It stays as
  secure as any other; `NOTES.txt` says what to look at and that it is not for production.
- **Monitoring is optional** (`monitoring.*`, off): metrics, alerts and dashboards for Prometheus and Grafana, with
  open formats, so other tools (Datadog, Dynatrace) can read the same metrics.
- **For production:** high availability where the app can do it, resources and storage per part, your own database,
  certificates and Secrets, updates that were tried, and a README that says what was tested and what is missing.
- **A mistake can be repaired.** One-pod StatefulSets have `podManagementPolicy: Parallel`; otherwise Kubernetes leaves a
  pod that never became ready in place, also after the setting is corrected. Changes that would lose data are refused.

## Chart options (same names in every chart)

| Key | Meaning |
|---|---|
| `image.registry/repository/tag/digest` | Our image by default; override for a custom build |
| `database.type` | `postgresql`, `mariadb`, `mysql` — only engines the app supports |
| `database.mode` | `bundled`, `external`, `operator` (CloudNativePG, MariaDB operator), `sqlite` (a file on the app's own volume) |
| `database.external.*` | host, port, name, `existingSecret` |
| `cache.mode`, `cache.external.*` | `bundled` (Valkey), `external` (host, port, `existingSecret`), `none` |
| `auth.type` | `local`, `oidc`, `saml`, `ldap` — only what the app supports |
| `auth.oidc.*` | issuer, clientId, `existingSecret`; optional bundled Keycloak |
| `secrets.provider` | `chart` (generated), `existing`, `externalSecrets` (ESO), `sealed` |
| `ai.enabled`, `ai.endpoint`, `ai.model`, `ai.existingSecret` | OpenAI-compatible endpoint: OpenShift AI/vLLM, Ollama, cloud |
| `persistence.<volume>.storageClass/size/accessMode` | Per volume |
| `objectStorage.*` | S3 endpoint, bucket, `existingSecret` (ODF/NooBaa, MinIO, Ceph RGW, cloud) |
| `size` | `small` (lab), `medium`, `large` — resource presets |
| `ha.enabled` | Replicas, PodDisruptionBudget, topology spread |
| `exposure.type` | `auto` (Route on OpenShift, Ingress elsewhere), `route`, `ingress`, `none` |
| `demo.enabled` | Example content for a first look; off by default |
| `monitoring.exporter`, `monitoring.metrics` | The metrics: from a helper container, or from the app itself |
| `monitoring.serviceMonitor`, `monitoring.rules`, `monitoring.dashboards` | Prometheus, alerts, Grafana/Perses |
| `networkPolicy.from` | Who may connect to a service that has no web address (databases, queues) |
| `tls.enabled`, `tls.existingSecret` | Encryption inside the cluster; without a Secret the chart makes its own certificate |
| `tracing.otlp.endpoint` | OpenTelemetry where the app supports it |
| `networkPolicy.enabled` | Default-deny plus needed flows |
| `<app>.*` | The app's own options: `url`, `extraHosts`, `language`, `timezone`, `admin.*` (first install), `smtp.*`, `trustedProxies`, `existingSecret` for its keys |
| `<app>.settings`, `<app>.config` | Any setting of the app by its own name: `settings` for those in its database, `config` for its configuration file. Applied after every install, update or change |
| `workers`, `requestTimeoutSeconds` | Web processes per pod (0: from `size`); limit for one slow page |
| `setup.*`, `cron.*`, `worker.*` | The install and update Job, scheduled tasks, background jobs |
| `search.mode`, `search.external.url` | `bundled` or `external` search server (Solr) |
| `collaboration.*` | Server for writing documents together |
| `frontend.*`, `nginx.*` | The website, where it is a program of its own (Plone's Volto), and the web server in front of it |
| `<app>.plugins`, `<app>.addons` | Extensions to switch on; they must be in the image |
| `bridge.*`, `xmpp.*`, `focus.*` | Parts of a video meeting server; `bridge.media.type` is `loadBalancer` or `nodePort`, `bridge.media.publicIPs` the addresses browsers send to |
| `trustedCA.existingConfigMap`, `trustedCA.openshift` | Your company's certificate authorities: from your ConfigMap, or those OpenShift already trusts |
| `ha.replicas`, `ha.downAfterSeconds` | Servers of a database or queue, and how long the leading one may be silent |
| `service.type`, `service.port` | For services without a web address: `ClusterIP` or `LoadBalancer` |
| `agents.*` | Pods that do the work of a build server: image, namespace, how many at once, resources |
| `auth.authenticated` | What everybody who signs in may do, besides the groups named in `auth.oidc.*` |
| `executor` | Where the work of a workflow engine runs: in the scheduler (`local`), in workers (`celery`), in pods of its own (`kubernetes`) |
| `dags.*` | The workflows: from Git (`dags.git.*`), a volume or the image |
| `apiServer.*`, `scheduler.*`, `dagProcessor.*`, `triggerer.*`, `worker.*` | The parts of an app that runs as several programs: replicas, resources, grace period |
| `cleanup.*` | Scheduled removal of old records |
| `objectStorage.region/prefix/accessKeyKey/secretKeyKey` | Region, folder in the bucket, and the names of the keys inside the Secret (so a Secret made by an ObjectBucketClaim fits) |
| `backup.enabled/schedule/keepDays` | Backups that the app makes itself, into `objectStorage` |
| `dashboards.*` | The web pages of a search server, where they are a program of their own |
| `apiExposure.*` | A second public address, for the API |
| `setup.requests` | Calls to the app's own API after every install and update |
| `tls.http.existingSecret` | A certificate of your own for the public port, while the chart's authority keeps the inner traffic |
| `ssh.*` | Git over SSH: a Service of its own (`type`, `host`, `port`), because a Route cannot carry it |
| `<app>.publicAccess`, `<app>.registration` | Open to strangers: reading public things, making an account. Off by default |
| `auth.oidc.allowedGroup(s)`, `auth.oidc.adminGroup(s)`, `auth.oidc.groupsClaim`, `auth.oidc.only` | Who gets in, who administrates, where the groups are, no local accounts |
| `servers` | Prepared connections that everybody finds (pgAdmin). Never with passwords |
| `<app>.plugins`, `<app>.themes`, `<app>.fileMods` | Additions from the values; may administrators add more on the web? |
| `database.external.tls` | Encrypted, and the certificate is checked (MariaDB, MySQL; PostgreSQL has `sslMode`) |
| `<app>.envFrom` | More environment variables, from your ConfigMaps and Secrets |
| `<app>.jsonLogs`, `<app>.audit` | Logs as JSON, for log collectors; an audit log |
| `<app>.heap` | Memory for Java, when `size` doesn't fit |
| `metabase.databases`, `metabase.drivers` | Prepared databases to ask questions about; more drivers, with checksums |
| `<app>.publicSharing`, `<app>.updateCheck` | Pages for people without an account; asking the project's own server for news. Off by default |
| `auth.ldap.*` | Sign-in with a directory (LDAP, Active Directory): host, search, groups, `existingSecret` |
| `nats.accounts`, `nats.streams` | Users with their rights, and streams that a job makes and keeps up to date |
| `nats.jetstream.*`, `nats.websocket.*` | Storage of messages and its encryption; the door for browsers |
| `client.image` | An image with the app's command, for setup jobs and tests |
| `tls.extraHosts`, `tls.verifyClients` | More names in the chart's own certificate; programs must show one too |
| `kuma.monitors`, `kuma.notifications`, `kuma.statusPages` | What to watch, whom to tell, what everybody can see (Uptime Kuma) |
| `<app>.variables.existingSecret` | `$(NAME)` in the app's lists becomes the key `NAME` of this Secret, so that lists in Git hold no passwords |
| `schedule`, `timezone`, `suspend`, `timeoutMinutes`, `history.*` | An app that is a scheduled job: when, pause, longest run, how many old runs stay listed |
| `renovate.platform/endpoint/repositories/autodiscover` | Which Git server and which projects (Renovate) |
| `persistence.workspace.size` | Room for working files on the node's disk, gone after the run |
| `master.*`, `workers.*` | One part that gives out work, and those that do it: replicas, cores, memory (Spark) |
| `connect.*` | The door for programs outside the cluster, with its own `exposure.host` (Spark Connect) |
| `persistence.shared.*` | One volume that several pods use at the same time (ReadWriteMany) |
| `history.enabled`, `history.keepDays` | Records of work that has ended |
| `kafka.clusters` | The Kafka clusters an app shows or uses: address, `tls.caSecret`, `auth.existingSecret`, with the Secrets that Strimzi makes; `readOnly` is on unless said otherwise |
| `auth.oidc.readGroups`, `auth.ldap.readGroups` | Members may look at everything and change nothing |
| `monitoring.rules.maxWaiting` | An alert when more work than this waits; 0: no such alert |
| `auth.accounts` | Accounts for programs, besides people: name, `admin`, `existingSecret` with the key `password`; set again at every start |
| `auth.defaultPermission` | What people may do with the work of others until somebody permits more |
| `auth.oidc.allowedGroups`, `auth.oidc.sessionHours` | Who may come in at all; how long a sign-in lasts |
| `auth.proxy.*` | Image and resources of oauth2-proxy, for apps without a company sign-in of their own. It must throw away visitors' headers (`skip-auth-strip-headers=true`); programs get paths of their own past it |
| `inputs.*`, `outputs`, `outputsSecret` | For programs that pass data on: what comes in, each with its own `enabled`; where it goes, in the program's own words; and the Secret with the passwords for that |
| `masking.enabled/fields/inText/patterns` | Passwords, card numbers and the like are made unreadable before anything is stored or passed on. On by default |
| `buffer.maxSizeMiB/whenFull` | The waiting room on the volume for the time a receiver is away |
| `tls.verifyClients` | Clients need a certificate of their own |
| `snapshots.volume.*`, `snapshots.s3.*` | For databases that make their own backup files: where those go. `backup.keep` counts files where the program has no notion of days |
| `ha.copies` | How many servers keep each part of the data, for programs that spread it |
| `backup.keep`, `backup.restore` | How many backups stay; what the suspended CronJob `<name>-restore` takes: `latest` or the name of one |
| `backup.oadp.*` | Example Schedule and hooks |

Each chart has `values.schema.json` that rejects invalid combinations, and `ci/<profile>-values.yaml` for the
tested profiles: `lab`, `production-ha`, `external-services`.
