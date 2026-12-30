{{- define "qd.replicas" -}}{{ ternary (int .Values.ha.replicas) 1 .Values.ha.enabled }}{{- end -}}
{{- define "qd.headless" -}}{{ include "common.names.fullname" . | trunc 54 | trimSuffix "-" }}-headless{{- end -}}
{{- define "qd.secret" -}}{{ default (include "common.names.fullname" .) .Values.qdrant.existingSecret }}{{- end -}}
{{- define "qd.tlsSecret" -}}{{ default (printf "%s-tls" (include "common.names.fullname" .)) .Values.tls.existingSecret }}{{- end -}}
{{- define "qd.scheme" -}}{{ ternary "https" "http" .Values.tls.enabled }}{{- end -}}
{{- define "qd.first" -}}https://{{ include "common.names.fullname" . }}-0.{{ include "qd.headless" . }}.{{ .Release.Namespace }}.svc:6335{{- end -}}

{{- define "qd.resources" -}}
{{- if .Values.resources -}}
{{- toYaml .Values.resources -}}
{{- else -}}
{{- $p := index (dict "small" (list "100m" "2" "512Mi" "1Gi") "medium" (list "500m" "4" "2Gi" "4Gi") "large" (list "2" "8" "8Gi" "16Gi")) .Values.size -}}
requests: {cpu: {{ index $p 0 | quote }}, memory: {{ index $p 2 }}}
limits: {cpu: {{ index $p 1 | quote }}, memory: {{ index $p 3 }}}      # the processors decide how many workers start
{{- end -}}
{{- end -}}

{{- define "qd.validate" -}}
{{- $v := .Values -}}{{- $type := include "common.exposure.type" . -}}{{- $full := include "common.names.fullname" . -}}
{{- if and $v.ha.enabled (not $v.persistence.data.enabled) -}}{{ fail "ha.enabled needs persistence.data.enabled: a server that comes back empty is a stranger to the others" }}{{- end -}}
{{- if and $v.ha.enabled (gt (int $v.ha.copies) (int $v.ha.replicas)) -}}{{ fail (printf "ha.copies=%d: there are only %d servers" (int $v.ha.copies) (int $v.ha.replicas)) }}{{- end -}}
{{- $old := lookup "apps/v1" "StatefulSet" .Release.Namespace $full -}}
{{- if $old -}}{{- if gt (int $old.spec.replicas) (int (include "qd.replicas" .)) -}}
{{- if ne (toString (dig "metadata" "annotations" "qdrant/may-shrink-to" "" $old)) (include "qd.replicas" .) -}}
{{- fail (printf "this would take away %d server(s) with the data on them. First move their data and remove them from the group, see \"Fewer servers\" in the README" (sub (int $old.spec.replicas) (int (include "qd.replicas" .)))) -}}
{{- end -}}
{{- end -}}{{- end -}}
{{- if $v.snapshots.s3.enabled -}}
{{- include "common.validate.required" (dict "value" $v.snapshots.s3.bucket "name" "snapshots.s3.bucket" "hint" "the bucket for the snapshots") -}}
{{- include "common.validate.required" (dict "value" $v.snapshots.s3.existingSecret "name" "snapshots.s3.existingSecret" "hint" "a Secret with AWS_ACCESS_KEY_ID and AWS_SECRET_ACCESS_KEY") -}}
{{- end -}}
{{- if and $v.backup.enabled (not $v.snapshots.volume.enabled) (not $v.snapshots.s3.enabled) -}}{{ fail "backup.enabled needs a place that stays: snapshots.volume.enabled or snapshots.s3.enabled" }}{{- end -}}
{{- if ne $type "none" -}}
{{- include "common.validate.required" (dict "value" $v.exposure.host "name" "exposure.host" "hint" "the public name, or set exposure.type=none") -}}
{{- if not $v.exposure.tls.enabled -}}{{ fail "exposure.tls.enabled=false would send the keys readable through other networks" }}{{- end -}}
{{- if and $v.tls.enabled (ne $v.exposure.tls.termination "passthrough") -}}{{ fail "with tls.enabled Qdrant speaks TLS itself: set exposure.tls.termination=passthrough" }}{{- end -}}
{{- if and (not $v.tls.enabled) (eq $v.exposure.tls.termination "passthrough") -}}{{ fail "exposure.tls.termination=passthrough needs tls.enabled" }}{{- end -}}
{{- if and $v.tls.enabled (eq $type "ingress") (not $v.exposure.annotations) -}}{{ fail "an Ingress in front of tls.enabled needs the annotation of your ingress controller for TLS passthrough: set it in exposure.annotations" }}{{- end -}}
{{- end -}}
{{- if and $v.monitoring.rules.enabled (not $v.monitoring.serviceMonitor.enabled) -}}{{ fail "monitoring.rules.enabled needs monitoring.serviceMonitor.enabled" }}{{- end -}}
{{- $c := $v.qdrant.config -}}
{{- range $k := list "tls" "cluster.enabled" "cluster.p2p" "service.api_key" "service.alt_api_key" "service.read_only_api_key" "service.jwt_rbac" "service.jwt_secret" "service.alt_jwt_secret" "service.jwt_require_access_claim" "service.enforce_internal_auth" "service.enable_tls" "service.http_port" "service.grpc_port" "service.metrics_port" "service.host" "storage.storage_path" "storage.snapshots_path" "storage.snapshots_config" "audit" -}}
{{- $p := splitList "." $k -}}
{{- if or (and (eq (len $p) 1) (hasKey $c $k)) (and (eq (len $p) 2) (hasKey (default dict (index $c (first $p))) (last $p))) -}}{{ fail (printf "qdrant.config.%s is set by the chart: use its own option, or the Secret for keys" $k) }}{{- end -}}
{{- end -}}
{{- end -}}

{{/* Qdrant's settings; it reads JSON as YAML. The keys come from the Secret, by the environment. */}}
{{- define "qd.config" -}}
{{- $v := .Values -}}
{{- $snap := dict "snapshots_storage" "local" -}}
{{- with $v.snapshots.s3 -}}{{- if .enabled -}}
{{- $s3 := dict "bucket" .bucket "region" .region "prefix" (printf "%s/%s" $.Release.Namespace (include "common.names.fullname" $)) -}}{{- if .endpoint -}}{{- $_ := set $s3 "endpoint_url" .endpoint -}}{{- end -}}
{{- $snap = dict "snapshots_storage" "s3" "s3_config" $s3 -}}
{{- end -}}{{- end -}}
{{- $service := dict "host" "0.0.0.0" "http_port" 6333 "grpc_port" 6334 "enable_tls" $v.tls.enabled "enable_cors" $v.qdrant.cors "jwt_rbac" $v.qdrant.tokens "jwt_require_access_claim" true "enforce_internal_auth" true "enable_snapshot_url_recovery" $v.qdrant.recoverFromUrl "hide_jwt_dashboard" (not $v.qdrant.tokens) -}}
{{- if $v.monitoring.serviceMonitor.enabled -}}{{- $_ := set $service "metrics_port" 6340 -}}{{- $_ := set $service "metrics_prefix" "qdrant_" -}}{{- end -}}
{{- $c := dict "log_level" "INFO" "telemetry_disabled" true "service" $service
  "storage" (dict "storage_path" "/qdrant/storage" "snapshots_path" "/qdrant/snapshots" "temp_path" "/qdrant/snapshots/tmp" "snapshots_config" $snap "collection" (dict "replication_factor" (ternary (int $v.ha.copies) 1 $v.ha.enabled)))
  "cluster" (dict "enabled" true "p2p" (dict "port" 6335 "enable_tls" true))
  "tls" (dict "cert" "/tls/tls.crt" "key" "/tls/tls.key" "ca_cert" "/tls/ca.crt" "cert_ttl" 3600) -}}
{{- if $v.qdrant.audit.enabled -}}{{- $_ := set $c "audit" (dict "enabled" true "dir" "/qdrant/storage/audit" "rotation" "daily" "max_log_files" (int $v.qdrant.audit.keepDays) "trust_forwarded_headers" (and (ne (include "common.exposure.type" .) "none") (eq $v.exposure.tls.termination "edge"))) -}}{{- end -}}
{{- toRawJson (mergeOverwrite $c (deepCopy $v.qdrant.config)) -}}
{{- end -}}

{{/* What the pods with Python have in common: demo, backup, helm test. */}}
{{- define "qd.tools.pod" -}}
serviceAccountName: {{ include "common.names.serviceAccount" . }}
automountServiceAccountToken: false
enableServiceLinks: false
{{- include "common.images.pullSecrets" . | nindent 0 }}
{{- include "common.security.pod" . | nindent 0 }}
volumes:
  - {name: scripts, configMap: {name: {{ include "common.names.fullname" . }}-scripts}}
  - {name: secrets, secret: {secretName: {{ include "qd.secret" . }}}}
  - {name: tls, secret: {secretName: {{ include "qd.tlsSecret" . }}, items: [{key: ca.crt, path: ca.crt}]}}
{{- end -}}

{{- define "qd.tools.container" -}}
image: {{ include "common.images.image" (dict "image" .Values.tools.image "context" $) }}
imagePullPolicy: {{ .Values.tools.image.pullPolicy }}
{{ include "common.security.container" . }}
env:
  - {name: PYTHONDONTWRITEBYTECODE, value: "1"}
  - {name: PYTHONUNBUFFERED, value: "1"}
  - {name: SERVER, value: "{{ include "qd.scheme" . }}://{{ include "common.names.fullname" . }}.{{ .Release.Namespace }}.svc:6333"}
  - {name: PODS, value: "{{ range $i := until (int (include "qd.replicas" .)) }}{{ include "qd.scheme" $ }}://{{ include "common.names.fullname" $ }}-{{ $i }}.{{ include "qd.headless" $ }}.{{ $.Release.Namespace }}.svc:6333 {{ end }}"}
  - {name: TOKENS, value: {{ .Values.qdrant.tokens | quote }}}
  - {name: RECOVER_FROM_URL, value: {{ .Values.qdrant.recoverFromUrl | quote }}}
  - {name: COPIES, value: {{ ternary (int .Values.ha.copies) 1 .Values.ha.enabled | quote }}}
  - {name: KEEP, value: {{ .Values.backup.keep | quote }}}
resources:
  requests: {cpu: 20m, memory: 48Mi}
  limits: {memory: 192Mi}
volumeMounts:
  - {name: scripts, mountPath: /scripts, readOnly: true}
  - {name: secrets, mountPath: /secrets, readOnly: true}
  - {name: tls, mountPath: /tls, readOnly: true}
{{- end -}}
