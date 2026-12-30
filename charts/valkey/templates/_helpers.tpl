{{- define "valkey.replicas" -}}{{ ternary (int .Values.ha.replicas) 1 .Values.ha.enabled }}{{- end -}}
{{- define "valkey.headless" -}}{{ include "common.names.fullname" . | trunc 54 | trimSuffix "-" }}-headless{{- end -}}
{{- define "valkey.secret" -}}{{ default (include "common.names.fullname" .) .Values.valkey.existingSecret }}{{- end -}}
{{- define "valkey.secretKey" -}}{{ ternary .Values.valkey.existingSecretKey "valkey-password" (ne .Values.valkey.existingSecret "") }}{{- end -}}
{{- define "valkey.tlsSecret" -}}{{ default (printf "%s-tls" (include "common.names.fullname" .)) .Values.tls.existingSecret }}{{- end -}}

{{- define "valkey.maxMemory" -}}
{{- if .Values.valkey.maxMemory -}}{{ .Values.valkey.maxMemory }}
{{- else if .Values.resources -}}{{ fail "valkey.maxMemory is required with your own resources: about 60 to 70 percent of the memory limit, for example 700mb for 1Gi" }}
{{- else -}}{{ get (dict "small" "160mb" "medium" "700mb" "large" "3gb") .Values.size }}{{- end -}}
{{- end -}}

{{- define "valkey.validate" -}}
{{- if and .Values.ha.enabled (not .Values.persistence.data.enabled) -}}
{{- fail "ha.enabled needs persistence.data.enabled: a primary that restarts empty would empty its replicas too" -}}
{{- end -}}
{{- if and .Values.monitoring.serviceMonitor.enabled (not .Values.monitoring.exporter.enabled) -}}{{ fail "monitoring.serviceMonitor.enabled needs monitoring.exporter.enabled" }}{{- end -}}
{{- if and .Values.monitoring.rules.enabled (not .Values.monitoring.serviceMonitor.enabled) -}}{{ fail "monitoring.rules.enabled needs monitoring.serviceMonitor.enabled" }}{{- end -}}
{{- range $k, $v := .Values.valkey.config -}}
{{- if has $k (list "requirepass" "primaryauth" "masterauth" "port" "tls-port" "dir" "replicaof" "slaveof" "maxmemory" "maxmemory-policy" "appendonly" "bind" "protected-mode" "include" "daemonize" "logfile") -}}
{{- fail (printf "valkey.config.%s is set by the chart: use its own option (valkey.maxMemory, valkey.maxMemoryPolicy, persistence.data, tls, valkey.existingSecret)" $k) -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{- define "valkey.tlsConf" -}}
{{- if .Values.tls.enabled }}
port 0
tls-port {{ .port }}
tls-cert-file /tls/tls.crt
tls-key-file /tls/tls.key
tls-ca-cert-file /tls/ca.crt
tls-auth-clients no
tls-replication yes
{{- else }}
port {{ .port }}
{{- end }}
{{- end -}}

{{- define "valkey.env" -}}
- {name: POD_NAME, valueFrom: {fieldRef: {fieldPath: metadata.name}}}
- {name: NAMESPACE, valueFrom: {fieldRef: {fieldPath: metadata.namespace}}}
- {name: SET, value: {{ include "common.names.fullname" . }}}
- {name: HEADLESS, value: {{ include "valkey.headless" . }}.{{ .Release.Namespace }}.svc}
- {name: SERVICE, value: {{ include "common.names.fullname" . }}}
- {name: HA, value: {{ .Values.ha.enabled | quote }}}
- {name: REPLICAS, value: {{ include "valkey.replicas" . | quote }}}
- {name: TLS_ENABLED, value: {{ .Values.tls.enabled | quote }}}
- {name: PERSISTENT, value: {{ .Values.persistence.data.enabled | quote }}}
{{- end -}}

{{- define "valkey.mounts" -}}
- {name: scripts, mountPath: /scripts, readOnly: true}
- {name: secrets, mountPath: /secrets, readOnly: true}
{{- if .Values.tls.enabled }}
- {name: tls, mountPath: /tls, readOnly: true}
{{- end }}
{{- end -}}

{{- define "valkey.volumes" -}}
- {name: scripts, configMap: {name: {{ include "common.names.fullname" . }}-scripts}}
- name: secrets
  secret:
    secretName: {{ include "valkey.secret" . }}
    items: [{key: {{ include "valkey.secretKey" . }}, path: password}]
{{- if .Values.tls.enabled }}
- name: tls
  secret: {secretName: {{ include "valkey.tlsSecret" . }}}
{{- end }}
{{- end -}}
