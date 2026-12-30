# MLflow

[MLflow](https://mlflow.org), the place where teams keep machine learning experiments, models and traces of AI applications, with
PostgreSQL, for OpenShift and Kubernetes. Runs under OpenShift's default `restricted-v2` policy with no extra permissions: any user ID,
no capabilities, read-only root filesystem.

- **Never open.** Upstream starts without any sign-in. Here every request needs an account, and by default people only see what is
  theirs or what somebody permitted (`auth.defaultPermission`).
- **Company sign-in for people, accounts for programs.** With OpenID Connect, people use your sign-in service; one group enters, another
  administrates. Training jobs keep using a name and a password, declared in the values with the password in a Secret.
- **Files through MLflow.** Models and pictures go to a volume or into a bucket. Programs never see the keys of the bucket.
- **Own encryption key.** Keys of AI services that people store in MLflow are encrypted with a generated key. Without one, MLflow uses a
  key that everybody can read in its source code.
- **Tables made and updated before the start**, by one pod at a time, also with several pods.
- **Optional:** several pods, metrics with a password that opens nothing else, alerts, a dashboard, and a demo.

## Install

For a first look, with an experiment, a model in the registry and a few AI traces:

```sh
helm install look mlflow --repo https://hygorhernane.github.io/ocp-charts --version 0.1.0 --set demo.enabled=true,exposure.host=mlflow.apps.example.com
helm test look      # closed without sign-in, keeps a run and a file
kubectl get secret look-mlflow -o jsonpath='{.data.admin-password}' | base64 -d      # user: admin
```

In a program, with the ordinary `mlflow` package:

```sh
export MLFLOW_TRACKING_URI=https://mlflow.apps.example.com      # in the cluster: http://look-mlflow.<namespace>.svc:5000
export MLFLOW_TRACKING_USERNAME=training MLFLOW_TRACKING_PASSWORD=...
```

On plain Kubernetes also set `podSecurityContext.fsGroup=65532`.

## Main options

| Key | Default | Meaning |
|---|---|---|
| `exposure.host` | required | The name of the page. MLflow refuses names that it does not know; more with `mlflow.allowedHosts` |
| `auth.type` | `local` | `local`: accounts of MLflow; `oidc`: people use the company sign-in |
| `auth.defaultPermission` | `NO_PERMISSIONS` | What people may do with the work of others: also `READ`, `USE`, `EDIT`, `MANAGE` |
| `auth.accounts` | `[]` | Accounts for programs: name, `existingSecret`, `admin` |
| `auth.oidc.allowedGroups`, `adminGroups` | `[]` | Who may enter, who administrates |
| `objectStorage.*` | off | A bucket for models and files; a Secret made by an ObjectBucketClaim fits |
| `database.*` | `bundled` | One PostgreSQL pod, or your own with `sslMode` |
| `ha.enabled`, `ha.replicas` | off, 2 | Several pods; needs the bucket, or a volume that several pods can use |
| `mlflow.jobs` | `false` | Work that MLflow does in the background, such as judging answers with an AI model |
| `mlflow.config`, `mlflow.envFrom` | `{}`, `[]` | Any setting of MLflow |
| `monitoring.*` | off | Metrics, alerts, dashboard |

All options: `values.yaml`, checked by `values.schema.json`.

## Production

`ci/production-values.yaml` is a complete example: two pods, PostgreSQL and bucket outside, company sign-in, an account for programs,
own certificate authorities, monitoring.

- **Sign-in with OpenID Connect:** permit the address `https://<host>/oauth2/callback` at your sign-in service, and let it send the groups
  (`auth.oidc.groupsClaim`; some services want `groups` in `auth.oidc.scopes`). People are known by their mail address, which must be
  verified. Names of accounts never contain `@`, so nobody can become an account by choosing a name.
- **Who left a group** keeps the old rights until the session ends (`auth.oidc.sessionHours`).
- **Passwords:** those of the administrator and of `auth.accounts` are set at every start as the Secret says. An account that you take out
  of the list stays in MLflow; delete it there.
- **Back up** the database, the files, and the Secret with `encryption-key` together.
- **Updates** change the tables of the database and cannot be undone: back up first.
- **Argo CD and other GitOps tools:** set `mlflow.existingSecret` and an external database. They only render the chart, so generated
  passwords would change on every sync.
- `helm uninstall` keeps the Secrets and the volumes.

## Tested on

OpenShift 5.0, one node, 2026-12-30.

| What | Result |
|---|---|
| Demo | Six runs, a model in the registry that loads again, traces; `helm test` passes |
| An ordinary program on another computer | Stores a run and a file of 30 MB, gets the same file back; a wrong password is refused |
| Default rights | A program's account does not see the administrator's experiments until `auth.defaultPermission=READ` |
| Two pods started at once, PostgreSQL with `verify-full`, bucket of OpenShift Data Foundation | One makes the tables, the other waits; every connection encrypted; files in the bucket |
| Company sign-in (Dex), four cases | Administrator by group; ordinary member; member of no permitted group refused; a person without any group is ordinary |
| Attacks | Invented headers with a name or group open nothing, in seven spellings, with and without a session; requests from a foreign page and to a foreign name are refused; the Assistant, which could run commands in the pod, is closed |
| A pod removed, then all replaced, while programs work | 120 of 120 requests answered; people stay signed in |
| Update in place, changed password of an account | Taken over at the start; the administrator's password stays |
| Background jobs | Need about 2.2 GiB of memory with two server processes |
| Metrics and alerts | Numbers arrive from both pods; alerts are loaded without errors; none was seen firing |

Not tested: plain Kubernetes, more than one node, Amazon S3 itself, the AI gateway with a real AI service, judging with `mlflow.jobs`, a large database update.

## Not in this version

A directory (LDAP), tokens of the sign-in service for programs, workspaces, MLflow's server for AI assistants (MCP), a bucket at Google or
Azure through options of their own, and trying an AI endpoint on the page itself with the company sign-in (programs call it with an account).
