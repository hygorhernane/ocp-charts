# InfluxDB

[InfluxDB](https://www.influxdata.com) 2 stores values that change over time: temperatures, meters, machines, servers. It keeps
millions of them in little space, answers questions such as "the average of each hour", draws graphs on its own web page and
deletes old values by itself. For OpenShift and Kubernetes. Runs under OpenShift's default `restricted-v2` policy with no extra
permissions: any user ID, no capabilities, read-only root filesystem. The image has no shell.

- **Never open.** A new InfluxDB belongs to the first visitor of its web page. This chart makes the administrator inside the
  pod, before anybody can reach it.
- **Rights for every program.** Buckets, and accounts that may read or write only some of them, stand in the values. Tokens with
  the same limits come from the web page.
- **Backups** of everything by a schedule, to a volume and a bucket, and a job that restores them.
- **Scripts stay inside.** Flux scripts can call web addresses; private addresses are refused until you want them.
- **Optional:** encryption, a public address, metrics, alerts, a Grafana dashboard, a demo.

**Good to know before you choose it:** the open source InfluxDB is one server. It has no company sign-in (OIDC, LDAP), and no
second server that takes over; when the pod moves, writes wait for some seconds, and programs such as Telegraf send them again.

## Install

```sh
helm install my-influxdb influxdb --repo https://hygorhernane.github.io/ocp-charts --version 0.1.0 --set demo.enabled=true
helm test my-influxdb
```

On plain Kubernetes also set `podSecurityContext.fsGroup=1001`. The password of `admin`, and the web page:

```sh
kubectl get secret my-influxdb -o jsonpath='{.data.admin-password}' | base64 -d
kubectl port-forward svc/my-influxdb 8086        # http://localhost:8086
```

## Look at the demo

The demo is as closed as an installation without it. It has a week of weather from three stations, made up, in the bucket `demo`.
On the web page open **Dashboards**, "Demo: weather", and set the time to the past 7 days. Under **Tasks**, "Demo: new weather"
adds a value now and then. To remove it: delete the dashboard, the task and the bucket on the web page, and `helm upgrade` with
`demo.enabled=false`.

## Buckets and accounts

```yaml
influxdb:
  organization: factory
  bucket: machines
  retention: 90d
  buckets:
    - {name: energy, retention: 52w, description: "Meters, every 15 minutes"}
  accounts:
    - {name: telegraf, existingSecret: telegraf-influxdb, write: [machines, energy]}
    - {name: grafana, existingSecret: grafana-influxdb, read: [machines, energy]}
```

A job makes them after every `helm upgrade`. It changes retention and rights to what the values say, and deletes accounts that
are no longer in the list. It never deletes a bucket. A shorter retention deletes older values, for good.

| Who | Signs in with |
|---|---|
| A person | Name and password on the web page. More people: `influx user create`, see below |
| A program that speaks InfluxDB 2 | A token: web page, **Load Data**, **API Tokens**. Choose the buckets it may read and write |
| A program that speaks the older way | An account from the values. It works for `/write` and `/query` (InfluxQL), **not** for `/api/v2` |

The password in an account's Secret needs at least 8 characters of three kinds. `admin-token` in the chart's Secret may do
everything: keep it for administration.

The project's own command line tool is in the image:

```sh
kubectl exec my-influxdb-0 -c influxdb -- influx user create --name maria --password '<password>' --org main --token <admin-token>
```

## Main options

| Key | Default | Meaning |
|---|---|---|
| `size` | `small` | Small, medium or large: memory and processors, and how much of it questions may use |
| `influxdb.organization`, `bucket`, `retention`, `adminUser` | `main`, `main`, forever, `admin` | Made at the first start only |
| `influxdb.existingSecret` | generated | Your own `admin-password` and `admin-token` |
| `influxdb.buckets`, `influxdb.accounts` | none | See above |
| `influxdb.hardening` | `true` | Flux scripts may not call private addresses |
| `influxdb.config` | `{}` | Any other setting of InfluxDB by its own name |
| `tls.*` | off | InfluxDB itself speaks HTTPS, with the chart's own certificate or yours |
| `persistence.data.size` | 10Gi | Fast block storage, never a shared file system |
| `backup.*`, `objectStorage.*` | off | When, how many are kept, and a copy in a bucket (S3) |
| `exposure.*` | `none` | A public address for the web page and the API |
| `networkPolicy.from` | same namespace | Who may connect |
| `monitoring.*` | off | ServiceMonitor, alerts, dashboard |
| `demo.enabled` | `false` | Example data |

All options: `values.yaml`, checked by `values.schema.json`.

## Production

```yaml
size: medium
influxdb: {existingSecret: influxdb-admin}
tls: {enabled: true}
persistence: {data: {storageClass: fast-block-storage, size: 100Gi}, backup: {size: 100Gi}}
backup: {enabled: true}
objectStorage: {enabled: true, endpoint: https://s3.example.com, bucket: influxdb, existingSecret: influxdb-s3}
exposure: {type: auto, host: influxdb.example.com}
monitoring:
  serviceMonitor: {enabled: true}
  rules: {enabled: true}
  dashboards: {enabled: true}
```

- **Keep the Secret in a safe place.** The tokens are part of the backup, so a restored InfluxDB wants the old `admin-token`.
- **Many different tags** cost the most memory: every combination of tag values is a series. Do not write numbers that never
  repeat, such as order numbers, as tags. The dashboard shows the number of series.
- **`/metrics`** has no password in InfluxDB. With `monitoring.serviceMonitor.enabled` Prometheus reads it inside the cluster; the
  public address does not lead there.
- **Certificates** are read at the start. After a change: `kubectl rollout restart statefulset my-influxdb`. With your own
  certificate and an OpenShift route, also set `exposure.tls.destinationCA`.
- **Argo CD and other GitOps tools:** set `influxdb.existingSecret` and `tls.existingSecret`. They only render the chart, so
  generated values would change on every sync.
- **InfluxDB 3** is another program with other files. There is no update from 2 to 3 in place.

## Restore

The restore job never runs by itself. **It replaces everything**, also users, tokens and dashboards, by what the backup has:

```sh
kubectl create job restore-1 --from=cronjob/my-influxdb-restore
kubectl logs -f job/restore-1 --all-containers
```

It takes the newest backup, or the one named in `backup.restore`. For **a new installation from the bucket alone**: put the old
Secret there first and name it in `influxdb.existingSecret`, set `objectStorage.prefix` to the folder of the old installation
(`<namespace>/<name>`), install, and start the job.

### The administrator's token is lost

A new one is made on the data itself, while the server is off. Stop it (`kubectl scale statefulset my-influxdb --replicas=0`),
run this job with the image of the installation, and read the token from its log:

```yaml
apiVersion: batch/v1
kind: Job
metadata: {name: rescue}
spec:
  template:
    spec:
      restartPolicy: Never
      volumes: [{name: data, persistentVolumeClaim: {claimName: data-my-influxdb-0}}]
      containers:
        - name: rescue
          image: quay.io/hygorhernane/influxdb:2.10.3-2
          command: [influxd, recovery, auth, create-operator, --bolt-path=/var/lib/influxdb2/influxd.bolt, --username=admin, --org=main]
          volumeMounts: [{name: data, mountPath: /var/lib/influxdb2}]
```

Put the token into the Secret as `admin-token`, delete the job, because its log shows the token, and start the server again.

## Tested on

OpenShift 5.0, one node, policy `restricted-v2`, storage of OpenShift Data Foundation:

| What | Result |
|---|---|
| Demo | Ready in about a minute with 6,054 example values. `helm test`: 15 checks of tokens, accounts and passwords |
| Rights | A token for reading can't write and sees only its own bucket; an account that writes can't read |
| Encryption and public address | Works; the numbers for Prometheus answer 503 from outside |
| Pod deleted, killed, and an update, while a program writes | 39,760 of 39,760 confirmed values are there. Longest wait 9.5, 3.4 and 9.9 s |
| Backup to a volume and a bucket, also while a program writes | Restored into a new installation from the bucket alone: all 39,760 values, and an account's old password still works |
| The administrator's token is lost | A new one made as described above |
| Alerts | Seen firing: server away, numbers missing, writes refused, task failed, backup failed |

Not tested: plain Kubernetes, more than one node, several gigabytes of data.
