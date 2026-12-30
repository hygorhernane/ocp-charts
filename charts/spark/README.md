# Apache Spark

[Apache Spark](https://spark.apache.org), a cluster that works on large amounts of data with SQL, Python, Scala and Java, for
OpenShift and Kubernetes. Runs under OpenShift's default `restricted-v2` policy with no extra permissions: any user ID, no
capabilities, read-only root filesystem.

- **Nobody works here without the secret.** Master, workers and programs prove themselves to each other, and what they send is
  encrypted, also the intermediate results on disk. Spark leaves this off; the chart switches it on.
- **Pages with a password.** Spark's web pages have no sign-in at all. Here nginx stands in front of them, and buttons that stop
  programs are off.
- **Spark Connect.** Programs on a laptop, in Jupyter or Airflow send their work to one address, encrypted and with a token. They
  need only a small Python package, no Java.
- **Keeps its head.** The master remembers workers and programs when it restarts. A worker that is stopped first hands its
  intermediate results over to the others.
- **Optional:** one shared volume for tables, the history of ended programs, metrics, alerts, a dashboard, and a demo.

## Install

```sh
helm install data spark --repo https://hygorhernane.github.io/ocp-charts --version 0.1.0 --set exposure.host=spark.apps.example.com
helm test data      # pages closed, all workers there, Spark Connect wants its token, a program runs
kubectl get secret data-spark -o jsonpath='{.data.ui-password}' | base64 -d      # user: spark
```

For a first look add `--set demo.enabled=true`: a million sales of a coffee shop, added up by the cluster. On plain Kubernetes
also set `podSecurityContext.fsGroup=65532`.

## Run programs

**From outside, with Spark Connect.** Set `connect.exposure.host`, then:

```sh
pip install "pyspark-client==4.3.0"
kubectl get secret data-spark-tls -o jsonpath='{.data.ca\.crt}' | base64 -d > spark-ca.crt
export GRPC_DEFAULT_SSL_ROOTS_FILE_PATH=$PWD/spark-ca.crt
export TOKEN=$(kubectl get secret data-spark -o jsonpath='{.data.connect-token}' | base64 -d)
```

```python
import os
from pyspark.sql import SparkSession
spark = SparkSession.builder.remote(f"sc://spark-connect.apps.example.com:443/;use_ssl=true;token={os.environ['TOKEN']}").getOrCreate()
spark.range(1_000_000).selectExpr("sum(id)").show()
```

Everybody with the token shares one Spark program with `connect.cores` cores, and sees the same tables.

**From a pod in the cluster, with `spark-submit`.** The pod needs three things: the label `data-spark-client: "true"`, the key
`auth-secret` of the Secret `data-spark`, and the same Spark version. The demo's Job is a complete example:
`helm template x spark --repo https://hygorhernane.github.io/ocp-charts --set demo.enabled=true,exposure.type=none -s templates/demo.yaml`.

## Main options

| Key | Default | Meaning |
|---|---|---|
| `exposure.host` | required | Public name of the web pages |
| `size` | `small` | 2 workers with 1 core and 2 GiB; `medium` 3 with 4 and 8; `large` 5 with 8 and 32 |
| `workers.replicas/cores/memoryGiB` | from `size` | Your own numbers |
| `workers.coresPerProgram` | 2 | What a program gets that does not say how much it wants |
| `connect.enabled`, `connect.exposure.host` | `true`, inside only | Spark Connect, and its public name |
| `connect.cores` | 4 | The most that all users of Spark Connect get together |
| `persistence.shared.*` | off | One volume for all parts (ReadWriteMany): saved tables, history |
| `history.enabled` | `false` | Details of programs that have ended, at `/history` |
| `spark.config` | `{}` | Any setting of Spark by its own name |
| `spark.envFrom` | `[]` | More environment variables, for example keys for a bucket |
| `trustedCA.*`, `tls.existingSecret` | off | Your authorities; your own certificate for Spark Connect |
| `monitoring.*` | off | Metrics, alerts, dashboard |

All options: `values.yaml`, checked by `values.schema.json`.

## Production

```yaml
size: medium
exposure: {host: spark.example.com}
connect: {cores: 8, exposure: {host: spark-connect.example.com}}
persistence: {shared: {enabled: true, storageClass: shared-files, size: 200Gi}}
history: {enabled: true}
trustedCA: {openshift: true}
monitoring: {serviceMonitor: {enabled: true}, rules: {enabled: true}, dashboards: {enabled: true}}
```

- **One secret for all.** Whoever may run programs may do so with all of the cluster's rights. Teams that must not see each other's
  data need a Spark each.
- **Tables:** without the shared volume every worker writes to its own disk, so saved tables are lost. The list of tables is in the
  memory of each program; after a restart of Spark Connect read them again by their path under `/shared/tables`.
- **Buckets (S3) and databases** need libraries that are not part of Spark. Make an image `FROM` ours with your `.jar` files in
  `/opt/spark/jars`, and set `image.*`.
- **Python:** functions of your own run with the Python of the image (3.14); a laptop needs the same version for them. Everything else
  works with any version.
- **Argo CD and other GitOps tools:** set `spark.existingSecret` and `tls.existingSecret`. They only render the chart, so generated
  values would change on every sync.

`helm uninstall` keeps the shared volume and the Secret.

## Tested on

OpenShift 5.0, one node, 2026-12-29.

| What | Result |
|---|---|
| Demo | A million sales added up; `helm test` passes; pages closed without the password |
| Shared volume, history, Spark Connect from a computer outside | A table saved and read, a wrong token refused, ended programs listed |
| Master killed, then a worker, while a program ran | All 120 rounds of the program right; Spark Connect finds the new master by itself |
| A program with a wrong secret; a pod without the label | Refused after a minute ("All masters are unresponsive"); does not reach the master at all |
| Metrics and alerts | Numbers arrive, all four alerts are loaded; none was seen firing |

Not tested: plain Kubernetes, more than one node, your own certificate for Spark Connect, `medium` and `large`.

## Not in this version

More than one master (it needs ZooKeeper; here Kubernetes starts the one again), workers that come and go with the load, Hive's list
of tables, the Thrift server, and Spark's own way of starting pods for each program (`--master k8s://`), which the image can do.
