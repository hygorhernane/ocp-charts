# step-ca

[step-ca](https://smallstep.com/docs/step-ca/) is a certificate authority of your own. Servers and programs ask it for certificates
and renew them by themselves, with the same protocol as Let's Encrypt (ACME), but for names inside your network and without the
internet. For OpenShift and Kubernetes. Runs under OpenShift's default `restricted-v2` policy with no extra permissions: any user ID,
no capabilities, read-only root filesystem.

- **Keys made once.** A Job makes them and never touches them again: not at an upgrade, not when you install the release anew. If they
  get lost, it stops and says so, instead of starting a new authority that nobody trusts.
- **The root key can leave the cluster.** Nothing here needs it. Or bring your own root, and only a new intermediate key is made.
- **Closed.** Only pods of the same namespace may connect, and you can limit the names it gives certificates for.
- **Works with cert-manager,** Caddy, certbot, Traefik and everything else that speaks ACME.
- **Optional:** a public address, backups to a volume and a bucket, two or more servers with PostgreSQL, metrics, alerts, a Grafana
  dashboard, a demo.

## Install

```sh
helm install my-ca step-ca --repo https://hygorhernane.github.io/ocp-charts --version 0.1.0 --set ca.name="Example" --set demo.enabled=true
helm test my-ca
```

On plain Kubernetes also set `podSecurityContext.fsGroup=1001`.

The demo is a small web page with a certificate from your authority. It lasts ten minutes, and the page shows how it is renewed again
and again without a restart. `templates/demo.yaml` shows how to do the same in your own pods.

```sh
kubectl port-forward svc/my-ca-step-ca-demo 8443      # then open https://localhost:8443
```

## Save the keys

They are the authority. Whoever has them can make certificates that your machines trust, and nobody can make them again.

```sh
kubectl get secret my-ca-step-ca-ca my-ca-step-ca-root-key my-ca-step-ca-provisioner -o yaml > step-ca-keys.yaml
kubectl delete secret my-ca-step-ca-root-key      # when the copy is in a safe place, offline
```

| Secret | What it is |
|---|---|
| `my-ca-step-ca-ca` | Both certificates, and the intermediate key that signs every day, with its password |
| `my-ca-step-ca-root-key` | The root key, with its password. Only needed for a new intermediate key |
| `my-ca-step-ca-provisioner` | The password with which people and programs ask for certificates |

`helm uninstall` leaves them, and the volume, in place. The backups of `backup.enabled` do **not** contain them.

**Your own keys.** With a company root, put `root_ca.crt`, `root_ca_key` and `password` into a Secret and name it in
`ca.root.existingSecret`; you can delete it after the installation. If somebody else signs the intermediate key for you, put
`root_ca.crt`, `intermediate_ca.crt`, `intermediate_ca_key` and `password` into a Secret and name it in `ca.existingSecret`.

## Let your machines trust it

Every client needs the root certificate. It is public, and it is in the ConfigMap `my-ca-step-ca-root`, key `ca.crt`:

```sh
kubectl get configmap my-ca-step-ca-root -o jsonpath='{.data.ca\.crt}' > example-root.crt
```

- Pods of the same namespace mount the ConfigMap.
- For the whole of OpenShift, add it to the `trustedCA` of the cluster's proxy settings. cert-manager's trust-manager copies it to
  other namespaces.
- For computers, use the trust store of the system or browser.

## Certificates with cert-manager

Let cert-manager in, and tell it about the authority:

```yaml
networkPolicy:
  from:
    - podSelector: {}
    - namespaceSelector: {matchLabels: {kubernetes.io/metadata.name: cert-manager}}
```

```yaml
apiVersion: cert-manager.io/v1
kind: ClusterIssuer
metadata: {name: example-ca}
spec:
  acme:
    server: https://my-ca-step-ca.my-namespace.svc:9000/acme/acme/directory
    caBundle: <the root certificate in base64>      # base64 -w0 example-root.crt
    privateKeySecretRef: {name: example-ca-account}
    solvers:
      - http01: {ingress: {}}
```

After that, a `Certificate` or an annotated `Ingress` works as with Let's Encrypt. step-ca checks each name over HTTP or DNS, so it must
be able to reach it.

## Certificates without cert-manager

With the [step program](https://smallstep.com/docs/step-cli/) and the password from the Secret `my-ca-step-ca-provisioner`:

```sh
step ca certificate app.example.com app.crt app.key --ca-url https://my-ca-step-ca.my-namespace.svc:9000 --root example-root.crt --provisioner admin
step ca renew --daemon app.crt app.key --ca-url https://my-ca-step-ca.my-namespace.svc:9000 --root example-root.crt
step ca revoke --cert app.crt --key app.key --ca-url https://my-ca-step-ca.my-namespace.svc:9000 --root example-root.crt
```

A revoked certificate cannot be renewed any more. It stays valid until its end, which is why the certificates are short.

## Main options

| Option | Default | |
|---|---|---|
| `ca.name` | name of the installation | Stands in the certificates: "Example Root CA". Decide before the first installation |
| `ca.keyType` | `EC` | `RSA` for devices that know nothing else |
| `certificates.defaultDuration`, `maxDuration` | `24h` | Longer gives you more time when this authority is down |
| `certificates.allowedNames` | any name | For example `["*.apps.example.com"]`. A star stands for one part |
| `provisioners.acme`, `provisioners.admin` | on | Ways to ask for a certificate |
| `provisioners.extra` | none | Others, such as sign-in of people with OIDC, in the words of step-ca |
| `exposure.type`, `exposure.host` | `none` | A public address. The encryption ends at step-ca, never at the router |
| `database.mode` | `embedded` | `external`: your PostgreSQL. Needed for `ha.enabled` |
| `stepca.config` | | Any other setting of `ca.json` |

## Production

```yaml
ca: {name: Example, root: {existingSecret: example-root}}
certificates: {defaultDuration: 72h, maxDuration: 168h, allowedNames: ["*.apps.example.com"]}
exposure: {type: auto, host: ca.apps.example.com}
backup: {enabled: true}
objectStorage: {enabled: true, endpoint: https://s3.example.com, bucket: step-ca, existingSecret: step-ca-s3}
monitoring: {serviceMonitor: {enabled: true}, rules: {enabled: true}, dashboards: {enabled: true}}
```

**One server is often enough.** Certificates stay valid while it restarts, and clients try again. For two or more, use PostgreSQL:

```yaml
ha: {enabled: true}
database: {mode: external, external: {host: postgresql.example.com, sslMode: verify-full, existingSecret: step-ca-db}}
trustedCA: {existingConfigMap: company-ca}      # the authority of PostgreSQL's certificate
```

Changing between the two kinds of database does not carry over what was given out and revoked; the keys stay the same.

**On an Ingress controller,** the encrypted connection must pass through unopened. Set its annotation in `exposure.annotations`, for
example `nginx.ingress.kubernetes.io/ssl-passthrough: "true"`.

**With Argo CD** nothing special is needed: the chart itself makes no passwords, the Job in the cluster does.

## Restore

The backups have the list of certificates, the revocations and the ACME accounts. In a new cluster, first put the saved keys back
(`kubectl create -f step-ca-keys.yaml`), then install, then:

```sh
kubectl create job restore-1 --from=cronjob/my-ca-step-ca-restore
kubectl logs job/restore-1
kubectl delete pod my-ca-step-ca-0
```

`backup.restore` takes another backup than the latest. The database until then stays on the volume as `before-restore.db`.

## New intermediate

Ten years pass, or the key got into wrong hands. Put the Secret with the root key back if you took it away, then:

```sh
kubectl delete secret my-ca-step-ca-ca
kubectl delete job -l app.kubernetes.io/instance=my-ca,app.kubernetes.io/component=keys
helm upgrade my-ca step-ca --repo https://hygorhernane.github.io/ocp-charts --version 0.1.0 --reuse-values
kubectl delete pod my-ca-step-ca-0
```

Your machines go on trusting the authority, because the root is the same. The alert `StepCaOwnCertificateEnds` reminds you 90 days
before a certificate of the authority ends.

## Tested on

OpenShift 5.0, one node, policy `restricted-v2`, storage of OpenShift Data Foundation:

| What | Result |
|---|---|
| Demo | Ready after 32 s, with the keys made. The page renewed its certificate by itself after 6 minutes |
| Keys | The same after an upgrade, and after uninstalling and installing again. With both Secrets lost, the Job stops and says why. With the root key back, it makes a new intermediate key under the same root |
| Own root key, both ready-made keys, RSA keys | Work; `helm test` checks sign-in, root, ACME, and a request without permission |
| ACME | A certificate issued, renewed and revoked. A name that is not allowed, a wildcard, a too long duration and the renewal after revoking were refused |
| cert-manager | An `Issuer` with HTTP-01 delivered a certificate in 31 s |
| Pod deleted, pod killed, while a program asks without a pause | 90 certificates, all in the next backup. Longest wait 11.2 s |
| Two servers with PostgreSQL over TLS, both updated | 191 certificates, no request failed, longest wait 0.4 s |
| Backup | Restored into a new installation from the bucket alone, with its revocations and ACME accounts |
| Other projects | Reach none of its ports. The same project reaches only the two for certificates |
| Alerts | Seen firing: down, requests fail, numbers missing, own certificate ends, backup failed |

Not tested: plain Kubernetes, more than one node, an Ingress controller, sign-in with OIDC, DNS-01 and TLS-ALPN-01. Not part of this
chart: certificates for SSH and a list of revoked certificates (CRL).
