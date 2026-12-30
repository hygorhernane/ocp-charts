# Nextcloud

[Nextcloud](https://nextcloud.com) for OpenShift and Kubernetes: files, calendars, contacts and, as an option, office
documents in the browser with Collabora Online. Runs under OpenShift's default `restricted-v2` policy with no extra
permissions: any user ID, no capabilities, read-only root filesystem.

- **Installs and upgrades itself.** A Job installs Nextcloud on an empty database and upgrades it when the image is
  newer. The web pods start only when that Job is done, and `helm upgrade` with new options applies them.
- **Closed by default.** The web installer, configuration, data folder and logs cannot be reached from outside. The
  database and the cache accept only Nextcloud's pods.
- **Your database or the included one.** PostgreSQL is included; PostgreSQL, MariaDB and MySQL servers of your own work too.
- **More than one replica.** Sessions and file locks are in Valkey, so people stay signed in when a pod goes away.

## Install

```sh
helm install my-cloud nextcloud --repo https://hygorhernane.github.io/ocp-charts --version 0.1.0 --set exposure.host=cloud.apps.example.com
```

The first install takes about a minute plus image download. Then sign in as `admin`:

```sh
kubectl get secret my-cloud-nextcloud -o jsonpath='{.data.admin-password}' | base64 -d
helm test my-cloud        # right after an install it may wait a moment for the first background job
```

Use HTTPS. On OpenShift the Route does this. On plain Kubernetes also set `podSecurityContext.fsGroup=65532` and, for the
Ingress, `exposure.ingress.className` and `exposure.ingress.tlsSecretName`, and raise its limits for body size and time.

## Main options

| Key | Default | Meaning |
|---|---|---|
| `image.tag` | `35.0.4` | Nextcloud version |
| `size` | `small` | PHP resources and workers: small, medium, large |
| `ha.enabled` | `false` | 2 or more web replicas, disruption budget, spread over nodes |
| `autoscaling.enabled` | `false` | Web replicas follow CPU use |
| `nextcloud.admin.*` | `admin` | Used once, on the first install |
| `nextcloud.language`, `nextcloud.phoneRegion` | `en`, empty | For people who have not chosen one |
| `nextcloud.apps`, `nextcloud.appsDisabled` | `[]` | Apps to have on or off; missing ones come from the app store |
| `nextcloud.settings` | `{}` | Settings of Nextcloud and its apps, as `app/name` |
| `nextcloud.config` | `{}` | Options of `config.php` |
| `nextcloud.smtp.*` | off | Mail server |
| `nextcloud.trustedProxies` | `[]` | Load balancers in front of the router, so the visitor's address is right |
| `collabora.enabled`, `collabora.host` | off | Collabora Online, on its own host name |
| `php.uploadMaxSize` | `16G` | Largest single upload |
| `database.mode`, `database.type` | `bundled`, `postgresql` | `external` for your own postgresql, mariadb or mysql |
| `cache.mode` | `bundled` | `external` for your own Valkey or Redis, `none` only with one replica |
| `persistence.data.*` | see `values.yaml` | Files, `config.php`, apps; more than one replica needs `ReadWriteMany` |
| `exposure.type` | `auto` | Route on OpenShift, Ingress elsewhere |
| `networkPolicy.enabled` | `true` | Only the web ports are open |

All options: `values.yaml`, checked by `values.schema.json`.

```yaml
nextcloud:
  language: pt_BR
  phoneRegion: BR
  apps: [calendar, contacts]
  settings: {core/shareapi_allow_links: "no"}
  config: {trashbin_retention_obligation: "auto, 30"}
```

What is in these options wins over a change made in the web interface. An option of `nextcloud.config` that you take out
again goes back to Nextcloud's default; an app or setting you take out stays as it is.

## Office documents

```yaml
collabora: {enabled: true, host: office.apps.example.com}
```

The browser talks to Collabora at that host name. Collabora fetches and saves the files inside the cluster, and Nextcloud
refuses such requests from outside. Collabora runs as one pod: when it restarts, open documents are saved and closed.

## Production

```yaml
size: medium
ha: {enabled: true}
exposure: {host: cloud.example.com}
persistence:
  data: {accessMode: ReadWriteMany, storageClass: ocs-storagecluster-cephfs, size: 500Gi}
database:
  mode: external
  external: {host: postgresql.example.com, existingSecret: nextcloud-db}     # key db-password
nextcloud:
  admin: {existingSecret: nextcloud-admin}                                   # key admin-password
```

The included PostgreSQL is one pod with no backups: fine for tests and small sites, not for production.

**Back up both** the database and the data volume, at the same moment. `config/config.php` on the volume holds the
site's secret and salt: without it the database is of no use, and the setup Job refuses to start.

**Argo CD and other GitOps tools:** set the `existingSecret` options. They only render the chart, so a generated
password would change on every sync. With `collabora.enabled` its signing key would change too; this version has no
option for your own.

## Upgrades

Back up first: Nextcloud cannot go back to an older version. Go one major version at a time (34 to 35, not 33 to 35).
Then change `image.tag` (or the chart version) and run `helm upgrade`.

The Job first waits up to two and a half minutes for running background jobs, with the site open. During the upgrade
itself visitors get "This site is being updated", and the desktop and mobile apps see maintenance mode and try again
later. Apps from the app store are upgraded too; the ones without a version for the new Nextcloud are switched off.
A downgrade or a skipped major version is refused, and the running pods keep serving.

If an upgrade stops half way, the Job tries again and continues. If it keeps failing, the site stays closed:

```sh
kubectl logs -l app.kubernetes.io/instance=my-cloud,app.kubernetes.io/component=setup --tail=200
```

## Uninstall

`helm uninstall` keeps the data volumes and the Secret with the passwords, so installing again with the same name brings
the site back. To remove everything, delete them too. For the release `my-cloud` they are the claims
`my-cloud-nextcloud-data` and `data-my-cloud-nextcloud-db-0`, and the Secret `my-cloud-nextcloud`. Delete the `helm test`
pod first if there is one: it holds the volume.

## Tested on

OpenShift 5.0 (Kubernetes 1.36): included PostgreSQL 18 with one and two replicas, external MariaDB 10.11 without a cache;
upgrades from 34 to 35 with files, calendar and shares intact (closed for about 50 seconds on a small site); a web pod
deleted under load with no failed request; autoscaling; an install and an upgrade stopped half way; a refused downgrade;
data kept over a reinstall; mail; app store apps; a document opened in Collabora. On plain Kubernetes the chart is only
rendered so far, not installed. PostgreSQL and MySQL servers of your own are supported by Nextcloud, but not tested here.

## Not in this version

S3 as primary storage, push notifications (`notify_push`), the preview service (imaginary), Talk's servers, metrics,
backup objects, a PostgreSQL operator, more than one Collabora pod.
