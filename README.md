# OpenShift-ready Helm charts

Free, open Helm charts for complex applications, built to run on **Red Hat OpenShift** with no extra
permissions, and on any Kubernetes. Every chart uses hardened images from
[hygorhernane/ocp-images](https://github.com/hygorhernane/ocp-images), built on Red Hat Hardened Images and Universal
Base Images.

> **Status:** the charts are here and tested on OpenShift, but not released yet: their images are not on Quay, so an
> install from this code waits for images. To try one now, build its images from `ocp-images`, push them to your own
> registry and set `image.registry` and `image.repository`.

- **Secure by default.** Runs under OpenShift's `restricted-v2` SCC and Kubernetes "restricted" Pod Security:
  non-root with any UID, no privilege escalation, all capabilities dropped, read-only root filesystem where the
  app allows, network policies on.
- **Same options in every chart.** Database, authentication, secrets, AI endpoint, storage, size, high
  availability, exposure and monitoring use the same keys everywhere: see [CONVENTIONS.md](CONVENTIONS.md).
- **Operations built in.** Routes or Ingress, Prometheus ServiceMonitors and alerts, dashboards, disruption
  budgets, backup examples with OADP.
- **Tested profiles.** Each chart was installed on OpenShift with its `ci/*-values.yaml` profiles (lab, production-ha,
  external services).
- **Pinned and signed (with the first release).** Images pinned by digest, signed with cosign, with an SBOM.

## Charts

| Chart | App | Status |
|---|---|---|
| [common](charts/common) | Library chart shared by all charts | 0.1.0 |
| [moodle](charts/moodle) | Moodle 5.3 and 4.5 LTS | 0.1.0 |
| [glpi](charts/glpi) | GLPI 12, service desk and IT inventory | 0.1.0 |
| [odoo](charts/odoo) | Odoo Community 20, ERP, CRM, website | 0.1.0 |
| [limesurvey](charts/limesurvey) | LimeSurvey 7.16, online surveys | 0.1.0 |
| [nextcloud](charts/nextcloud) | Nextcloud 35, files and collaboration, with Collabora as an option | 0.1.0 |
| [openproject](charts/openproject) | OpenProject 18, projects and tasks, with shared documents | 0.1.0 |
| [ckan](charts/ckan) | CKAN 2.12, open-data portal, with Solr and background jobs | 0.1.0 |
| [drupal](charts/drupal) | Drupal 11.5, websites and portals | 0.1.0 |
| [plone](charts/plone) | Plone 6.2 with Volto 19, websites, portals and intranets | 0.1.0 |
| [matomo](charts/matomo) | Matomo 6, web statistics on your own servers | 0.1.0 |
| [snipeit](charts/snipeit) | Snipe-IT 8.8, IT assets and licences | 0.1.0 |
| [jitsi](charts/jitsi) | Jitsi Meet, video meetings | 0.1.0 |

Coming next: openDesk. See the [roadmap](https://github.com/hygorhernane/ocp-charts/issues).

## Install

Once the charts are released:

```sh
# OCI (recommended)
helm install my-app oci://quay.io/hygorhernane/charts/<chart> --version <version>

# Helm repository
helm repo add hygorhernane https://hygorhernane.github.io/ocp-charts
helm repo update
helm install my-app hygorhernane/<chart>
```

## Repository layout

| Path | What |
|---|---|
| `charts/` | One folder per chart, plus `common` |
| `scaffold/app/` | Starting point for a new chart (`hack/new-chart.sh`) |
| `hack/` | Helper scripts |
| `.github/workflows/` | Lint, install tests, Red Hat chart-verifier, release |

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md). Security issues: [SECURITY.md](SECURITY.md).

## License

Apache-2.0. Application names and logos belong to their owners; these charts are not affiliated with or endorsed
by them or by Red Hat.
