# OpenShift-ready Helm charts

Free, open Helm charts for complex applications, built to run on **Red Hat OpenShift** with no extra
permissions, and on any Kubernetes. Every chart uses hardened images from
[hygorhernane/ocp-images](https://github.com/hygorhernane/ocp-images), built on Red Hat Universal Base Images.

- **Secure by default.** Runs under OpenShift's `restricted-v2` SCC and Kubernetes "restricted" Pod Security:
  non-root with any UID, no privilege escalation, all capabilities dropped, read-only root filesystem where the
  app allows, network policies on.
- **Same options in every chart.** Database, authentication, secrets, AI endpoint, storage, size, high
  availability, exposure and monitoring use the same keys everywhere: see [CONVENTIONS.md](CONVENTIONS.md).
- **Operations built in.** Routes or Ingress, Prometheus ServiceMonitors and alerts, dashboards, disruption
  budgets, backup examples with OADP.
- **Tested profiles.** Each chart is installed in CI with its `ci/*-values.yaml` profiles (lab, production-ha,
  external services) on Kubernetes and on OpenShift.
- **Pinned and signed.** Images are pinned by digest, signed with cosign, and ship an SBOM.

## Charts

| Chart | App | Status |
|---|---|---|
| [common](charts/common) | Library chart shared by all charts | 0.1.0 |

Coming next: openDesk, Moodle, GLPI, LimeSurvey. See the [roadmap](https://github.com/hygorhernane/ocp-charts/issues).

## Install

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
