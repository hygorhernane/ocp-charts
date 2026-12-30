# APP_DISPLAY_NAME

APP_DESCRIPTION, packaged for OpenShift. Runs under the default `restricted-v2` SCC with no extra permissions.

## Install

```sh
helm install my-APP_NAME APP_NAME --repo https://hygorhernane.github.io/ocp-charts --version 0.1.0
```

Or from the Helm repository:

```sh
helm repo add hygorhernane https://hygorhernane.github.io/ocp-charts
helm install my-APP_NAME hygorhernane/APP_NAME
```

## Main options

| Key | Default | Meaning |
|---|---|---|
| `image.digest` | `""` | Pin the image by digest |
| `size` | `small` | Resource preset: small, medium, large |
| `ha.enabled` | `false` | 2+ replicas, PodDisruptionBudget, topology spread |
| `exposure.type` | `auto` | Route on OpenShift, Ingress elsewhere |
| `monitoring.serviceMonitor.enabled` | `false` | Prometheus ServiceMonitor |
| `networkPolicy.enabled` | `true` | Allow only the app port in |

All options: `values.yaml` and `values.schema.json`.
