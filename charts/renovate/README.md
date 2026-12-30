# Renovate

[Renovate](https://docs.renovatebot.com) looks through your Git projects for old versions of images, charts, libraries and
pipelines, and opens a merge request for each new one. For OpenShift and Kubernetes. Runs under OpenShift's default
`restricted-v2` policy with no extra permissions: any user ID, no capabilities, read-only root filesystem.

- **Runs, works, ends.** A scheduled job; nothing listens and nobody can connect to it.
- **Works with** GitHub, GitLab, Gitea, Forgejo, Bitbucket, Azure DevOps and others.
- **No password in Git.** The token and all passwords come from Secrets, also those inside Renovate's own settings.
- **Says how it went.** The last line of the log is a summary, and alerts tell you when a run failed or none was good for hours.
- **Optional:** alerts, a Grafana dashboard, a cache on a volume or in Valkey, and a demo without a Git server.

## First look, without a Git server

```sh
helm install look renovate --repo https://hygorhernane.github.io/ocp-charts --version 0.1.0 --set demo.enabled=true
kubectl logs -f -l app.kubernetes.io/instance=look,app.kubernetes.io/component=demo
```

After about a minute it prints which versions in a small example project are old. It needs the internet.

## Install

1. At your Git server make an account for Renovate, let it write in the projects it shall look after, and make an access token.
   Rights of the token: GitLab `api`, `read_user`, `write_repository`; Forgejo and Gitea: write `repository` and `issue`,
   read `user`, `organization` and `misc`; GitHub: `repo` and `workflow`.
2. Put the token into a Secret and install:

```sh
kubectl create secret generic renovate --from-file=renovate-token=token.txt
helm install updates renovate --repo https://hygorhernane.github.io/ocp-charts --version 0.1.0 \
  --set renovate.platform=forgejo --set renovate.endpoint=https://git.example.com/api/v1/ \
  --set renovate.existingSecret=renovate --set 'renovate.repositories={team/shop,team/web}'
helm test updates      # does the Git server know the token?
```

The first merge request in each project only proposes a settings file. Once it is merged, the new versions follow.

## Main options

| Key | Default | Meaning |
|---|---|---|
| `renovate.platform`, `renovate.endpoint` | `gitlab` | Kind of Git server, and the address of its API |
| `renovate.existingSecret` | required | Keys `renovate-token` and, optional, `github-com-token` for release notes |
| `renovate.repositories` | `[]` | The projects |
| `renovate.autodiscover`, `renovate.autodiscoverFilter` | `false` | Instead: every project in which the account may write |
| `renovate.dryRun` | off | `full`: only say what it would do |
| `renovate.onboarding`, `renovate.requireConfig` | `true`, `required` | Ask each project first. `false` and `optional`: start at once |
| `renovate.config` | `{}` | Any setting of Renovate by its own name, for all projects |
| `renovate.variables.existingSecret` | | `$(NAME)` in `config` becomes the key `NAME` of this Secret |
| `schedule`, `timezone` | hourly, UTC | When it runs |
| `cache.mode`, `persistence.cache.enabled` | off | Remember what was looked up, in Valkey or on a volume |
| `trustedCA.*` | off | Your company's certificate authorities |
| `monitoring.*` | off | Alerts, dashboard |

All options: `values.yaml`, checked by `values.schema.json`.

## Production

```yaml
size: medium
schedule: "*/30 6-20 * * 1-5"
timezone: Europe/Lisbon
renovate:
  platform: gitlab
  endpoint: https://gitlab.example.com/api/v4/
  existingSecret: renovate
  autodiscover: true
  autodiscoverFilter: ["platform/*"]
  gitAuthor: Renovate <renovate@example.com>
  config:
    extends: ["config:recommended"]
    minimumReleaseAge: 3 days                      # let others find the worst mistakes first
    hostRules:
      - {matchHost: registry.example.com, username: reader, password: $(REGISTRY_PASSWORD)}
  variables: {existingSecret: renovate-variables}
cache:
  mode: external
  external: {host: valkey.example.com, tls: true, existingSecret: renovate-cache}      # key cache-password
trustedCA: {openshift: true}
monitoring: {rules: {enabled: true, hoursWithoutSuccess: 72}}      # 72: nothing runs at the weekend
```

- **Run it now:** `kubectl create job --from=cronjob/updates-renovate first-run`.
- **Behind a proxy:** a ConfigMap with `HTTPS_PROXY` and `NO_PROXY`, named in `renovate.envFrom`.
- **Lock files:** Renovate changes version numbers in files by itself. A lock file that needs another program (npm, Go,
  Composer, Maven wrapper) is not renewed, because the image has no such programs; the merge request then says so. With
  `renovate.config.skipArtifactsUpdate: true` it does not even try, and your pipeline can renew the file.
- **Many projects:** raise `size`, `persistence.workspace.size` and `timeoutMinutes`. Two runs never overlap.
- **Argo CD and other GitOps tools** work without special settings: the chart generates no passwords.

`helm uninstall` removes everything but your Secrets. Merge requests stay.

## Tested on

OpenShift 5.0, one node, 2026-12-29, with the chart `forgejo` of this catalog as Git server.

| What | Result |
|---|---|
| The demo | Finds 5 old versions in 26 s; `restricted-v2`, read-only root |
| All projects of an account, authority of its own, Valkey as cache, a password from `renovate.variables` | One merge request with proposed settings; the project the account may not see is left alone; the token is not in the log |
| Without asking first | One merge request for each of the 6 new versions; a second run opens none twice |
| Wrong token; unknown `$(NAME)` | The run fails and its last line says why; `helm test` finds the wrong token too |
| Alerts | "Run failed" fires after the first failed run; "no good run" was seen waiting for its hour |

Not tested: plain Kubernetes, other Git servers than Forgejo, the cache on a volume, `openshift: true` with a real proxy.

## Not in this version

Renovate's web hooks (a reaction at once instead of a schedule), signing of commits, and sign-in as a GitHub App.
