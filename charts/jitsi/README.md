# Jitsi Meet

[Jitsi Meet](https://jitsi.org/meet) video meetings for OpenShift and Kubernetes: people join in the browser, with
nothing to install. Runs under OpenShift's default `restricted-v2` policy with no extra permissions: any user ID, no
capabilities, read-only root filesystem.

- **Complete.** Web pages, XMPP server (Prosody), conference focus (Jicofo) and one or more video bridges.
- **Open or with sign-in.** Let anybody start a meeting, or only your accounts, while guests can still join.
- **Closed by default.** Only the web address and the bridges' UDP ports can be reached.
- **Stores nothing.** No database and no volumes.

## Before you install

Sound and pictures do not pass through the Route: browsers send them to the video bridge over **UDP**. Choose one way,
and open the port in your firewall:

| `bridge.media.type` | Address for `bridge.media.publicIPs` | Port |
|---|---|---|
| `loadBalancer` | the IP of the load balancer (for example from MetalLB) | `10000` |
| `nodePort` | the IP of one or more nodes | a free one from 30000 to 32767 |

## Install

```sh
helm install meet jitsi --repo https://hygorhernane.github.io/ocp-charts --version 0.1.0 \
  --set exposure.host=meet.apps.example.com \
  --set bridge.media.type=nodePort --set bridge.media.port=31000 --set 'bridge.media.publicIPs={192.0.2.10}'
helm test meet
```

The host and the addresses are required. Browsers allow camera and microphone only with HTTPS; on OpenShift the Route
does this. For an Ingress set `exposure.ingress.className` and `exposure.ingress.tlsSecretName`, and a long timeout for
websockets.

If a meeting works with two people but goes silent with the third, the UDP port is closed: two people talk directly,
from three on the bridge is needed.

## Main options

| Key | Default | Meaning |
|---|---|---|
| `image.tag` and the tags of `bridge`, `xmpp`, `focus` | `11653` | Jitsi release: always change all four |
| `size` | `small` | Java memory of each bridge: 1, 2 or 4 GB |
| `ha.enabled` | `false` | 2 or more web pods and bridges, disruption budgets |
| `bridge.replicas` | `1` | Bridges; each one takes the next UDP port |
| `bridge.media.*` | `loadBalancer`, `10000` | See above; `annotations` go to the Services |
| `jitsi.login.enabled` | `false` | Only accounts can start a meeting |
| `jitsi.login.usersSecret` | empty | Secret with one key per account; empty: one account `admin` |
| `jitsi.maxParticipants` | `0` | Limit of one meeting |
| `jitsi.language` | `en` | For example `ptBR`; the visitor's own choice wins |
| `jitsi.config` | `{}` | Any other setting of Jitsi's `config.js` |
| `exposure.type` | `auto` | Route on OpenShift, Ingress elsewhere |

All options: `values.yaml`, checked by `values.schema.json`.

**Without `jitsi.login.enabled`, anybody who has the address can use your server.** With it:

```sh
kubectl create secret generic meet-users --from-literal=ana=... --from-literal=bruno=...
```

```yaml
jitsi:
  login: {enabled: true, usersSecret: meet-users}
```

After a change of the accounts: `kubectl rollout restart deployment/meet-jitsi-xmpp`. This ends the running meetings.

## Production

```yaml
size: medium
ha: {enabled: true}
exposure: {host: meet.example.com}
jitsi:
  existingSecret: meet-inner            # keys jicofo-password, jvb-password
  login: {enabled: true, usersSecret: meet-users}
bridge:
  replicas: 2
  media:
    type: loadBalancer
    publicIPs: [192.0.2.20]
    annotations: {metallb.io/loadBalancerIPs: 192.0.2.20, metallb.io/allow-shared-ip: meet}   # both bridges on one address
```

When a bridge goes away, its meetings move to another one. Prosody and Jicofo always run once, because Jitsi keeps the
meetings in their memory: when one of these pods is replaced, running meetings are interrupted. So run `helm upgrade`
when nobody is meeting.

**Argo CD and other GitOps tools:** set the `existingSecret` options. They only render the chart, so a generated
password would change on every sync.

## Tested on

OpenShift Local 5.0, with test programs that speak like a browser: two people in one room with an offer of the bridge
for sound and pictures, the bridge's websocket through the Route, and its UDP port through a NodePort, from inside the
cluster; two web pods and two bridges, a web pod deleted under load with no failed request, a bridge deleted and the
meeting moved to the other; sign-in, refused guests and wrong passwords, and the participant limit.

Not tested: real browsers with camera and sound, a LoadBalancer Service, many people at once, networks that block UDP,
plain Kubernetes (only rendered).

## Not in this version

Recording and streaming (Jibri), telephone (Jigasi), a TURN server for networks that block UDP, sign-in with OIDC, LDAP
or tokens, shared notes (Etherpad), metrics.
