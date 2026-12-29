# Conventions

## Images

- Bases: Red Hat Hardened Images (`registry.access.redhat.com/hi/*`: no shell, no package manager) where Red Hat
  ships the runtime, UBI 10 (`ubi-minimal`) otherwise. No Fedora, never RHEL subscription images.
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

## Chart options (same names in every chart)

| Key | Meaning |
|---|---|
| `image.registry/repository/tag/digest` | Our image by default; override for a custom build |
| `database.type` | `postgresql`, `mariadb`, `mysql` — only engines the app supports |
| `database.mode` | `bundled`, `external`, `operator` (CloudNativePG, MariaDB operator) |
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
| `monitoring.serviceMonitor`, `monitoring.rules`, `monitoring.dashboards` | Prometheus, alerts, Grafana/Perses |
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
| `backup.oadp.*` | Example Schedule and hooks |

Each chart has `values.schema.json` that rejects invalid combinations, and `ci/<profile>-values.yaml` for the
tested profiles: `lab`, `production-ha`, `external-services`.
