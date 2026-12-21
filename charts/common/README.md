# common

Library chart shared by every chart in this repository. Add it as a dependency:

```yaml
dependencies:
  - name: common
    version: 0.x.x
    repository: file://../common   # inside this repo; oci://quay.io/hygorhernane/charts outside
```

| Helper | What it does |
|---|---|
| `common.names.name`, `.fullname`, `.chart`, `.serviceAccount` | Standard names |
| `common.labels.standard`, `common.labels.selector` | Kubernetes recommended labels, with `component` |
| `common.images.image`, `common.images.pullSecrets` | Image reference (digest wins over tag), pull secrets with `global` |
| `common.security.pod`, `common.security.container` | Security contexts that pass OpenShift `restricted-v2` (no fixed UID) |
| `common.capabilities.isOpenShift`, `common.exposure.type` | Route on OpenShift, Ingress elsewhere, unless `exposure.type` is set |
| `common.capabilities.hasMonitoring` | Prometheus Operator CRDs present |
| `common.resources` | Resources from `size` presets (small, medium, large) or explicit values |
| `common.secrets.password`, `common.secrets.name` | Stable generated passwords; `existingSecret` support |
| `common.validate.required` | Clear errors for missing values |

The option names every chart uses are listed in [`CONVENTIONS.md`](../../CONVENTIONS.md).
