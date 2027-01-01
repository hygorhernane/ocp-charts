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
| `backup.resources` | Processor and memory of the backup and restore Jobs |
| `backup.keep`, `backup.restore` | How many backups stay; what the suspended CronJob `<name>-restore` takes: `latest` or the name of one |
| `phpmyadmin.allowRoot`, `phpmyadmin.allowedNetworks`, `phpmyadmin.anyServerPattern`, `phpmyadmin.sessionMinutes` | Who may sign in with which account, from where, to which servers besides the prepared ones, and for how long (phpMyAdmin) |
| `servers[].sslMode`, `servers[].databases` | Encryption to a prepared server (`disable`, `require`, `verify-full`), and which of its databases are listed |
| `cache.mode: auto`, `database.mode: none` | A shared cache only when there are several pods; an app that also works without a database of its own |
| `ghost.registration` | Who may become a member: `none`, `invite`, `all` (Ghost) |
| `ghost.deviceVerification`, `<app>.adminNetworks` | A code by e-mail for a new browser; only these networks reach the administration |
| `ghost.localScripts`, `ghost.socialWeb`, `ghost.gravatar`, `ghost.indexNow` | What the site loads from or tells to other companies. All closed by default |
| `database.tls.existingSecret` | Your own certificate for the included database; empty: made by the chart |
| `uploadMaxSize` | The largest file somebody may send |
| `monitoring.exporter.databaseImage`, `monitoring.rules.backupMaxAgeHours` | The metrics program for the included database; an alert when the last backup is older |
| `ca.name`, `ca.keyType`, `ca.validity.*`, `ca.root.existingSecret`, `ca.existingSecret` | A certificate authority: its name, keys and years; signed by a root of your own, or with keys that exist already (step-ca) |
| `unseal.mode`, `unseal.auto.existingSecret`, `unseal.external.*` | Who unlocks a safe after a start: people, a key in the cluster, or a key service (openbao) |
| `setup.adminUser` | Name of the first administrator, for programs that the chart sets up at the first start only |
| `kubernetesAuth.enabled` | Pods sign in with their service account; makes a ClusterRoleBinding |
| `audit.enabled` | Every request goes to the log |
| `ha.readFromFollowers` | Servers that do not lead answer reads, too |
| `backup.restoreForce` | Also restore a backup that belongs to another installation's keys |
| `certificates.defaultDuration/maxDuration/allowedNames/allowWildcards` | What the authority gives out: for how long and for which names |
| `provisioners.acme.*`, `provisioners.admin.*`, `provisioners.extra` | The ways to get a certificate: ACME with its challenges, a password, others in the program's own words |
| `database.mode: embedded` | The app's own small database on its volume |
| `monitoring.rules.certificateDays` | An alert when a certificate ends in fewer days |
| `shards`, `clickhouse.databases`, `clickhouse.logDays`, `clickhouse.profile` | Parts that the data is split into; databases made at the start, how long its own logs stay, limits for queries (ClickHouse) |
| `auth.accounts[].read`, `auth.accounts[].write` | Which databases an account for a program may read or change |
| `keeper.*`, `persistence.keeper` | The small servers that keep the copies in step: how many, resources, volume |
| `exposure.extraHosts`, `exposure.tls.destinationCA` | More public names; the authority of the inner certificate, for a Route that encrypts again |
| `vaultwarden.registrationDomains`, `vaultwarden.invite`, `vaultwarden.invitations`, `vaultwarden.organizations` | Who may get a safe: addresses of these domains, people invited at the installation, people invited by others; who may make organisations (Vaultwarden) |
| `vaultwarden.admin.sessionMinutes`, `vaultwarden.audit.keepDays`, `vaultwarden.icons`, `vaultwarden.passwordHints`, `vaultwarden.push.*` | The administration page, the audit log, and what the safe loads from or tells to others. Closed by default |
| `auth.oidc.registration`, `auth.oidc.allowUnverifiedEmail` | May a company sign-in make a new account; also with an address that the company did not check |
| `zitadel.adoptDatabase`, `zitadel.organization`, `zitadel.requireMfa`, `zitadel.hideUnknownUsers`, `zitadel.lockAfter` | Taking over a database that has data; the first organisation; the rules for signing in (ZITADEL) |
| `<app>.smtp.fromName`, `<app>.smtp.replyTo`, `<app>.smtp.tls` | Name and answer address of mails; encryption to the mail server |
| `tracing.otlp.fraction` | The part of the requests that is traced |
| `monitoring.serviceMonitor.labels` | Labels that your Prometheus looks for |
| `catalogs.<name>.properties`, `catalogs.<name>.secrets` | Places Trino reads from: the connector's own settings; settings whose value comes from a Secret |
| `coordinator.resources/config`, `workers.resources/config` | Per kind of node: processor and memory, extra settings of the program |
| `workers.replicas`, `workers.stopMinutes`, `workers.autoscaling.*` | How many workers, how long one may finish its work before it leaves, more of them under load |
| `auth.groups`, `auth.oidc.adminUsers` | Groups of accounts for the rules; who administrates, by name, when the sign-in gives no groups |
| `access.catalogs`, `access.rules` | Who may use what; `rules` in the program's own form |
| `synapse.serverName`, `synapse.registration`, `synapse.federation.*` | The name that is part of every address and can never change; who may make an account (`none` by default); which other Matrix servers it talks with (Synapse) |
| `synapse.push.*`, `synapse.urlPreviews.*`, `synapse.turn.*`, `element.*` | Waking up phones, small pictures of links, calls through a TURN server, and the page to chat in a browser |
| `backup.restoreIncomplete` | Also restore a backup that lost some files |
| `backup.restorePrefix` | Read the backups of another installation from the bucket, and still write to its own folder |
| `netbox.plugins`, `netbox.pluginsConfig`, `netbox.pythonConfig`, `netbox.extraHosts`, `netbox.updateCheck` | Plugins that are in the image and their settings; settings that YAML cannot say; more names it answers to; asking for new versions, off by default (NetBox) |
| `openedx.youtube`, `openedx.outsideHosts`, `openedx.settings`, `openedx.lmsSettings`, `openedx.studioSettings`, `openedx.settingsSecret` | What pages may load from other companies, closed by default; Open edX's own settings for both sites or one of them, also from a Secret (Open edX) |
| `exposure.studioHost`, `exposure.pagesHost`, `exposure.cookieDomain` | The other two names of the site, and the parent for their shared sign-in (Open edX) |
| `worker.replicas`, `worker.queues`, `media.storage` | Workers for webhooks and scripts; uploaded files on a volume or in the bucket |
| `spill.enabled/size` | Disk for work that does not fit into memory |
| `faultTolerance.enabled/policy` | Work survives the loss of a worker, with a bucket for what is half done |
| `trino.environment/config/files/logLevels` | The program's own settings |
| `backup.oadp.*` | Example Schedule and hooks |

Each chart has `values.schema.json` that rejects invalid combinations, and `ci/<profile>-values.yaml` for the
tested profiles: `lab`, `production-ha`, `external-services`.
