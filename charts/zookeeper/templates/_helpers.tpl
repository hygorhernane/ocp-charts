{{- define "zk.replicas" -}}{{ ternary (int .Values.ha.replicas) 1 .Values.ha.enabled }}{{- end -}}
{{- define "zk.headless" -}}{{ include "common.names.fullname" . | trunc 54 | trimSuffix "-" }}-headless{{- end -}}
{{- define "zk.secret" -}}{{ default (include "common.names.fullname" .) .Values.auth.existingSecret }}{{- end -}}
{{- define "zk.tlsSecret" -}}{{ default (printf "%s-tls" (include "common.names.fullname" .)) .Values.tls.existingSecret }}{{- end -}}
{{- define "zk.port" -}}{{ ternary 2281 2181 .Values.tls.enabled }}{{- end -}}
{{/* Secret of an account: its own, or the chart's. Call with (list $ $account). */}}
{{- define "zk.account" -}}{{ default (printf "%s-%s" (include "common.names.fullname" (first .)) (last .).name) (last .).existingSecret }}{{- end -}}
{{- define "zk.pods" -}}{{ $l := list }}{{ range $i := until (int (include "zk.replicas" .)) }}{{ $l = append $l (printf "%s-%d.%s.%s.svc" (include "common.names.fullname" $) $i (include "zk.headless" $) $.Release.Namespace) }}{{ end }}{{ $l | join " " }}{{- end -}}
{{- define "zk.connect" -}}{{ $p := include "zk.port" . }}{{ $l := list }}{{ range splitList " " (include "zk.pods" .) }}{{ $l = append $l (printf "%s:%s" . $p) }}{{ end }}{{ $l | join "," }}{{- end -}}

{{- define "zk.resources" -}}
{{- if .Values.resources -}}
{{- toYaml .Values.resources -}}
{{- else -}}
{{- $p := index (dict "small" (list "100m" "2" "512Mi") "medium" (list "250m" "4" "1Gi") "large" (list "1" "8" "4Gi")) .Values.size -}}
requests: {cpu: {{ index $p 0 | quote }}, memory: {{ index $p 2 }}}
limits: {cpu: {{ index $p 1 | quote }}, memory: {{ index $p 2 }}}
{{- end -}}
{{- end -}}

{{- define "zk.validate" -}}
{{- $v := .Values -}}{{- $full := include "common.names.fullname" . -}}
{{- if and $v.ha.enabled (not $v.persistence.data.enabled) -}}{{ fail "ha.enabled needs persistence.data.enabled: servers that forget cannot be trusted with a vote" }}{{- end -}}
{{- $old := lookup "apps/v1" "StatefulSet" .Release.Namespace $full -}}
{{- if $old -}}{{- if ne (int $old.spec.replicas) (int (include "zk.replicas" .)) -}}
{{- fail (printf "this installation has %d server(s) and would get %s. ZooKeeper could lose data on the way, so it is a new installation with a restored backup: see \"One server or three\" in the README" (int $old.spec.replicas) (include "zk.replicas" .)) -}}
{{- end -}}{{- end -}}
{{- $seen := list "super" -}}
{{- range $v.auth.accounts -}}{{- if has .name $seen -}}{{ fail (printf "auth.accounts: the name %q is taken" .name) }}{{- end -}}{{- $seen = append $seen .name -}}
{{- if and (not .existingSecret) (has .name (list "tls" "ca")) -}}{{ fail (printf "auth.accounts: the chart uses the Secret name of %q itself; take another name or existingSecret" .name) }}{{- end -}}{{- end -}}
{{- if and $v.tls.verifyClients (not $v.tls.enabled) -}}{{ fail "tls.verifyClients needs tls.enabled" }}{{- end -}}
{{- if and $v.backup.enabled (not $v.persistence.backup.enabled) (not $v.objectStorage.enabled) -}}{{ fail "backup.enabled needs a place that stays: persistence.backup.enabled or objectStorage.enabled" }}{{- end -}}
{{- if $v.objectStorage.enabled -}}
{{- if not $v.backup.enabled -}}{{ fail "objectStorage is for the backups: set backup.enabled too" }}{{- end -}}
{{- include "common.validate.required" (dict "value" $v.objectStorage.bucket "name" "objectStorage.bucket" "hint" "the bucket for the backups") -}}
{{- include "common.validate.required" (dict "value" $v.objectStorage.existingSecret "name" "objectStorage.existingSecret" "hint" "a Secret with the two keys of the bucket") -}}
{{- end -}}
{{- if and $v.monitoring.rules.enabled (not $v.monitoring.serviceMonitor.enabled) -}}{{ fail "monitoring.rules.enabled needs monitoring.serviceMonitor.enabled" }}{{- end -}}
{{- range $k, $_ := $v.zookeeper.config -}}
{{- if or (has $k (list "dataDir" "dataLogDir" "clientPort" "clientPortAddress" "secureClientPort" "secureClientPortAddress" "maxClientCnxns" "4lw.commands.whitelist" "sslQuorum" "portUnification" "fips-mode" "standaloneEnabled" "reconfigEnabled" "skipACL")) (regexMatch "^(server\\.|admin\\.|ssl\\.|authProvider|enforce\\.auth|metricsProvider\\.|dynamicConfig)" $k) -}}{{ fail (printf "zookeeper.config.%s is set by the chart: use its own option if there is one" $k) }}{{- end -}}
{{- end -}}
{{- end -}}

{{/* zoo.cfg. Between the servers everything is encrypted and both sides show their certificate; so does the administration port, which can hand out all data. */}}
{{- define "zk.config" -}}
{{- $v := .Values -}}{{- $local := ternary "127.0.0.1:" "" $v.tls.enabled -}}
{{- $c := dict "tickTime" 2000 "initLimit" 30 "syncLimit" 5 "autopurge.snapRetainCount" 3 "autopurge.purgeInterval" 6 -}}
{{- range $k, $x := mergeOverwrite $c (deepCopy $v.zookeeper.config) }}
{{ $k }}={{ $x }}
{{- end }}
dataDir=/data/data
dataLogDir=/data/log
maxClientCnxns={{ int $v.zookeeper.maxClientConnections }}
4lw.commands.whitelist=ruok,srvr
fips-mode={{ not $v.auth.enabled }}
admin.serverPort=8080
admin.forceHttps=true
admin.needClientAuth=true
admin.rateLimiterIntervalInMS=0
admin.snapshot.enabled={{ $v.backup.enabled }}
admin.restore.enabled={{ $v.backup.enabled }}
metricsProvider.className=org.apache.zookeeper.metrics.prometheus.PrometheusMetricsProvider
metricsProvider.httpPort=7000
ssl.quorum.keyStore.location=/tmp/zk/server.pem
ssl.quorum.keyStore.type=PEM
ssl.quorum.trustStore.location=/tls/ca.crt
ssl.quorum.trustStore.type=PEM
{{- if $v.auth.enabled }}
authProvider.sasl=org.apache.zookeeper.server.auth.SASLAuthenticationProvider
enforce.auth.enabled=true
enforce.auth.schemes=sasl
{{- else if $v.tls.verifyClients }}
enforce.auth.enabled=true
enforce.auth.schemes=x509
{{- end }}
{{- if $v.tls.enabled }}
secureClientPort=2281
ssl.keyStore.location=/tmp/zk/server.pem
ssl.keyStore.type=PEM
ssl.trustStore.location=/tls/ca.crt
ssl.trustStore.type=PEM
ssl.clientAuth={{ ternary "need" "none" $v.tls.verifyClients }}
{{- end }}
{{- if $v.ha.enabled }}
sslQuorum=true
ssl.quorum.clientHostnameVerification=false
{{- range $i, $p := splitList " " (include "zk.pods" .) }}
server.{{ add1 $i }}={{ $p }}:2888:3888;{{ $local }}2181
{{- end }}
{{- else }}
clientPort=2181
{{- if $v.tls.enabled }}
clientPortAddress=127.0.0.1
{{- end }}
{{- end }}
{{- end -}}

{{- define "zk.pod" -}}
serviceAccountName: {{ include "common.names.serviceAccount" . }}
automountServiceAccountToken: false
enableServiceLinks: false
{{- include "common.images.pullSecrets" . | nindent 0 }}
{{- include "common.security.pod" . | nindent 0 }}
{{- end -}}

{{/* For demo and helm test: ZooKeeper's own command line, as the first account. */}}
{{- define "zk.client.container" -}}
image: {{ include "common.images.image" (dict "image" .Values.image "context" $) }}
imagePullPolicy: {{ .Values.image.pullPolicy }}
{{ include "common.security.container" . }}
env:
  - {name: ZK_SERVER, value: {{ include "zk.connect" . | quote }}}
  - {name: PODS, value: {{ include "zk.pods" . | quote }}}
  - {name: PORT, value: {{ include "zk.port" . | quote }}}
  - {name: AUTH, value: {{ .Values.auth.enabled | quote }}}
  - {name: VERIFY, value: {{ .Values.tls.verifyClients | quote }}}
  - {name: BACKUP, value: {{ .Values.backup.enabled | quote }}}
  {{- if and .Values.auth.enabled .Values.auth.accounts }}
  {{- $a := first .Values.auth.accounts }}
  - {name: ZK_USER, value: {{ $a.name | quote }}}
  - {name: ZK_PASSWORD, valueFrom: {secretKeyRef: {name: {{ include "zk.account" (list $ $a) }}, key: password}}}
  {{- else if .Values.auth.enabled }}
  - {name: ZK_USER, value: super}
  - {name: ZK_PASSWORD, valueFrom: {secretKeyRef: {name: {{ include "zk.secret" . }}, key: super-password}}}
  {{- else }}
  - {name: ZK_USER, value: ""}
  {{- end }}
  {{- if .Values.tls.enabled }}
  - {name: ZK_CA, value: /tls/ca.crt}
  {{- if .Values.tls.verifyClients }}
  - {name: ZK_CERT, value: /tls/tls.crt}
  - {name: ZK_KEY, value: /tls/tls.key}
  {{- end }}
  {{- end }}
resources:
  requests: {cpu: 50m, memory: 128Mi}
  limits: {memory: 384Mi}
volumeMounts:
  - {name: scripts, mountPath: /scripts, readOnly: true}
  - {name: tmp, mountPath: /tmp}
  {{- if .Values.tls.enabled }}
  - {name: tls, mountPath: /tls, readOnly: true}
  {{- end }}
{{- end -}}

{{- define "zk.client.volumes" -}}
- {name: scripts, configMap: {name: {{ include "common.names.fullname" . }}-scripts}}
- {name: tmp, emptyDir: {}}
{{- if .Values.tls.enabled }}
- {name: tls, secret: {secretName: {{ include "zk.tlsSecret" . }}{{ if not .Values.tls.verifyClients }}, items: [{key: ca.crt, path: ca.crt}]{{ end }}}}
{{- end }}
{{- end -}}
