# Jenkins

[Jenkins](https://www.jenkins.io), the open-source automation server for builds, tests and deployments, for OpenShift
and Kubernetes. Runs under OpenShift's default `restricted-v2` policy with no extra permissions: any user ID, no
capabilities, read-only root filesystem.

- **Every build in a pod of its own.** Jenkins starts it, and it goes away after the build. Nothing is built in the
  Jenkins server itself, and the build pods have no rights in the cluster.
- **Everything as code.** Users, permissions, agents and plugins come from the chart and the image, not from clicks.
  The same values give the same Jenkins.
- **Closed by default.** Generated password, no open sign-up, nothing for people who have not signed in, and the
  metrics page needs a password too (in Jenkins itself it is open to anybody).
- **Fixed plugins.** 114 plugins with fixed versions and checksums are in the image; nothing is downloaded at the start,
  so it also works without internet access.
- **Optional:** company sign-in (OpenID Connect), metrics, alerts, a Grafana dashboard, traces of every pipeline, and
  a demo.

## Install

```sh
helm install my-jenkins jenkins --repo https://hygorhernane.github.io/ocp-charts --version 0.1.0 \
  --set exposure.host=jenkins.apps.example.com
helm test my-jenkins      # signs in and runs a real build
```

For a first look add `--set demo.enabled=true`: it makes an example pipeline and runs it once.
On plain Kubernetes also set `podSecurityContext.fsGroup=65532`.

```sh
kubectl get secret my-jenkins -o jsonpath='{.data.admin-password}' | base64 -d      # user: admin
```

## Main options

| Key | Default | Meaning |
|---|---|---|
| `exposure.host` | required | Public name; a Route on OpenShift, an Ingress elsewhere |
| `size` | `small` | Memory of the server: small 2 GB, medium 4 GB, large 8 GB |
| `auth.type`, `auth.oidc.*` | `local` | `oidc`: sign-in with Keycloak, Entra ID and others; groups decide who may do what |
| `auth.authenticated` | `read` | What everybody who signs in may do: `none`, `read` or `build` |
| `agents.namespace` | same namespace | Where builds run. A namespace of their own is safer |
| `agents.maximum`, `agents.resources`, `agents.workspaceSize` | 10, 1Gi, 10Gi | Builds at the same time, and the limits of each |
| `agents.image` | our agent | Your own agent, with Maven, Node.js or what your builds need |
| `jenkins.config` | `{}` | Any other setting, in the format of Jenkins' "Configuration as Code" |
| `jenkins.configSecrets` | `[]` | Secrets whose keys can be used there as `${key}` |
| `jenkins.credentialsFromSecrets` | `false` | Credentials for pipelines come from labelled Secrets |
| `trustedCA.*` | off | Your company's certificate authorities, for Jenkins, Git and the agents |
| `monitoring.*`, `tracing.otlp.endpoint` | off | Metrics, alerts, dashboard, traces |
| `persistence.data.size` | 20Gi | Jobs and build history |

All options: `values.yaml`, checked by `values.schema.json`.

## Production

```yaml
size: medium
exposure: {host: jenkins.example.com}
auth:
  type: oidc
  oidc:
    issuer: https://sso.example.com/realms/main
    existingSecret: jenkins-oidc                 # key oidc-client-secret
    adminGroups: [platform]
    buildGroups: [developers]
agents: {namespace: jenkins-builds, maximum: 30}
trustedCA: {openshift: true}
monitoring:
  metrics: {enabled: true}
  serviceMonitor: {enabled: true}
  rules: {enabled: true}
  dashboards: {enabled: true}
```

- **Sign-in service:** the redirect address to allow there is `https://<host>/securityRealm/finishLogin`.
- **A namespace for builds.** Whoever may write a pipeline may also choose its pod, and a pod can use every Secret and
  volume of its namespace. So don't let builds run next to Jenkins' own Secrets. The namespace must exist before the
  install; on OpenShift, `oc new-project jenkins-builds`.
- **Building container images:** build pods are not allowed to be root, so use OpenShift's own builds, Tekton, or an
  agent with a tool that needs no root.
- **OpenShift's own router certificate** is not on the list that `trustedCA.openshift` uses. If your clusters use the
  self-made one, put it in a ConfigMap and name it in `trustedCA.existingConfigMap`; both options work together. For
  agents in another namespace the ConfigMap must be there too.
- **One server only.** Open-source Jenkins cannot run twice on the same data. An update or a node failure means a
  break of a minute or two; running pipelines continue afterwards, as long as their pods are still there.
- **Backup:** the claim `my-jenkins-data`. Settings and plugins need no backup: they come from the values and the image.
- **Argo CD and other GitOps tools:** set `jenkins.admin.existingSecret`. They only render the chart, so a generated
  password would change on every sync.

## Settings

What is in `jenkins.config` is laid over the chart's own settings. A list replaces the chart's list.

```yaml
jenkins:
  configSecrets: [jenkins-tokens]                # its key github-token becomes ${github-token}
  config:
    credentials:
      system:
        domainCredentials:
          - credentials:
              - string: {id: github, scope: GLOBAL, secret: "${github-token}"}
    unclassified:
      globalLibraries:
        libraries:
          - name: company
            defaultVersion: main
            retriever: {modernSCM: {scm: {git: {remote: https://git.example.com/ci/library.git}}}}
```

Changes made by hand in the web pages work until the next restart; then the values count again. Jobs, folders and
credentials made by hand stay.

## More plugins

Plugins are part of the image, so every server that uses it has the same ones. For more, build your own image:

```dockerfile
FROM quay.io/hygorhernane/jenkins:2.580.3-2
ADD --checksum=sha256:<checksum> --chmod=644 https://updates.jenkins.io/download/plugins/slack/<version>/slack.hpi /opt/jenkins/plugins/slack.jpi
```

or change `plugins.txt` in [ocp-images](https://github.com/hygorhernane/ocp-images) and run `hack/jenkins-plugins.sh`,
which also finds the plugins that the new ones need. Plugins installed in the web pages are gone after a restart.

## Updates and uninstall

`helm upgrade` to a newer chart brings the new Jenkins and its plugins together. Make a backup first: Jenkins cannot go
back to an older version on newer data, and the image refuses to try. `helm uninstall` keeps the claim with the data
and the Secret with the passwords.

## Tested on

OpenShift 5.0 (one node, Ceph block storage), Jenkins 2.580.3, December 2026. Besides `helm test`, which runs a real build:

| Test | Result |
|---|---|
| Strangers on the pages, the API and the metrics | Refused (403) |
| Demo pipeline: build, tests at the same time, stored result | Passes, 3 of 3 tests reported |
| Metrics with their own password | 1,438 values; that user can do nothing else |
| Restart | Jobs and history kept |
| Older Jenkins on newer data | Refused with a clear message |
| Sign-in with OpenID Connect (Dex), administrator by group | Works |
| Builds in a namespace of their own | Pod runs there, with no rights in the cluster |
| Company certificate authority | Trusted by the sign-in and inside a build |

Not tested yet: several nodes, plain Kubernetes, `credentialsFromSecrets`, traces to a real collector.

## Not in this version

High availability (open-source Jenkins has none), agents outside the cluster over TCP (they can connect with WebSocket),
Windows agents, SAML and LDAP from the values (possible with your own image and `jenkins.config`), backup objects.
