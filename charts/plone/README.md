# Plone

[Plone 6](https://plone.org) for OpenShift and Kubernetes: websites, portals and intranets with editing in the page,
publishing workflows and fine-grained permissions. Runs under OpenShift's default `restricted-v2` policy with no extra
permissions: any user ID, no capabilities, read-only root filesystem.

- **Complete.** The website (Volto behind nginx), the backend and PostgreSQL. The database can be your own.
- **One place for everything.** Pages, users, files and images are in PostgreSQL. Several replicas need no shared
  volume, and one database backup has it all.
- **Installs and updates itself.** A Job makes the site and the first administrator, and runs the updates of Plone and
  its add-ons.
- **Closed by default.** Only the website can be reached: the backend accepts only the website, the database only the
  backend. Zope's administration pages are not published.

## Install

```sh
helm install my-site plone --repo https://hygorhernane.github.io/ocp-charts --version 0.1.0 \
  --set exposure.host=portal.apps.example.com --set plone.admin.email=me@example.com \
  --set plone.siteTitle="Portal of our city" --set plone.language=pt-br
kubectl get secret my-site-plone -o jsonpath='{.data.admin-password}' | base64 -d   # password of the user admin
helm test my-site
```

Sign in at `/login`. The host and the e-mail address are required. Use HTTPS. On OpenShift the Route does this. On plain
Kubernetes also set `podSecurityContext.fsGroup=65532` and, for the Ingress, `exposure.ingress.className` and
`exposure.ingress.tlsSecretName`.

## Main options

| Key | Default | Meaning |
|---|---|---|
| `image.tag`, `frontend.image.tag` | `6.2.4`, `19.9.0` | Versions of the backend (Plone) and of the website (Volto) |
| `size`, `workers` | `small` | Resources, and requests at the same time per backend pod: small 2, medium 3, large 4 |
| `ha.enabled`, `autoscaling.enabled` | `false` | More replicas of the website and the backend, fixed or by CPU use |
| `plone.siteTitle`, `siteDescription`, `language`, `timezone` | `Plone`, `en`, `UTC` | Used on the first install; later changed in Plone |
| `plone.admin.*` | `admin` | Used once, on the first install |
| `plone.exampleContent` | `true` | Plone's welcome page and first folders |
| `plone.addons` | `[]` | Add-ons to install in the site; they must be in the image |
| `plone.settings` | `{}` | Any record of Plone's configuration registry, by name |
| `plone.maxUploadSizeMB`, `requestTimeoutSeconds` | `100`, `120` | Limits of uploads and slow pages |
| `plone.smtp.*` | off | Mail server (STARTTLS, SSL or none) |
| `cron.pack.*` | weekly, 7 days | Removes old states of the content, kept for "undo" |
| `database.mode` | `bundled` | `external` for your own PostgreSQL |
| `exposure.type` | `auto` | Route on OpenShift, Ingress elsewhere |

All options: `values.yaml`, checked by `values.schema.json`. What you set in `plone.addons`, `plone.settings` and
`plone.smtp` is applied on every `helm upgrade`, over changes made in Plone.

**Add-ons and themes.** The backend image has no shell and no `pip`, so an add-on is installed in a build image and copied:

```dockerfile
FROM registry.access.redhat.com/hi/python:3.13-builder AS build
USER 0
COPY --from=quay.io/hygorhernane/plone:6.2.4 /opt/plone /opt/plone
RUN python3 -m pip --python /opt/plone/bin/python install --no-cache-dir -c /opt/plone/requirements.lock my.addon
FROM quay.io/hygorhernane/plone:6.2.4
COPY --from=build /opt/plone /opt/plone
```

A theme or an add-on for the website needs your own Volto project, built into an image that answers on port 3000. Then:

```yaml
image: {registry: registry.example.com, repository: portal/plone, tag: 6.2.4-1}
frontend:
  image: {registry: registry.example.com, repository: portal/website, tag: 1.0.0}
plone:
  addons: [my.addon]
  settings: {plone.enable_self_reg: false}
```

## Production

```yaml
size: medium
ha: {enabled: true}
exposure: {host: portal.example.com}
database:
  mode: external
  external: {host: postgresql.example.com, existingSecret: plone-db}       # key db-password
plone:
  admin: {email: me@example.com, existingSecret: plone-admin}              # key admin-password
```

The included PostgreSQL is one pod with no backups: fine for tests and small sites, not for production. **Back up** the
database: it holds the whole site, files included, so give it enough space.

**Argo CD and other GitOps tools:** set the `existingSecret` options. They only render the chart, so a generated
password would change on every sync.

## Updates

Back up first: Plone cannot go back to an older version. Then change both image tags (or the chart version) and run
`helm upgrade`. If the new version changes the content, visitors see "This site is being updated" meanwhile; otherwise
the pods are replaced one by one and the site stays open. An update that fails or is killed changes nothing. An image
older than the database is refused.

## Uninstall

`helm uninstall` keeps the database volume and the Secret with the passwords, so installing again with the same name
brings the site back. To remove everything, delete them too: for the release `my-site` they are the claim
`data-my-site-plone-db-0` and the Secret `my-site-plone`.

## Tested on

OpenShift Local 5.0 with the included database, one and two replicas, and with an outside PostgreSQL; the update from
Plone 6.1.7 with Volto 18.36 to 6.2.4 with 19.9 with pages, users and files intact (16 seconds on a small site), also
when it was killed while it wrote; data kept over a reinstall; an older image refused while the site goes on; pages,
pictures, a PDF found by its text and a 30 MB file; 460 pages and 229 new pages while a website pod was deleted, 328 and
185 while a backend pod was deleted, none failed; mail through a server with sign-in; signing in, writing and editing a
page in Chrome.

Not tested: autoscaling under load, large sites, add-ons outside Plone's own, sites made by other installs, plain
Kubernetes (only rendered).

## Not in this version

A cache such as Varnish, an outside search server, sign-in with OpenID Connect or LDAP (possible with add-ons), several
sites in one release, metrics, backup objects.
