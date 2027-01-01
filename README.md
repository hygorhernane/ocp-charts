# OpenShift-ready Helm charts

Free, open Helm charts for complex applications, built to run on **Red Hat OpenShift** with no extra
permissions, and on any Kubernetes. Every chart uses hardened images from
[hygorhernane/ocp-images](https://github.com/hygorhernane/ocp-images), built on Red Hat Hardened Images and Universal
Base Images.

> **Status:** the charts are tested on OpenShift, and their images are public on
> [quay.io/hygorhernane](https://quay.io/user/hygorhernane). There is no Helm repository yet: install from this code, as
> shown under [Install](#install). The images are not signed yet.

- **Secure by default.** Runs under OpenShift's `restricted-v2` SCC and Kubernetes "restricted" Pod Security:
  non-root with any UID, no privilege escalation, all capabilities dropped, read-only root filesystem where the
  app allows, network policies on.
- **Same options in every chart.** Database, authentication, secrets, AI endpoint, storage, size, high
  availability, exposure and monitoring use the same keys everywhere: see [CONVENTIONS.md](CONVENTIONS.md).
- **Operations built in.** Routes or Ingress, disruption budgets, safe updates. The newer charts (from Valkey on) also
  have a demo mode, metrics, alerts and dashboards as options; the first twelve get them next.
- **Tested profiles.** Each chart was installed on OpenShift with its `ci/*-values.yaml` profiles (lab, production-ha,
  external services).
- **Pinned and signed (with the first release).** Images pinned by digest, signed with cosign, with an SBOM.

## Charts

| Chart | App | Status |
|---|---|---|
| [common](charts/common) | Library chart shared by all charts | 0.1.0 |
| [moodle](charts/moodle) | Moodle 5.3 and 4.5 LTS | 0.1.0 |
| [glpi](charts/glpi) | GLPI 12, service desk and IT inventory | 0.1.0 |
| [odoo](charts/odoo) | Odoo Community 20, ERP, CRM, website | 0.1.0 |
| [limesurvey](charts/limesurvey) | LimeSurvey 7.16, online surveys | 0.1.0 |
| [nextcloud](charts/nextcloud) | Nextcloud 35, files and collaboration, with Collabora as an option | 0.1.0 |
| [openproject](charts/openproject) | OpenProject 18, projects and tasks, with shared documents | 0.1.0 |
| [ckan](charts/ckan) | CKAN 2.12, open-data portal, with Solr and background jobs | 0.1.0 |
| [drupal](charts/drupal) | Drupal 11.5, websites and portals | 0.1.0 |
| [plone](charts/plone) | Plone 6.2 with Volto 19, websites, portals and intranets | 0.1.0 |
| [matomo](charts/matomo) | Matomo 6, web statistics on your own servers | 0.1.0 |
| [snipeit](charts/snipeit) | Snipe-IT 8.8, IT assets and licences | 0.1.0 |
| [jitsi](charts/jitsi) | Jitsi Meet, video meetings | 0.1.0 |
| [valkey](charts/valkey) | Valkey 9.2, the open-source Redis, with automatic takeover | 0.1.0 |
| [jenkins](charts/jenkins) | Jenkins 2.580 LTS, with builds in pods of their own | 0.1.0 |
| [airflow](charts/airflow) | Apache Airflow 3.4, workflows from Git, tasks in workers or pods of their own | 0.1.0 |
| [opensearch](charts/opensearch) | OpenSearch 3.10 with Dashboards, search and logs | 0.1.0 |
| [gitea](charts/gitea) | Gitea 28.5, Git service with reviews, issues and packages | 0.1.0 |
| [forgejo](charts/forgejo) | Forgejo 17, Git service of the community, with reviews, issues and packages | 0.1.0 |
| [pgadmin](charts/pgadmin) | pgAdmin 9.20, the web page for PostgreSQL, with prepared servers | 0.1.0 |
| [wordpress](charts/wordpress) | WordPress 7.2 with MariaDB, for sites and blogs | 0.1.0 |
| [metabase](charts/metabase) | Metabase 0.66 with PostgreSQL, questions and dashboards over your databases | 0.1.0 |
| [nats](charts/nats) | NATS 2.15, messages, streams and key-value stores, one server or a group | 0.1.0 |
| [uptime-kuma](charts/uptime-kuma) | Uptime Kuma 2.5, watches pages and services and shows status pages | 0.1.0 |
| [renovate](charts/renovate) | Renovate 45, opens a merge request in your projects for every new version | 0.1.0 |
| [spark](charts/spark) | Apache Spark 4.3, a cluster with encrypted traffic, and Spark Connect for programs outside | 0.1.0 |
| [kafka-ui](charts/kafka-ui) | Kafbat UI 1.5, the web page for Kafka clusters, with roles and read-only by default | 0.1.0 |
| [mlflow](charts/mlflow) | MLflow 3.19 with PostgreSQL, experiments, models and AI traces, never open | 0.1.0 |
| [vector](charts/vector) | Vector 0.64, takes logs and metrics from programs, hides secrets in them and passes them on: buckets, Splunk, Datadog, Loki and more | 0.1.0 |
| [qdrant](charts/qdrant) | Qdrant 1.21, finds things by their meaning for AI search and assistants, one or several servers, never open | 0.1.0 |
| [influxdb](charts/influxdb) | InfluxDB 2.10, a database for numbers over time, with accounts, buckets and backups | 0.1.0 |
| [zookeeper](charts/zookeeper) | Apache ZooKeeper 3.9, one or several servers, for Solr, ClickHouse, HBase and others | 0.1.0 |
| [phpmyadmin](charts/phpmyadmin) | phpMyAdmin 5.2, prepared servers, checked certificates, several pods, saved queries | 0.1.0 |
| [ghost](charts/ghost) | Ghost 6.85 with MySQL 8.4, blog and newsletters, owner made at installation, backups with a copy in a bucket, nothing loaded from other companies | 0.1.0 |
| [openbao](charts/openbao) | OpenBao 2.7, a safe for passwords, keys and certificates (fork of Vault), with one or three servers and checked backups | 0.1.0 |
| [step-ca](charts/step-ca) | step-ca 0.31, a certificate authority of your own with ACME, for certificates inside your network | 0.1.0 |
| [clickhouse](charts/clickhouse) | ClickHouse 26.3, a database for analytics: one server, or shards and copies with ClickHouse Keeper | 0.1.0 |
| [vaultwarden](charts/vaultwarden) | Vaultwarden 1.38, a password safe for teams that works with the Bitwarden apps, nobody can sign up alone, with backup and restore | 0.1.0 |
| [zitadel](charts/zitadel) | ZITADEL 4.23, one sign-in for all applications (OpenID Connect, SAML, passkeys), several pods, a guard for its master key, backup and restore | 0.1.0 |
| [trino](charts/trino) | Trino 484, SQL questions across databases and data lakes, with sign-in, rights and workers that follow the load | 0.1.0 |
| [synapse](charts/synapse) | Synapse 1.167, a Matrix chat server for an organisation, with Element Web, company sign-in, closed to strangers, backup and restore | 0.1.0 |
| [netbox](charts/netbox) | NetBox 4.7, the record of networks, addresses and racks, with workers, company sign-in or a directory, several pods, backup and restore | 0.1.0 |
| [openedx](charts/openedx) | Open edX Verawood, online courses at scale: learning site, course editor, search, forum and background jobs; nothing loaded from other companies | 0.1.0 |

Coming next: openDesk. See the [roadmap](https://github.com/hygorhernane/ocp-charts/issues).

## Install

From a copy of this repository:

```sh
git clone https://github.com/hygorhernane/ocp-charts
cd ocp-charts
helm dependency build charts/nextcloud
helm install my-cloud charts/nextcloud --set exposure.host=cloud.apps.example.com
```

Each chart's README names the values it needs. Where it says `<chart> --repo https://hygorhernane.github.io/ocp-charts
--version 0.1.0`, write `charts/<chart>` instead: that address comes with the first release.

Argo CD cannot read this repository directly: it uses Git's SHA-256 format, which Argo CD 3.6 (tested) does not know. Until
the charts are released, package a chart and keep it in a registry of your own:

```bash
helm package charts/nextcloud
helm push nextcloud-0.1.0.tgz oci://registry.example.com/charts
```

## Repository layout

| Path | What |
|---|---|
| `charts/` | One folder per chart, plus `common` |
| `scaffold/app/` | Starting point for a new chart (`hack/new-chart.sh`) |
| `hack/` | Helper scripts |
| `.github/workflows/` | Lint, install tests, Red Hat chart-verifier, release |

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md). Security issues: [SECURITY.md](SECURITY.md).

## License

Apache-2.0. Application names and logos belong to their owners; these charts are not affiliated with or endorsed
by them or by Red Hat.
