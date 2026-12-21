# Conventions

## Images

- Bases, in this order: UBI 9/10 (`ubi-minimal`, `ubi-micro` for static binaries), Hummingbird (minimal hardened)
  where the stack is available, Fedora when the app needs newer packages. Never RHEL subscription images.
- Run as non-root with any UID (OpenShift `restricted-v2`): group 0 owns writable paths, `chmod g=u`, no fixed
  `USER` assumptions, no root-only ports (listen on 8080/8443).
- Tags: `<app version>-<build number>` plus a moving `<app version>`; charts always pin the digest.
- Every image: OCI labels, SBOM (SPDX), signature, scan report; rebuilt weekly for base fixes.

## Chart options (same names in every chart)

| Key | Meaning |
|---|---|
| `image.registry/repository/tag/digest` | Our image by default; override for a custom build |
| `database.type` | `postgresql`, `mariadb`, `mysql` — only engines the app supports |
| `database.mode` | `bundled`, `external`, `operator` (CloudNativePG, MariaDB operator) |
| `database.external.*` | host, port, name, `existingSecret` |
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
| `backup.oadp.*` | Example Schedule and hooks |

Each chart has `values.schema.json` that rejects invalid combinations, and `ci/<profile>-values.yaml` for the
tested profiles: `lab`, `production-ha`, `external-services`.
