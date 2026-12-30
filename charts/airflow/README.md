# Apache Airflow

[Apache Airflow](https://airflow.apache.org), the open-source platform to write, schedule and watch workflows in
Python, for OpenShift and Kubernetes. Runs under OpenShift's default `restricted-v2` policy with no extra permissions:
any user ID, no capabilities, read-only root filesystem.

- **Three ways to run tasks**, with one option: in the scheduler (`local`), in worker pods that are always there
  (`celery`), or every task in a pod of its own (`kubernetes`).
- **Workflows from Git**, from a volume, or from your own image. Private repositories work over HTTPS and SSH.
- **Closed by default.** Generated passwords, no example workflows, no open pages. Each part of Airflow gets only the
  keys it needs; pods that run workflows have neither the database password nor the key of the stored passwords.
- **Company sign-in** (OpenID Connect) with roles by group.
- **Optional:** logs in S3, metrics, alerts, a Grafana dashboard, traces of every run, two of every important part, and
  a demo.

## Install

```sh
helm install my-airflow airflow --repo https://hygorhernane.github.io/ocp-charts --version 0.1.0 \
  --set exposure.host=airflow.apps.example.com
helm test my-airflow      # checks all parts, the sign-in, and with the demo runs a workflow
```

For a first look add `--set demo.enabled=true`: a small workflow that runs every ten minutes.
On plain Kubernetes also set `podSecurityContext.fsGroup=65532`.

```sh
kubectl get secret my-airflow -o jsonpath='{.data.admin-password}' | base64 -d      # user: admin
```

## Main options

| Key | Default | Meaning |
|---|---|---|
| `exposure.host` | required | Public name; a Route on OpenShift, an Ingress elsewhere |
| `executor` | `local` | Where tasks run: `local`, `celery` or `kubernetes` |
| `size` | `small` | Memory of the parts and how many tasks run at the same time |
| `dags.git.*` | off | Repository, branch, folder and Secret of your workflows |
| `dags.existingClaim` | | A volume with your workflows |
| `auth.type`, `auth.oidc.*` | `local` | `oidc`: sign-in with Keycloak, Entra ID and others; groups decide who may do what |
| `auth.authenticated` | `viewer` | Role of everybody who signs in: `none`, `viewer` or `user` |
| `objectStorage.*` | off | Logs in S3; needed with `kubernetes`, advised for production |
| `database.mode`, `database.external.*` | `bundled` | `external`: your own PostgreSQL |
| `worker.replicaCount`, `worker.concurrency` | 2, 8 | With `celery`: pods, and tasks in each |
| `airflow.config` | `{}` | Any setting of `airflow.cfg` |
| `airflow.envFrom` | `[]` | Secrets with `AIRFLOW_CONN_<name>` and `AIRFLOW_VAR_<name>` |
| `cleanup.*` | off | Removes old runs from the database every week |
| `trustedCA.*` | off | Your company's certificate authorities |
| `ha.enabled` | `false` | Two web pages, schedulers, triggerers and workers, spread over the nodes |
| `monitoring.*`, `tracing.otlp.endpoint` | off | Metrics, alerts, dashboard, traces |

All options: `values.yaml`, checked by `values.schema.json`.

## Production

```yaml
size: medium
executor: kubernetes
exposure: {host: airflow.example.com}
airflow:
  existingSecret: airflow-keys                   # fernet-key, jwt-secret, api-secret-key
auth:
  type: oidc
  oidc:
    issuer: https://sso.example.com/realms/main
    existingSecret: airflow-oidc                 # oidc-client-secret
    adminGroups: [platform]
    userGroups: [data-team]
dags:
  git: {enabled: true, url: https://git.example.com/data/dags.git, subdir: dags, existingSecret: airflow-git}
objectStorage: {enabled: true, endpoint: https://s3.example.com, bucket: airflow, existingSecret: airflow-s3}
database:
  mode: external
  external: {host: postgresql.example.com, sslMode: require, existingSecret: airflow-db}
ha: {enabled: true}
cleanup: {enabled: true}
monitoring:
  exporter: {enabled: true}
  serviceMonitor: {enabled: true}
  rules: {enabled: true}
  dashboards: {enabled: true}
```

- **Keys:** make the three values of `airflow.existingSecret` yourself and keep a copy.
  `python3 -c "import base64,os; print(base64.urlsafe_b64encode(os.urandom(32)).decode())"` gives a good value for each.
  Without `fernet-key`, stored passwords cannot be read after a restore.
- **Sign-in service:** the redirect address to allow there is `https://<host>/auth/oauth-authorized/oidc`.
- **Who may write workflows** may run any program in the pods of the tasks. Give write access to that repository only to
  people you trust with them. `worker.startPods` also lets workflows start pods in this namespace, and those can use its
  Secrets.
- **The bundled PostgreSQL and queue** are one pod each, without copies. For production use your own.
- **One dagProcessor is enough**, even with `ha.enabled`: two can stumble over a new workflow, and known workflows go on
  while it restarts.
- **Backup:** the database, the Secret with the keys, and the bucket with the logs.
- **Argo CD and other GitOps tools:** set `airflow.existingSecret` and `airflow.admin.existingSecret`. They only render
  the chart, so generated values would change on every sync.

## Your own Python packages

Build an image on top of ours, and name it in `image.*`; all parts use the same one. Our image has no `pip`, so the
packages are installed in a build step. `requirements.txt` holds your packages with their versions.

```dockerfile
FROM quay.io/hygorhernane/airflow:3.4.1-3 AS airflow

FROM registry.access.redhat.com/hi/python:3.13-builder AS packages
USER 0
COPY --from=airflow /opt/airflow-venv /opt/airflow-venv
COPY requirements.txt /tmp/
RUN python3 -m pip --python /opt/airflow-venv/bin/python install --no-cache-dir -r /tmp/requirements.txt apache-airflow==3.4.1

FROM quay.io/hygorhernane/airflow:3.4.1-3
COPY --from=packages /opt/airflow-venv /opt/airflow-venv
COPY dags/ /opt/airflow/dags/
```

## Updates and uninstall

`helm upgrade` to a newer chart: a Job updates the database, and the new pods wait for it. Tasks that run at that moment
are started again if their workflow allows retries. Make a backup of the database first. `helm uninstall` keeps the claims
and the Secret with the keys.

## Tested on

OpenShift 5.0 (one node, OpenShift Data Foundation storage), under `restricted-v2`, 2026-12-29:

| Form | What was checked |
|---|---|
| Tasks in the scheduler, demo, metrics | Install in about a minute; strangers and wrong passwords refused; the demo workflow runs and its log can be read; the same after a restart; an update in place keeps the history |
| Tasks in workers, two of each part, workflows from a private Git server | A workflow from Git runs; clean-up of old records; workers stop within seconds, also without their queue; a task sees no database password |
| Tasks in pods of their own, external database, logs in S3 (Ceph), company sign-in (Dex) with a company certificate authority | The demo workflow runs in pods of its own; logs land in the bucket; a member of the administrators' group gets all menus |

Not tested yet: plain Kubernetes, clusters with several nodes, alerts and the dashboard with a live Prometheus, traces,
Git over SSH.

## Not in this version

SAML and LDAP from the values, KEDA (workers by the length of the queue), other databases than PostgreSQL, logs in Azure
or Google storage (possible with `airflow.config` and your own image), backup objects.
