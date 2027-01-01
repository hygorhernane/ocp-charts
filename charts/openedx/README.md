# Open edX

[Open edX](https://openedx.org), the platform for online courses, for OpenShift and Kubernetes: the learning site (LMS), the
course editor (Studio), the newer pages, the background jobs, search and the forum. Release Verawood. Runs under OpenShift's
default `restricted-v2` policy with no extra permissions: any user ID, no capabilities, read-only root filesystem, no shell in
the application's image.

- **Everything in one install.** A setup job makes the databases, the search indexes, the sign-in between Studio and the LMS
  and the first administrator. The other pods wait for it, also after an update.
- **No default passwords.** All passwords and the key that signs the sign-in are generated and kept, or come from your Secrets.
- **Closed at first.** Strangers cannot make an account, the databases answer only to the parts that need them, and grade
  reports and learners' files are never served as plain files.
- **Private.** Pages load nothing from other companies: no Google Fonts, no public script servers, no trackers.
- **MariaDB works.** Open edX's own steps for it have two mistakes; the setup job works around them.
- **Optional:** e-mail, outside databases, two or more pods of every part, your own certificate authorities, numbers for
  Prometheus, alerts, a Grafana dashboard, and a demo with a small course and a learner.

## Install

Three names must lead to your cluster: `learn.example.com`, `studio.learn.example.com` and `apps.learn.example.com`.

```sh
helm install academy openedx --repo https://hygorhernane.github.io/ocp-charts --version 0.1.0 \
  --set exposure.host=learn.example.com \
  --set openedx.contactEmail=help@example.com
kubectl logs -f job/$(kubectl get job -l app.kubernetes.io/instance=academy -o name | cut -d/ -f2)      # the first installation
helm test academy --timeout 10m
```

For a first look add `--set demo.enabled=true`. On plain Kubernetes also set `podSecurityContext.fsGroup=65532`. The small size
asks for about 4.2 GiB of memory in total.

```sh
kubectl get secret academy-openedx-admin -o jsonpath='{.data.admin-password}' | base64 -d      # user admin
```

The password in the Secret is that of the first install. Change it later in Open edX, not here.

## Main options

| Key | Default | Meaning |
|---|---|---|
| `exposure.host` | required | Name of the learning site |
| `exposure.studioHost`, `pagesHost` | `studio.<host>`, `apps.<host>` | The other two names |
| `openedx.contactEmail` | required | Shown to learners who need help |
| `openedx.name`, `language` | release name, `en` | The site's name and first language |
| `openedx.admin.*` | `admin` | The first administrator |
| `openedx.registration` | `false` | May strangers make an account? |
| `openedx.smtp.*` | off | Mail server: activation, new passwords, messages of courses |
| `openedx.youtube` | `false` | May courses show videos from YouTube? |
| `openedx.outsideHosts` | `[]` | Other sites that pages may load something from |
| `openedx.settings`, `lmsSettings`, `studioSettings` | `{}` | Any setting of Open edX by its own name |
| `openedx.settingsSecret` | | The same from a Secret, for values nobody may read |
| `size` | `small` | `small`, `medium`, `large`: processes and memory of every part |
| `database.mode` | `bundled` | MariaDB 11.8 in one pod, or `external` (MariaDB 10.11 or later, MySQL 8.4) |
| `mongodb.mode` | `bundled` | MongoDB 7.0 in one pod, or `external` |
| `cache.mode`, `search.mode` | `bundled` | Valkey and Meilisearch, or `external` |
| `persistence.media.*` | 10Gi | Pictures, learners' files, reports |
| `ha.enabled` | `false` | Two or more pods of every part of the application |
| `networkPolicy.from` | everybody | Who may open the site |
| `trustedCA.existingConfigMap` | | Certificate authorities of your own |
| `monitoring.*` | off | Numbers, alerts, a Grafana dashboard |

All options: `values.yaml`, checked by `values.schema.json`.

## Production

```yaml
size: medium
exposure: {host: learn.example.com}
openedx:
  name: Example Academy
  contactEmail: help@example.com
  contactAddress: Example Street 1, Example City
  registration: true
  admin: {existingSecret: academy-admin}                                                         # key admin-password
  existingSecret: academy-keys                                                                   # keys secret-key, jwt-private-key
  smtp: {enabled: true, host: smtp.example.com, username: academy, existingSecret: academy-smtp}   # key smtp-password
database:
  mode: external
  external: {host: mariadb.example.com, existingSecret: academy-db}                              # key db-password
mongodb:
  mode: external
  external: {host: "mongo-0.example.com,mongo-1.example.com", replicaSet: rs0, existingSecret: academy-mongodb}   # key mongodb-password
persistence: {media: {accessMode: ReadWriteMany, size: 100Gi}}
ha: {enabled: true}
trustedCA: {existingConfigMap: company-ca}
monitoring:
  exporter: {enabled: true}
  serviceMonitor: {enabled: true}
  rules: {enabled: true}
```

- **MongoDB is not open source.** Its licence is the SSPL. The bundled one is the maker's image in one pod, for demos and small
  sites. For a site you depend on, bring your own with a replica set and backups.
- **The three names share one parent.** Sign-in cookies are valid for that parent, so it should belong to this site alone.
- **A MySQL or MariaDB of your own** needs an empty database with `utf8mb4` and a user that may do everything in it.
- **Outside MongoDB:** the user needs `readWrite` on `openedx` and on `openedx_forum`.
- **Outside Meilisearch:** a key that may do everything with the indexes `openedx_*`, and its ID in `search.external.keyUid`.
- **`ha.enabled`** needs a volume that many nodes can use (`ReadWriteMany`) and outside databases.
- **Problems that run Python** written by course authors are switched off: they need a sandbox that this image does not have.
- **Nothing comes from other companies** unless you allow it. Formulas, fonts and scripts are in the images, and browsers are told
  to load from your three names only. So a YouTube video, a picture from another site or an outside tool (LTI) inside a course
  stays empty until its address is in `openedx.outsideHosts`, or `openedx.youtube` is on. The same goes for Google Analytics,
  Segment, reCAPTCHA and similar services when you set their keys. Pictures inside e-mails are not covered.
- **Argo CD and other GitOps tools** only render the chart, so generated values would change on every sync. Set
  `openedx.existingSecret`, `openedx.admin.existingSecret`, and `existingSecret` of every bundled part.

## Backup and restore

This chart makes no backups by itself. A backup is four things of the same moment: MariaDB, MongoDB, the volume with the
media, and the Secret with the site's keys.

```sh
kubectl scale deployment -l app.kubernetes.io/instance=academy --replicas=0        # so that all four fit together
kubectl exec academy-openedx-db-0 -c mariadb -- sh -c 'mariadb-dump --socket=/run/mariadb/mariadb.sock -uroot -p"$(cat /secrets/db-root-password)" --single-transaction openedx' > openedx.sql
kubectl exec academy-openedx-mongodb-0 -- sh -c 'mongodump --quiet --archive -u root -p "$(cat /secrets/mongodb-root-password)" --authenticationDatabase admin' > openedx.mongo
kubectl get secret academy-openedx-keys -o yaml > openedx-keys.yaml                # keep it safe: it opens every session
# copy the volume academy-openedx-media with a snapshot or your backup tool, then:
kubectl scale deployment -l app.kubernetes.io/instance=academy --replicas=1
```

To bring it back, stop the site the same way, put the volume back, and then:

```sh
kubectl exec academy-openedx-db-0 -c mariadb -- sh -c 'mariadb --socket=/run/mariadb/mariadb.sock -uroot -p"$(cat /secrets/db-root-password)" -e "drop database openedx; create database openedx character set utf8mb4 collate utf8mb4_unicode_ci"'
kubectl exec -i academy-openedx-db-0 -c mariadb -- sh -c 'mariadb --socket=/run/mariadb/mariadb.sock -uroot -p"$(cat /secrets/db-root-password)" openedx' < openedx.sql
kubectl exec -i academy-openedx-mongodb-0 -- sh -c 'mongorestore --quiet --drop --archive --nsInclude="openedx*" -u root -p "$(cat /secrets/mongodb-root-password)" --authenticationDatabase admin' < openedx.mongo
kubectl scale deployment -l app.kubernetes.io/instance=academy --replicas=1
# what the cache and the search still know from before:
kubectl exec deploy/academy-openedx-lms -- openedx manage lms shell -c 'from django.core.cache import caches; [caches[c].clear() for c in caches]'
kubectl exec deploy/academy-openedx-studio -- openedx manage cms reindex_course --active
kubectl exec deploy/academy-openedx-studio -- openedx manage cms reindex_studio
```

## Updates and uninstall

`helm upgrade` starts the setup job again when something changed that it works with, and the new pods wait for it. Read Open
edX's release notes first: a release may need steps of its own. Going back to an older release needs a backup.

`helm uninstall` leaves the volumes and the generated Secrets. To remove everything, delete them too.

## Tested

**On OpenShift 5.0** (2027-01-01, one node, network storage on one slow disk), the demo values with the small size and `exporter.enabled`:

- **Installation:** ready after 26 minutes, no restarts, every pod under `restricted-v2`. `helm test`: 12 of 12.
- **In a browser, through the routes:** sign-in, Studio, a new course with a text and a file, published; enrol, read, answer, see
  the grade, change the picture, ask in the forum, search. No outside address was asked.
- **Doors:** another pod of the project reaches the two web ports and nothing else: no database, cache, search or numbers.
- **Parts that vanish** (pod deleted without a goodbye, as when a node is lost), until the last bad answer of the site's own check
  of its databases and background jobs: LMS 16 s, worker 11 s, cache 26 s, MariaDB 6 s, MongoDB 1 s, search 21 s, Studio 0 s.
- **Backup and restore** with the commands above into emptied databases: grade, course, file, picture, forum, search and the
  learner's sign-in were all there. The volume with the media stayed as it was, so bringing that back is not tested here.
- **Alerts:** all 16 were made to fire (parts away, volumes 92% reserved, jobs that wait, a setup that cannot finish) and went
  out again afterwards.

**On one computer with podman,** the images with this chart's settings, start commands and memory limits:

- **First installation** on empty databases (MariaDB 11.8, MongoDB 7.0.50): 1,286 database steps in 8 to 10 minutes. The other
  parts wait and start by themselves. A second run changes nothing and takes 22 seconds, while the site stays up.
- **MySQL 8.4** in place of MariaDB: the same installation and the same steps in a browser.
- **In a browser:** sign-in, Studio without a second password; a new course with a text, published; a file; search in Studio.
  As a learner: enrol, read, answer a question, see the grade a background job made, change the picture, ask in the forum
  and find it again, search the courses.
- **Nothing from other companies:** about 60 pages of the LMS, Studio and the newer pages, opened as administrator, learner and
  guest in a browser whose traffic was recorded: no outside host was contacted. Formulas are drawn in courses and in the forum.
  With `openedx.youtube` a video plays, and only then Google's servers are asked. Eleven kinds of course blocks were tried too.
- **The instructor's dashboard** with all its tabs.
- **Backup and restore** with the commands above, into emptied databases, then a restart of every part: grade, course,
  picture, file, forum and sign-in were all still there.
- **MongoDB's first start** as in this chart: the site's account can use its own two databases and nothing else.
- **E-mail:** a forgotten password leads to a message with links to the site's own addresses.
- **Certificate authorities** of your own.
- **Rendering** of the demo, lab and production values for Kubernetes and OpenShift, and wrong settings that the chart refuses.

Not tested: `ha.enabled`, outside databases with TLS on a cluster, the dashboard in a Grafana, plain Kubernetes, `medium` and `large`.

## Not in this version

- Backups by a schedule. TLS for an outside Valkey or Meilisearch. Files in a bucket (S3) in place of the volume.
- Problems that run Python (codejail), themes, course certificates as PDF, the mobile app's settings, Aspects (analytics).
- More than one site in one installation.
