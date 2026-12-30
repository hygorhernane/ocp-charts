{{- define "ifx.secret" -}}{{ default (include "common.names.fullname" .) .Values.influxdb.existingSecret }}{{- end -}}
{{- define "ifx.tlsSecret" -}}{{ default (printf "%s-tls" (include "common.names.fullname" .)) .Values.tls.existingSecret }}{{- end -}}
{{- define "ifx.scheme" -}}{{ ternary "https" "http" .Values.tls.enabled }}{{- end -}}
{{- define "ifx.url" -}}{{ include "ifx.scheme" . }}://{{ include "common.names.fullname" . }}.{{ .Release.Namespace }}.svc:8086{{- end -}}

{{- define "ifx.resources" -}}
{{- if .Values.resources -}}
{{- toYaml .Values.resources -}}
{{- else -}}
{{- $p := index (dict "small" (list "100m" "2" "256Mi" "1Gi") "medium" (list "500m" "4" "1Gi" "4Gi") "large" (list "2" "8" "8Gi" "16Gi")) .Values.size -}}
requests: {cpu: {{ index $p 0 | quote }}, memory: {{ index $p 2 }}}
limits: {cpu: {{ index $p 1 | quote }}, memory: {{ index $p 3 }}}
{{- end -}}
{{- end -}}

{{/* 30d, 12h, 52w, 0 to seconds. */}}
{{- define "ifx.seconds" -}}
{{- $r := toString . -}}
{{- if eq $r "0" -}}0{{- else -}}{{ mul (int64 (regexFind "^[0-9]+" $r)) (index (dict "h" 3600 "d" 86400 "w" 604800) (regexFind "[hdw]$" $r)) }}{{- end -}}
{{- end -}}

{{- define "ifx.validate" -}}
{{- $v := .Values -}}{{- $type := include "common.exposure.type" . -}}
{{- $names := list $v.influxdb.bucket -}}
{{- range $v.influxdb.buckets -}}
{{- if has .name $names -}}{{ fail (printf "influxdb.buckets: %q is there twice; the first bucket is influxdb.bucket" .name) }}{{- end -}}{{- $names = append $names .name -}}
{{- end -}}
{{- if $v.demo.enabled -}}{{- if has "demo" $names -}}{{ fail "the name demo belongs to the example data while demo.enabled is on" }}{{- end -}}{{- $names = append $names "demo" -}}{{- end -}}
{{- $seen := list -}}
{{- range $a := $v.influxdb.accounts -}}
{{- if has $a.name $seen -}}{{ fail (printf "influxdb.accounts: %q is there twice" $a.name) }}{{- end -}}{{- $seen = append $seen $a.name -}}
{{- $all := concat (default list $a.read) (default list $a.write) -}}
{{- if not $all -}}{{ fail (printf "influxdb.accounts: %q may neither read nor write" $a.name) }}{{- end -}}
{{- range $all -}}{{- if not (has . $names) -}}{{ fail (printf "influxdb.accounts: %q uses the bucket %q, which is neither influxdb.bucket nor in influxdb.buckets" $a.name .) }}{{- end -}}{{- end -}}
{{- end -}}
{{- if and $v.backup.enabled (not $v.persistence.backup.enabled) (not $v.objectStorage.enabled) -}}{{ fail "backup.enabled needs a place that stays: persistence.backup.enabled or objectStorage.enabled" }}{{- end -}}
{{- if $v.objectStorage.enabled -}}
{{- if not $v.backup.enabled -}}{{ fail "objectStorage is for the backups: set backup.enabled too" }}{{- end -}}
{{- include "common.validate.required" (dict "value" $v.objectStorage.bucket "name" "objectStorage.bucket" "hint" "the bucket for the backups") -}}
{{- include "common.validate.required" (dict "value" $v.objectStorage.existingSecret "name" "objectStorage.existingSecret" "hint" "a Secret with the two keys of the bucket") -}}
{{- end -}}
{{- if ne $type "none" -}}
{{- include "common.validate.required" (dict "value" $v.exposure.host "name" "exposure.host" "hint" "the public name, or set exposure.type=none") -}}
{{- if not $v.exposure.tls.enabled -}}{{ fail "exposure.tls.enabled=false would send passwords and tokens readable through other networks" }}{{- end -}}
{{- if and $v.tls.enabled (eq $type "ingress") (not $v.exposure.annotations) -}}{{ fail "an Ingress in front of tls.enabled needs the annotation of your ingress controller for HTTPS to the pods: set it in exposure.annotations" }}{{- end -}}
{{- if and $v.tls.existingSecret $v.tls.enabled (eq $type "route") (not $v.exposure.tls.destinationCA) -}}{{ fail "exposure.tls.destinationCA is required with tls.existingSecret: the router must know the authority of that certificate (its ca.crt)" }}{{- end -}}
{{- end -}}
{{- if and $v.monitoring.rules.enabled (not $v.monitoring.serviceMonitor.enabled) -}}{{ fail "monitoring.rules.enabled needs monitoring.serviceMonitor.enabled" }}{{- end -}}
{{- range $k := list "tls-cert" "tls-key" "metrics-disabled" "pprof-disabled" "http-bind-address" "bolt-path" "sqlite-path" "engine-path" "reporting-disabled" "hardening-enabled" "session-length" "strong-passwords" "e2e-testing" "testing-always-allow-setup" "store" "assets-path" -}}
{{- if hasKey $v.influxdb.config $k -}}{{ fail (printf "influxdb.config.%s is set by the chart: use its own option if there is one" $k) }}{{- end -}}
{{- end -}}
{{- end -}}

{{/* InfluxDB's settings. The memory for questions follows size, so that a big question is refused and does not stop the server. */}}
{{- define "ifx.config" -}}
{{- $v := .Values -}}
{{- $p := index (dict "small" (list 4 128 256) "medium" (list 8 256 1024) "large" (list 16 512 4096)) $v.size -}}
{{- $c := dict "log-level" "info" "hardening-enabled" $v.influxdb.hardening "strong-passwords" true "pprof-disabled" true "metrics-disabled" (not $v.monitoring.serviceMonitor.enabled)
  "session-length" (int $v.influxdb.sessionMinutes) "query-concurrency" (index $p 0) "query-queue-size" 64 "query-memory-bytes" (mul (index $p 1) 1048576) "storage-cache-max-memory-size" (mul (index $p 2) 1048576) -}}
{{- if $v.tls.enabled -}}{{- $_ := set $c "tls-cert" "/tls/tls.crt" -}}{{- $_ := set $c "tls-key" "/tls/tls.key" -}}{{- end -}}
{{- toRawJson (mergeOverwrite $c (deepCopy $v.influxdb.config)) -}}
{{- end -}}

{{/* What the Job makes: buckets and accounts. */}}
{{- define "ifx.wanted" -}}
{{- $b := list -}}{{- range .Values.influxdb.buckets -}}{{- $b = append $b (dict "name" .name "seconds" (int64 (include "ifx.seconds" (default "0" .retention))) "description" (default "" .description)) -}}{{- end -}}
{{- $a := list -}}{{- range .Values.influxdb.accounts -}}{{- $a = append $a (dict "name" .name "read" (default list .read) "write" (default list .write)) -}}{{- end -}}
{{- toRawJson (dict "buckets" $b "accounts" $a) -}}
{{- end -}}

{{/* The chart's own certificate, made once for one rendering: .Values.tls.made has Ca, Crt, Key (base64) and Sum. */}}
{{- define "ifx.tls" -}}
{{- if not (hasKey .Values.tls "made") -}}
{{- $full := include "common.names.fullname" . -}}
{{- $hosts := list "localhost" $full (printf "%s.%s" $full .Release.Namespace) (printf "%s.%s.svc" $full .Release.Namespace) (printf "%s.%s.svc.cluster.local" $full .Release.Namespace) -}}
{{- $hosts = concat $hosts .Values.tls.extraHosts -}}{{- $sum := $hosts | join "," | sha256sum | trunc 16 -}}
{{- $old := lookup "v1" "Secret" .Release.Namespace (printf "%s-tls" $full) -}}
{{- if and $old $old.data (eq (dig "metadata" "annotations" "influxdb/hosts" "" $old) $sum) -}}
{{- $_ := set .Values.tls "made" (dict "Ca" (index $old.data "ca.crt") "Crt" (index $old.data "tls.crt") "Key" (index $old.data "tls.key") "Sum" $sum) -}}
{{- else -}}
{{- $ca := genCA (printf "%s-ca" $full | trunc 60) 3650 -}}{{- $crt := genSignedCert ($full | trunc 63) (list "127.0.0.1") $hosts 3650 $ca -}}
{{- $_ := set .Values.tls "made" (dict "Ca" ($ca.Cert | b64enc) "Crt" ($crt.Cert | b64enc) "Key" ($crt.Key | b64enc) "Sum" $sum) -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{/* What the pods with Python have in common: setup of buckets, demo, backup, helm test. */}}
{{- define "ifx.tools.pod" -}}
serviceAccountName: {{ include "common.names.serviceAccount" . }}
automountServiceAccountToken: false
enableServiceLinks: false
{{- include "common.images.pullSecrets" . | nindent 0 }}
{{- include "common.security.pod" . | nindent 0 }}
{{- end -}}

{{- define "ifx.tools.volumes" -}}
- {name: scripts, configMap: {name: {{ include "common.names.fullname" . }}-scripts}}
- {name: secrets, secret: {secretName: {{ include "ifx.secret" . }}}}
{{- if .Values.tls.enabled }}
- {name: ca, secret: {secretName: {{ include "ifx.tlsSecret" . }}, items: [{key: ca.crt, path: ca.crt}]}}
{{- end }}
{{- end -}}

{{- define "ifx.tools.container" -}}
image: {{ include "common.images.image" (dict "image" .Values.tools.image "context" $) }}
imagePullPolicy: {{ .Values.tools.image.pullPolicy }}
{{ include "common.security.container" . }}
resources:
  requests: {cpu: 10m, memory: 32Mi}
  limits: {memory: 192Mi}
{{- end -}}

{{- define "ifx.tools.env" -}}
- {name: PYTHONDONTWRITEBYTECODE, value: "1"}
- {name: PYTHONUNBUFFERED, value: "1"}
- {name: SERVER, value: {{ include "ifx.url" . | quote }}}
- {name: ORG, value: {{ .Values.influxdb.organization | quote }}}
- {name: BUCKET, value: {{ .Values.influxdb.bucket | quote }}}
- {name: ADMIN, value: {{ .Values.influxdb.adminUser | quote }}}
- {name: METRICS, value: {{ .Values.monitoring.serviceMonitor.enabled | quote }}}
{{- end -}}

{{- define "ifx.tools.mounts" -}}
- {name: scripts, mountPath: /scripts, readOnly: true}
- {name: secrets, mountPath: /secrets, readOnly: true}
{{- if .Values.tls.enabled }}
- {name: ca, mountPath: /ca, readOnly: true}
{{- end }}
{{- end -}}

{{- define "ifx.backup.python" -}}
{{- $o := .Values.objectStorage -}}
{{ include "ifx.tools.container" . }}
env:
  - {name: PYTHONDONTWRITEBYTECODE, value: "1"}
  - {name: PYTHONUNBUFFERED, value: "1"}
  - {name: KEEP, value: {{ .Values.backup.keep | quote }}}
  - {name: VOLUME, value: {{ .Values.persistence.backup.enabled | quote }}}
  - {name: RESTORE, value: {{ .Values.backup.restore | quote }}}
  {{- if $o.enabled }}
  - {name: S3_ENDPOINT, value: {{ $o.endpoint | quote }}}
  - {name: S3_REGION, value: {{ $o.region | quote }}}
  - {name: S3_BUCKET, value: {{ $o.bucket | quote }}}
  - {name: S3_PREFIX, value: {{ default (printf "%s/%s" .Release.Namespace (include "common.names.fullname" .)) $o.prefix | quote }}}
  - {name: S3_ID, valueFrom: {secretKeyRef: {name: {{ $o.existingSecret }}, key: {{ $o.accessKeyKey }}}}}
  - {name: S3_KEY, valueFrom: {secretKeyRef: {name: {{ $o.existingSecret }}, key: {{ $o.secretKeyKey }}}}}
  {{- end }}
volumeMounts:
  - {name: scripts, mountPath: /scripts, readOnly: true}
  - {name: backup, mountPath: /backup}
  {{- if .Values.trustedCA.existingConfigMap }}
  - {name: company-ca, mountPath: /company-ca, readOnly: true}
  {{- end }}
{{- end -}}

{{- define "ifx.backup.influx" -}}
image: {{ include "common.images.image" (dict "image" .Values.image "context" $) }}
imagePullPolicy: {{ .Values.image.pullPolicy }}
{{ include "common.security.container" . }}
env:
  - {name: INFLUX_HOST, value: {{ include "ifx.url" . | quote }}}
  - {name: INFLUX_CONFIGS_PATH, value: /tmp/influx}
  - {name: INFLUX_TOKEN, valueFrom: {secretKeyRef: {name: {{ include "ifx.secret" . }}, key: admin-token}}}
  {{- if .Values.tls.enabled }}
  - {name: SSL_CERT_FILE, value: /ca/ca.crt}
  {{- end }}
resources:
  requests: {cpu: 50m, memory: 64Mi}
  limits: {memory: 512Mi}
volumeMounts:
  - {name: backup, mountPath: /backup}
  - {name: tmp, mountPath: /tmp}
  {{- if .Values.tls.enabled }}
  - {name: ca, mountPath: /ca, readOnly: true}
  {{- end }}
{{- end -}}
