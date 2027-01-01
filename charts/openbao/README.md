# OpenBao

[OpenBao](https://openbao.org) is a safe for passwords, keys and certificates, the open-source fork of HashiCorp Vault under the Linux
Foundation. Programs and people sign in and get only what they may see, and every request is written down. For OpenShift and
Kubernetes. Runs under OpenShift's default `restricted-v2` policy with no extra permissions: any user ID, no capabilities, read-only
root filesystem, no shell in the image.

- **You decide who unlocks it:** people with their keys (the default), a key in the cluster, or a key service such as a cloud's KMS.
- **Always encrypted,** to the clients and between the servers. The chart makes a certificate, or takes yours without a restart.
- **Three or five servers** with `ha.enabled`. A server that lost its volume joins the others again and never begins a second, empty safe.
- **Backups that are checked:** every hour if you like, on a volume and in a bucket, encrypted as the data is.
- **Everything is written down:** the audit log goes to the pod's log, with the secrets in it hashed.
- **Optional:** a public address, sign-in of pods with their service account, metrics, alerts, a Grafana dashboard, a demo.

## Try it

```sh
helm install my-bao openbao --repo https://hygorhernane.github.io/ocp-charts --version 0.1.0 --set demo.enabled=true --set unseal.mode=auto
helm test my-bao
kubectl get secret my-bao-openbao-keys -o jsonpath='{.data.demo-password}' | base64 -d
kubectl port-forward svc/my-bao-openbao 8200      # then https://localhost:8200, method Userpass, user demo
```

The user `demo` may read one example, `secret/demo`, and nothing else. On plain Kubernetes also set `podSecurityContext.fsGroup=1001`.

## Who unlocks it?

OpenBao encrypts everything it stores. After every start it is locked ("sealed") and does not know the key itself.

| `unseal.mode` | Who unlocks | Think of |
|---|---|---|
| `manual` | People, three of five keys | The safest. After every restart of a pod, people must come. Until then the pod is "not ready", so `helm install --wait` does not end |
| `auto` | A key in the Secret `my-bao-openbao-keys`, or in your own (`unseal.auto.existingSecret`, key `unseal-key`, 32 bytes) | Nobody has to come. But whoever can read the Secret **and** the volume or a backup can read everything |
| `external` | A key service: `unseal.external.type` such as `awskms`, `gcpckms`, `azurekeyvault`, or `transit` of another OpenBao | Nobody has to come, and the key is not in this cluster. If the service is away during a restart, the pod waits for it |

With `auto`, **save the key now, outside the cluster.** Without it, nobody can ever read the data or a backup:

```sh
kubectl get secret my-bao-openbao-keys -o yaml > openbao-keys.yaml
```

With `external`, settings without secrets go to `unseal.external.config`, secrets as environment variables into `unseal.external.existingSecret`:

```yaml
unseal:
  mode: external
  external:
    type: transit
    config: {address: "https://bao.example.com:8200", key_name: unseal, mount_path: transit/}
    existingSecret: unseal-token      # key BAO_TOKEN
trustedCA: {existingConfigMap: company-ca}      # only if its certificate comes from an authority of your own
```

If the Secret of `auto` is lost and made again, the servers refuse to start with the wrong key and say so; the data stays as it is.

## The first start with `manual`

```sh
kubectl exec my-bao-openbao-0 -- bao operator init
```

This shows five keys and a first token, once and never again. Give the keys to different people. Then, with three different keys:

```sh
kubectl exec -it my-bao-openbao-0 -- bao operator unseal      # three times; with ha.enabled also for -1 and -2
kubectl exec -it my-bao-openbao-0 -- bao login                # with the first token
```

Now set up what you need. This is what the chart does by itself with `auto` and `external`:

```sh
B="kubectl exec -i my-bao-openbao-0 -- bao"
$B secrets enable -path=secret -version=2 kv
$B policy write admin /config/admin-policy.hcl
$B auth enable userpass
read -rs PASSWORD      # type a good one; nothing is shown
printf '%s' "$PASSWORD" | $B write auth/userpass/users/admin token_policies=admin password=-
# Only with backup.enabled: the sign-in of the backup, which may take backups and nothing else
$B policy write backup /config/backup-policy.hcl
$B auth enable approle
$B write auth/approle/role/backup token_policies=backup token_ttl=15m
$B write auth/approle/role/backup/role-id role_id=backup
$B write auth/approle/role/backup/custom-secret-id secret_id=@/keys/backup-secret-id > /dev/null
```

Try the new sign-in on the web page. Then give the first token back: `$B token revoke -self`.

With `auto` and `external`, the administrator is `admin` and the password is in `my-bao-openbao-keys`, key `admin-password`. Nobody ever
gets the first token. Change the password in OpenBao when you like; the chart never sets it again.

## Programs in your pods

With `kubernetesAuth.enabled`, a pod signs in with its service account and needs no password. OpenBao must be able to ask the cluster
whether a token is real, so this makes a ClusterRoleBinding to `system:auth-delegator`: a cluster administrator has to install it.

```sh
echo 'path "secret/data/shop" { capabilities = ["read"] }' | $B policy write shop -
$B write auth/kubernetes/role/shop bound_service_account_names=shop bound_service_account_namespaces=my-shop token_policies=shop token_ttl=1h
```

With `manual`, or when you turn it on later, first: `$B auth enable kubernetes` and
`$B write auth/kubernetes/config kubernetes_host=https://kubernetes.default.svc`.

Let the other namespaces in, and give them the certificate authority (Secret `my-bao-openbao-tls`, key `ca.crt`):

```yaml
networkPolicy:
  from:
    - podSelector: {}
    - namespaceSelector: {matchLabels: {kubernetes.io/metadata.name: my-shop}}
```

The address is `https://my-bao-openbao.<namespace>.svc:8200`. Programs made for Vault's API work with it, for example External Secrets.

## Several servers

`ha.enabled` starts three. Two must be there and unlocked; with `ha.replicas: 5`, three. All requests are answered by the leader, so a
program always finds what it just wrote. `ha.readFromFollowers` lets every server answer reads: faster with many clients, but a new secret
may be missing for a moment.

## Backup and restore

```yaml
backup: {enabled: true}
objectStorage: {enabled: true, endpoint: https://s3.example.com, bucket: backups, existingSecret: bucket-keys}
```

A backup is as encrypted as the data. Without the unseal keys it is worth nothing, so **keep those in another place.** To restore, a person
must allow it with a token that may do everything. It replaces all data with that of the backup:

```sh
kubectl create secret generic my-bao-openbao-restore --from-literal=token=...      # from: bao login, or bao token create
kubectl create job back --from=cronjob/my-bao-openbao-restore
kubectl logs -f job/back
kubectl delete secret my-bao-openbao-restore
```

`backup.restore` names one that is not the latest.

**Everything is lost, except the bucket and the keys:** with `auto`, put your copy of `my-bao-openbao-keys` back, install the same release, sign in
with the password of that Secret and restore as above. With `manual`, install, do a first start, and restore with
`backup.restoreForce: true`. Then OpenBao is locked: only the **old** keys open it, and the new ones are worth nothing.

## A public address

`exposure.type: auto` and `exposure.host` make a Route on OpenShift or an Ingress elsewhere. With the chart's own certificate, the Route shows
the router's certificate and encrypts again to the pod; with `tls.existingSecret`, browsers see yours. An Ingress needs your controller's
annotation for HTTPS to the pods, for example `nginx.ingress.kubernetes.io/backend-protocol: HTTPS`. For the real address of clients in
the audit log, name your router's network in `openbao.trustedProxies`.

## With Argo CD

`helm template` cannot see what is in the cluster, so the chart's own certificate would be made anew at every sync. Use `tls.existingSecret`, for
example from cert-manager. The keys are safe: a Job makes them, and never twice.

## Monitoring

`monitoring.serviceMonitor.enabled`, `monitoring.rules.enabled`, `monitoring.dashboards.enabled`. Alerts: nobody answers, a server is locked, no
leader, a server is missing or lags behind, the audit log fails, a volume is almost full, the last backup failed, the numbers are missing.
The numbers have a port of their own that only Prometheus reaches.

## Uninstall

`helm uninstall` leaves the volumes, the backups and the Secrets with the keys and the certificate. Delete them yourself when you are sure.

## Tested

On OpenShift 5.0 (2027-01-01, one node, network storage on one slow disk), size small:

- **Installation:** one server with the demo in 24 s, three in 33 s, every pod under `restricted-v2`. `helm test`: 12 of 12 and 10 of 10.
- **Crashes while a program writes one secret after another** (three servers, pods deleted without a goodbye):

  | What happened | Written, and there afterwards | Longest pause |
  |---|---|---|
  | The leader vanished | 774 of 774 | 12.6 s |
  | Server 0 vanished with its volume | 1,404 of 1,404 | 9.5 s |
  | An update replaced all three, one by one | 2,433 of 2,433 | 1.1 s |

- **All three at once:** unlocked by themselves, sign-in works again after about 25 s, same data.
- **Restore:** after all secrets were deleted; after servers, volumes and the backup volume were deleted, from the bucket; with `manual`,
  into a new OpenBao with other keys, opened with the old ones. Without a token, nothing is restored.
- **`manual`:** the first start with the commands above, and a restart: the pod waits, locked and without restarts, until people unlock it.
- **`external`** with `transit` of another OpenBao: first start, and a restart while that one was away: back 16 s after it returned.
- **Another unseal key:** the server does not start, and says why.
- **A pod signs in** with its service account, reads its secret and no other.
- **Doors:** a pod of the same namespace reaches port 8200, and neither the servers' port nor the numbers.
- **The audit log** did not contain the administrator's password.
- **Alerts:** nine of the ten were made to fire (servers away, locked, without a leader, full volumes, a failed backup) and went out again.

Not tested: the alert of a failing audit log, the key services of the clouds, five servers, an Ingress, plain Kubernetes, `medium` and `large`, the dashboard in a Grafana, years of data.

## Not in this version

Changing the unseal key of `auto` · recovery keys with `auto` and `external` (make them in OpenBao when you need them) · the agent that
writes secrets into pods · a plugin directory.
