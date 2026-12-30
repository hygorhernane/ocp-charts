# OpenProject

[OpenProject](https://www.openproject.org) Community edition for OpenShift and Kubernetes: projects, tasks, Gantt
charts, boards, meetings and documents that people write together. Runs under OpenShift's default `restricted-v2` policy
with no extra permissions: any user ID, no capabilities, read-only root filesystem.

- **Complete.** Web pods, a worker for background jobs, PostgreSQL, memcached and the server for writing documents
  together, behind one address.
- **Installs and updates itself.** A Job makes the database with example projects and the first administrator, and
  updates it when the image is newer.
- **Closed by default.** Only the web pages and the document server can be reached. PostgreSQL and memcached accept only
  OpenProject's pods.

## Install

```sh
helm install my-projects openproject --repo https://hygorhernane.github.io/ocp-charts --version 0.1.0 \
  --set exposure.host=projects.apps.example.com --set openproject.admin.email=me@example.com \
  --set openproject.language=pt-BR
kubectl get secret my-projects-openproject -o jsonpath='{.data.admin-password}' | base64 -d   # password of the user admin
helm test my-projects
```

The host and the e-mail address are required. Use HTTPS. On OpenShift the Route does this. On plain Kubernetes also set
`podSecurityContext.fsGroup=65532` and, for the Ingress, `exposure.ingress.className` and
`exposure.ingress.tlsSecretName`.

## Main options

| Key | Default | Meaning |
|---|---|---|
| `image.tag`, `collaboration.image.tag` | `18.0.3` | OpenProject version: always change both |
| `size`, `workers` | `small` | Resources and web processes: small 2, medium 3, large 6 |
| `ha.enabled`, `autoscaling.enabled` | `false` | More web replicas, fixed or by CPU use |
| `openproject.language`, `admin.*` | `en` | The first install uses them for the administrator and the examples |
| `openproject.siteTitle`, `timezone`, `maxUploadSizeMB` | `OpenProject`, `Etc/UTC`, `100` | Always applied |
| `openproject.settings` | `{}` | Any other setting of OpenProject by its name |
| `openproject.existingSecret` | empty | Your own `secret-key` and `collaboration-secret` |
| `openproject.smtp.*` | off | Mail server |
| `collaboration.enabled` | `true` | Writing documents together, at `/hocuspocus` of the same address |
| `database.mode`, `cache.mode` | `bundled` | `external` for your own PostgreSQL or memcached |
| `persistence.data.*` | 10Gi, ReadWriteOnce | Attachments; more than one replica needs `ReadWriteMany` |
| `exposure.type` | `auto` | Route on OpenShift, Ingress elsewhere |

All options: `values.yaml`, checked by `values.schema.json`.

```yaml
openproject:
  settings: {login_required: true, self_registration: 0}
```

A setting given in the values cannot be changed in the administration pages any more.

## Production

```yaml
size: medium
ha: {enabled: true}
exposure: {host: projects.example.com}
persistence:
  data: {accessMode: ReadWriteMany, storageClass: ocs-storagecluster-cephfs, size: 100Gi}
database:
  mode: external
  external: {host: postgresql.example.com, existingSecret: openproject-db}   # key db-password
openproject:
  existingSecret: openproject-keys                                           # keys secret-key, collaboration-secret
  admin: {email: me@example.com, existingSecret: openproject-admin}          # key admin-password
```

The included PostgreSQL is one pod with no backups: fine for tests and small sites, not for production. **Back up** the
database, the data volume with the attachments, and the `secret-key`.

The document server always runs once, because everyone who writes in a document must meet in the same process. When its
pod is replaced, open documents connect again.

**Argo CD and other GitOps tools:** set the `existingSecret` options. They only render the chart, so a generated
password would change on every sync.

## Updates

Back up first: OpenProject cannot go back to an older version. Then change both image tags (or the chart version) and
run `helm upgrade`. If the new version changes the database, visitors see "This site is being updated" meanwhile;
otherwise the pods are replaced one by one and the site stays open. An image older than the database is refused.

## Uninstall

`helm uninstall` keeps the data volumes and the Secret with the passwords, so installing again with the same name brings
the site back. To remove everything, delete them too. For the release `my-projects` they are the claims
`my-projects-openproject-data` and `data-my-projects-openproject-db-0`, and the Secret `my-projects-openproject`. Delete
the `helm test` pod first if there is one: it holds the volume. Wait until the old claims are really gone before you
install under the same name again.

## Tested on

OpenShift Local 5.0 with the included services, one and two replicas, and with an outside PostgreSQL 16 and memcached;
the update from 17.6 to 18.0 with everything intact (closed for about a minute); data kept over a reinstall; an older
image refused while the site goes on; projects, tasks and attachments over the API and in the pages, in Portuguese; one
person writing in a document while another one reads it; a web pod deleted under load with no failed request; mail
through a server with sign-in. The shared volume was a local folder.

Not tested: CephFS, attachments in S3, autoscaling under load, an update stopped half way, plain Kubernetes (only
rendered).

## Not in this version

Sign-in with OIDC, SAML or LDAP from the values (use `openproject.settings` or the administration pages), S3 for
attachments, repositories (Git, Subversion), the 3D building models (BIM), metrics, backup objects.
