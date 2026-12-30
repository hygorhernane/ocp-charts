# Odoo

[Odoo Community](https://www.odoo.com) (CRM, sales, invoicing, inventory, website and more) for OpenShift and
Kubernetes. Runs under OpenShift's default `restricted-v2` policy with no extra permissions: any user ID, no
capabilities, read-only root filesystem.

- **Installs and updates itself.** A Job installs Odoo with the modules you list, and updates modules when the image
  brings newer ones. Visitors see "Odoo is being updated" meanwhile. New web pods start only when that Job is done.
- **Closed by default.** No `admin`/`admin`: the password is generated. The database manager is off and its pages
  answer 404, session cookies are `Secure`, and the database accepts only Odoo's pods.
- **Live chat and notifications work.** The websocket has its own port, and the chart routes `/websocket` to it.
- **Scheduled actions in their own pod**, so mail and reminders do not slow the site down.

## Install

```sh
helm install my-odoo odoo --repo https://hygorhernane.github.io/ocp-charts --version 0.1.0 \
  --set exposure.host=odoo.apps.example.com \
  --set odoo.language=pt_BR --set odoo.country=BR --set 'odoo.modules={crm,sale_management}'
```

`exposure.host` is required: Odoo must know its public address. The first install takes 1 to 2 minutes, longer with
many modules. Then:

```sh
kubectl get secret my-odoo -o jsonpath='{.data.admin-password}' | base64 -d   # password of the user admin
helm test my-odoo
```

On plain Kubernetes also set `podSecurityContext.fsGroup=65532` and, for the Ingress, `exposure.ingress.className`
and `exposure.ingress.tlsSecretName`. Your Ingress controller must allow long requests, for example
`nginx.ingress.kubernetes.io/proxy-read-timeout: "600"` in `exposure.annotations`.

## Main options

| Key | Default | Meaning |
|---|---|---|
| `odoo.modules` | `[]` | Modules to install. Add more later and run `helm upgrade`; removing one from the list does not uninstall it |
| `odoo.language`, `odoo.country`, `odoo.timezone`, `odoo.admin.*` | `en_US`, none, `UTC`, `admin` | Used once, on the first install. The country also sets the currency |
| `odoo.parameters` | `{}` | System parameters, applied without a restart |
| `odoo.config` | `{}` | Options of `odoo.conf`; yours win over the chart's |
| `odoo.smtp.*` | off | Outgoing mail server |
| `size` | `small` | Memory and web workers per pod: small 3, medium 6, large 12 |
| `ha.enabled` | `false` | 2 or more web replicas, disruption budget, spread over nodes |
| `autoscaling.enabled` | `false` | Web replicas follow CPU use |
| `addons.paths` | `[]` | Folders in your image with your own add-ons; see below |
| `setup.updateModules` | `outdated` | `all` updates every module whenever the image changes |
| `database.mode` | `bundled` | `external` for your own PostgreSQL |
| `persistence.data.*` | 10Gi, ReadWriteOnce | Attachments and sessions; more than one replica needs `ReadWriteMany` |
| `exposure.type` | `auto` | Route on OpenShift, Ingress elsewhere |
| `networkPolicy.enabled` | `true` | Only the web ports are open; the database only to Odoo |

All options: `values.yaml`, checked by `values.schema.json`.

## Production

```yaml
size: medium
ha: {enabled: true}
exposure: {host: odoo.example.com}
persistence:
  data: {accessMode: ReadWriteMany, storageClass: ocs-storagecluster-cephfs, size: 50Gi}
database:
  mode: external
  external: {host: postgres.example.com, sslMode: require, existingSecret: odoo-db}   # key db-password
odoo:
  admin: {existingSecret: odoo-admin}                                                  # key admin-password
```

The included PostgreSQL is one pod with no backups: fine for tests and small sites, not for production.

**External PostgreSQL:** create an empty database owned by Odoo's user. That user must not be called `postgres`, and it
needs no superuser rights. Search ignores accents when the user may create the extension `unaccent`; for its indexes,
let an administrator run `ALTER FUNCTION unaccent(text) IMMUTABLE` in that database.

**Back up both** the database and the data volume, together. Without the files, attachments are lost, so the setup Job
refuses to start when only one of the two is there.

**Argo CD and other GitOps tools:** set the `existingSecret` options. They only render the chart, so a generated
password would change on every sync.

## Your own add-ons

Build them into your own image and name their folder:

```dockerfile
FROM quay.io/hygorhernane/odoo:20.0
COPY --chown=0:0 --chmod=g=u addons/ /mnt/extra-addons/
```
```yaml
image: {registry: registry.example.com, repository: odoo, tag: 20.0-1}   # a new tag for every build
addons: {paths: [/mnt/extra-addons]}
odoo: {modules: [crm, my_module]}
```

Raise `version` in a module's `__manifest__.py` when its data, views or fields change: that is how the chart knows it
must be updated. Or set `setup.updateModules: all`, which takes longer and closes the site at every new image.

## Updates

Back up first, then change `image.tag` and run `helm upgrade`. If no module needs an update, nothing closes and pods are
replaced one by one.

- **If an update fails,** the site stays closed and the Job's log says why:
  `kubectl logs -l app.kubernetes.io/component=setup`. Fix it and run `helm upgrade` again, or `helm rollback`. If
  some modules were already updated, a rollback is refused: restore the backup.
- **Refused, and the site keeps running:** an image with older modules than the database, an image without an installed
  module, and names in `odoo.modules` that the image does not know.
- **A new major version (20 to 21)** is refused: Odoo Community does not migrate the database by itself. Use Odoo's
  upgrade service or [OpenUpgrade](https://github.com/OCA/OpenUpgrade) first.

## Uninstall

`helm uninstall` keeps the data volumes and the Secret with the passwords, so installing again with the same name
brings the site back. To remove everything, delete them too. For the release `my-odoo` they are the claims
`my-odoo-data` and `data-my-odoo-db-0`, and the Secret `my-odoo`. A finished `helm test` pod also holds the volume:
delete `my-odoo-test` first.

## Tested on

OpenShift 5.0 (Kubernetes 1.36): one pod in Brazilian Portuguese; two replicas with autoscaling; external PostgreSQL 16
with a user without superuser rights; modules added later; an add-on updated with a slow migration, and one that
fails, with a rollback; all modules updated; an install killed half way; data kept over a reinstall; a web pod lost
under traffic with no failed request; mail; PDF reports; 20 MB uploads; websocket. Updating all modules of a small site
closed it for about 85 seconds. On plain Kubernetes the chart is only rendered so far, not installed.

## Not in this version

Odoo Enterprise, metrics, alerts, backup objects, a PostgreSQL operator, a read replica, and sign-in with OpenID Connect
or LDAP from the values (set those up in Odoo).
