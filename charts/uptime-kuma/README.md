# Uptime Kuma

[Uptime Kuma](https://uptime.kuma.pet) watches web pages, services, databases and certificates, tells you when one is down,
and shows status pages, for OpenShift and Kubernetes. Runs under OpenShift's default `restricted-v2` policy with no extra
permissions: any user ID, no capabilities, read-only root filesystem, no shell in the image.

- **No open door.** A fresh Uptime Kuma gives the first visitor the administrator's account. Here it is made before the
  page can be reached, with a generated password.
- **Monitors from the values.** Monitors, groups, tags, notifications and status pages can be written down, checked in Git
  and rolled out with Helm or Argo CD. Passwords stay in a Secret.
- **SQLite or your own MariaDB**, with a checked certificate.
- **Your own certificate authorities**, also those of the OpenShift cluster.
- **Optional:** numbers for Prometheus, alerts, a Grafana dashboard, and a demo.

## Install

```sh
helm install my-kuma uptime-kuma --repo https://hygorhernane.github.io/ocp-charts --version 0.1.0 \
  --set exposure.host=status.apps.example.com
helm test my-kuma
```

For a first look add `--set demo.enabled=true`: a small shop to watch, with a payment service that is broken on purpose, and
its status page at `/status/demo`. On plain Kubernetes also set `podSecurityContext.fsGroup=65532`.

```sh
kubectl get secret my-kuma-uptime-kuma -o jsonpath='{.data.admin-password}' | base64 -d      # user: admin
```

## Main options

| Key | Default | Meaning |
|---|---|---|
| `exposure.host` | required | Public name |
| `size` | `small` | Memory: small 512 Mi (about 50 monitors), medium 1 Gi, large 2 Gi |
| `kuma.monitors`, `kuma.notifications`, `kuma.statusPages` | `[]` | What to watch, whom to tell, what everybody can see |
| `kuma.variables.existingSecret` | | `$(NAME)` in these lists becomes the key `NAME` of this Secret |
| `kuma.settings` | `{}` | Uptime Kuma's general settings by their own names |
| `kuma.timezone` | | Times on the pages; empty: that of the first browser |
| `database.mode`, `database.external.*` | `sqlite` | `external`: a MariaDB of yours, for hundreds of monitors |
| `trustedCA.*` | off | Certificate authorities of your own |
| `monitoring.*` | off | Numbers for Prometheus, alerts, dashboard |

All options: `values.yaml`, checked by `values.schema.json`.

## Production

```yaml
size: medium
exposure: {host: status.example.com}
kuma:
  admin: {existingSecret: kuma-admin}                # keys admin-user and admin-password
  timezone: America/Sao_Paulo
  variables: {existingSecret: kuma-variables}        # keys MAIL_PASSWORD and DB_PASSWORD
  notifications:
    - {name: Operations, type: smtp, isDefault: true, smtpHost: mail.example.com, smtpPort: 587, smtpUsername: kuma,
       smtpPassword: $(MAIL_PASSWORD), smtpFrom: kuma@example.com, smtpTo: operations@example.com}
  monitors:
    - {name: Shop, type: http, url: "https://shop.example.com/", maxretries: 2, expiryNotification: true, group: Customers, tags: {team: web}}
    - {name: Shop database, type: postgres, databaseConnectionString: "postgres://watcher:$(DB_PASSWORD)@shop-db.shop.svc/shop",
       databaseQuery: SELECT 1, group: Inside}
  statusPages:
    - {slug: public, title: Our services, groups: [{name: Customers, monitors: [Shop]}]}
  settings: {entryPage: statusPage-public}           # visitors see the status page first
trustedCA: {openshift: true}
monitoring: {serviceMonitor: {enabled: true}, rules: {enabled: true}}
```

**The names of the fields.** A monitor or a notification takes every field that Uptime Kuma has, by its own name. To find
them, make one in the web page, and let the chart's export print it, ready to paste into the values:

```sh
kubectl exec my-kuma-uptime-kuma-0 -- node /scripts/export.js > my-monitors.yaml
```

It prints everything that is there now, so it also moves an installation made by hand into Git. Passwords are left out: each
one appears as `$(NAME)`, for the Secret of `kuma.variables`.

**Who wins.** `name` identifies a monitor and a notification, `slug` a status page. What is in the values is set again at every
start, so a change to it in the web page lasts until the next one. What you make only in the web page stays as it is. A
monitor taken out of the values stays too; delete it in the web page.

**The password.** The Secret wins at every start as well. To change it, change the Secret and restart the pod. That also
helps when the password was forgotten. A second factor (2FA) stays on.

**Good to know**

- **One pod, always.** Two would check everything twice. An update is a break of about half a minute without checks.
- **Networks:** the services to watch must let this pod in. From inside the cluster, watch the public address to include the
  router, or the Service's address to leave it out.
- **A key for programs (API key) made in the web page** closes the numbers for the administrator's password, and Prometheus
  gets no more. That is how Uptime Kuma works; leave `serviceMonitor` off then, or do without keys.
- **SQLite needs block storage.** It is not safe on NFS or CephFS.
- **`database.mode` cannot be changed later**; the chart refuses, because the new database would be empty.
- **With `database.mode: external`** Uptime Kuma writes the database password to a file on its volume.
- **Argo CD and other GitOps tools:** set `kuma.admin.existingSecret`. They only render the chart, so a generated password
  would change on every sync.
- **Backup:** a snapshot of the volume, or your MariaDB's backup, and the Secret.

`helm uninstall` keeps the volume and the Secret.

## Tested on

OpenShift 5.0, one node, Ceph block storage, 2026-12-29. `helm test` passed in every form below.

| What | Result |
|---|---|
| The demo; and the full form: MariaDB outside with an encrypted connection and an authority of its own, passwords from a Secret, mail, status page as start page | Works, `restricted-v2`, read-only root, no restarts |
| Strangers | See only the status page; the numbers ask for a password; plain HTTP is sent to HTTPS |
| Monitor changed, deleted and added in the web page, password changed there, then a restart | What is in the values and the Secret is back, what was added stays, the history too. Break: 26 s |
| Values changed: other group, tags, interval, a paused monitor woken up | Taken over, history kept |
| A service stops | The mail arrives; the alert appears in OpenShift |
| Export of an installation, put into a new one | The same monitors and pages |
| Mistakes: unknown variable, notification or monitor; another kind of database on the same volume | The new version does not start and says why; nothing is lost |

The alert "monitor down" was seen waiting for its five minutes, not yet as sent. Not tested: plain Kubernetes, PostgreSQL
monitors, notifications other than mail.

## Not in this version

Maintenance windows, proxies, Docker hosts and API keys from the values (make them in the web page). Not in the image: the
browser engine (`real-browser` monitors), Apprise notifications, and ping, for which OpenShift gives containers no right.
