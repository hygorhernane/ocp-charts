# CKAN

[CKAN](https://ckan.org) open-data portals for OpenShift and Kubernetes: publish datasets, and let people search and
download them. Runs under OpenShift's default `restricted-v2` policy with no extra permissions: any user ID, no
capabilities, read-only root filesystem.

- **Complete.** Web pods, a worker for background jobs, PostgreSQL, Solr for the search and Valkey for the queue. Each
  of the last three can be your own service.
- **Installs and updates itself.** A Job makes the database and the first administrator, runs the database updates of
  CKAN and its plugins, and fills the search index when it misses something.
- **Closed by default.** PostgreSQL, Solr and Valkey accept only CKAN's pods.

## Install

```sh
helm install my-data ckan --repo https://hygorhernane.github.io/ocp-charts --version 0.1.0 \
  --set exposure.host=data.apps.example.com --set ckan.admin.email=me@example.com \
  --set ckan.siteTitle="Open data of our city" --set ckan.language=pt_BR
kubectl get secret my-data-ckan -o jsonpath='{.data.admin-password}' | base64 -d   # password of the user admin
helm test my-data
```

The host and the e-mail address are required. Use HTTPS. On OpenShift the Route does this. On plain Kubernetes also set
`podSecurityContext.fsGroup=65532` and, for the Ingress, `exposure.ingress.className` and
`exposure.ingress.tlsSecretName`.

## Main options

| Key | Default | Meaning |
|---|---|---|
| `image.tag` | `2.12.2` | CKAN version |
| `size`, `workers` | `small` | Resources and web processes: small 2, medium 4, large 8 |
| `ha.enabled`, `autoscaling.enabled` | `false` | More web replicas, fixed or by CPU use |
| `ckan.siteTitle`, `siteDescription`, `language`, `timezone` | `Open data`, `en`, `UTC` | How the portal presents itself |
| `ckan.admin.*` | `admin` | Used once, on the first install |
| `ckan.existingSecret` | empty | Your own `secret-key`; the chart makes one otherwise |
| `ckan.plugins` | activity, text and image view | Plugins of CKAN or of your own image |
| `ckan.config` | `{}` | Any option of `ckan.ini` |
| `ckan.maxUploadSizeMB`, `requestTimeoutSeconds` | `100`, `120` | Limits of uploads and slow pages |
| `ckan.smtp.*` | off | Mail server (STARTTLS or none) |
| `database.mode`, `cache.mode`, `search.mode` | `bundled` | `external` for your own PostgreSQL, Valkey or Redis, Solr |
| `persistence.data.*` | ReadWriteOnce | Uploaded files; more than one replica needs `ReadWriteMany` |
| `exposure.type` | `auto` | Route on OpenShift, Ingress elsewhere |

All options: `values.yaml`, checked by `values.schema.json`.

**Extensions.** Build an image `FROM` ours that installs the extension with `pip`, then name its plugins:

```yaml
image: {registry: registry.example.com, repository: open-data/ckan, tag: 2.12.2-1}
ckan:
  plugins: [activity, text_view, image_view, my_plugin]
```

**Your own Solr** needs a core with the schema of this CKAN version: `/opt/ckan/solr/schema.xml` in the image. The
included Solr gets it by itself and starts a new index when the schema changes.

## Production

```yaml
size: medium
ha: {enabled: true}
exposure: {host: data.example.com}
persistence:
  data: {accessMode: ReadWriteMany, storageClass: ocs-storagecluster-cephfs, size: 100Gi}
database:
  mode: external
  external: {host: postgresql.example.com, existingSecret: ckan-db}        # key db-password
ckan:
  existingSecret: ckan-key                                                 # key secret-key
  admin: {email: me@example.com, existingSecret: ckan-admin}               # key admin-password
```

The included PostgreSQL is one pod with no backups: fine for tests and small sites, not for production. **Back up** the
database, the data volume with the uploaded files, and the `secret-key`: without it, API tokens stop working. The search
index needs no backup.

**Argo CD and other GitOps tools:** set the `existingSecret` options. They only render the chart, so a generated
password would change on every sync.

## Updates

Back up first: CKAN cannot go back to an older version. Then change `image.tag` (or the chart version) and run `helm
upgrade`. If the new version changes the database, visitors see "This site is being updated" meanwhile; otherwise the
pods are replaced one by one and the site stays open. An image older than the database is refused.

## Uninstall

`helm uninstall` keeps the data volumes and the Secret with the passwords, so installing again with the same name brings
the site back. To remove everything, delete them too. For the release `my-data` they are the claims `my-data-ckan-data`,
`data-my-data-ckan-db-0` and `data-my-data-ckan-search-0`, and the Secret `my-data-ckan`. Delete the `helm test` pod
first if there is one: it holds the volume. Wait until the old claims are really gone before you install under the same
name again.

## Tested on

OpenShift Local 5.0 with the included services, one and two replicas, and with an outside PostgreSQL 16, Valkey and
Solr; the update from 2.11.8 to 2.12.2 with datasets and files intact (29 seconds); data kept over a reinstall; an older
image refused while the site goes on; organisations, datasets and files over the API, then found and downloaded by a
visitor; background jobs; 755 pages and 199 new datasets while a web pod was deleted, none failed; mail through a server
with sign-in. The shared volume was a local folder.

Not tested: CephFS, autoscaling under load, an update stopped half way, extensions, large catalogues, plain Kubernetes
(only rendered).

## Not in this version

The DataStore with its table previews and data API, the DataPusher, harvesting from other portals, e-mail digests,
metrics, backup objects.
