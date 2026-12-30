{{- define "kuma.secret" -}}{{ default (include "common.names.fullname" .) .Values.kuma.admin.existingSecret }}{{- end -}}
{{- define "kuma.hasCa" -}}{{ if or .Values.trustedCA.existingConfigMap .Values.trustedCA.openshift }}true{{ end }}{{- end -}}
{{- define "kuma.url" -}}
{{- if .Values.exposure.host -}}{{ ternary "https" "http" .Values.exposure.tls.enabled }}://{{ .Values.exposure.host }}
{{- else -}}http://{{ include "common.names.fullname" . }}:3001{{- end -}}
{{- end -}}

{{- define "kuma.validate" -}}
{{- $v := .Values -}}
{{- if and (ne $v.exposure.type "none") (not $v.exposure.host) -}}{{ fail "exposure.host is required: the public name of Uptime Kuma (or set exposure.type=none)" }}{{- end -}}
{{- if eq $v.database.mode "external" -}}
{{- include "common.validate.required" (dict "value" $v.database.external.host "name" "database.external.host" "hint" "the address of your MariaDB") -}}
{{- include "common.validate.required" (dict "value" $v.database.external.existingSecret "name" "database.external.existingSecret" "hint" "a Secret with the key db-password") -}}
{{- end -}}
{{- if and $v.monitoring.dashboards.enabled (not $v.monitoring.serviceMonitor.enabled) -}}{{ fail "monitoring.dashboards needs monitoring.serviceMonitor.enabled=true: without it there are no numbers to show" }}{{- end -}}
{{- $names := dict -}}
{{- range $v.kuma.monitors -}}{{- if hasKey $names .name -}}{{ fail (printf "kuma.monitors: the name %q is there twice" .name) }}{{- end -}}{{- $_ := set $names .name true -}}{{- end -}}
{{- end -}}

{{/* What setup.js puts in place: the values and, on request, the demo. */}}
{{- define "kuma.plan" -}}
{{- $k := .Values.kuma -}}
{{- $m := $k.monitors -}}{{- $p := $k.statusPages -}}
{{- if .Values.demo.enabled -}}
{{- $u := printf "http://%s-demo:8080" (include "common.names.fullname" .) -}}
{{- $d := dict "group" "Example shop" "interval" 20 "tags" (dict "demo" "yes") -}}
{{- $m = concat $m (list
  (merge (dict "name" "Shop page" "type" "keyword" "url" (printf "%s/" $u) "keyword" "Coffee shop" "description" "Is the page there, and is it the right one?") $d)
  (merge (dict "name" "Stock" "type" "json-query" "url" (printf "%s/stock" $u) "jsonPath" "espresso" "jsonPathOperator" ">" "expectedValue" "10" "description" "Is there enough espresso?") $d)
  (merge (dict "name" "Payment" "type" "http" "url" (printf "%s/payment" $u) "description" "Broken on purpose: the bank does not answer") $d)
  (merge (dict "name" "Shop door" "type" "port" "hostname" (printf "%s-demo" (include "common.names.fullname" .)) "port" 8080 "description" "Does the server accept connections?") $d)) -}}
{{- $p = append $p (dict "slug" "demo" "title" "Example shop" "description" "The status page of the demo. One service is broken on purpose." "groups" (list (dict "name" "Customers" "monitors" (list "Shop page" "Payment")) (dict "name" "Inside" "monitors" (list "Stock" "Shop door")))) -}}
{{- end -}}
{{- toPrettyJson (dict
  "monitors" $m "notifications" $k.notifications "statusPages" $p "timezone" $k.timezone
  "settings" (merge (deepCopy $k.settings) (dict "checkUpdate" false "trustProxy" (ne .Values.exposure.type "none") "primaryBaseURL" (include "kuma.url" .)))) -}}
{{- end -}}

{{- define "kuma.env" -}}
- {name: HOME, value: /tmp}
{{- if include "kuma.hasCa" . }}
- {name: NODE_EXTRA_CA_CERTS, value: /config/ca.pem}
{{- end }}
{{- with .Values.database }}
- {name: UPTIME_KUMA_DB_TYPE, value: {{ ternary "sqlite" "mariadb" (eq .mode "sqlite") }}}
{{- if eq .mode "external" }}
- {name: UPTIME_KUMA_DB_HOSTNAME, value: {{ .external.host | quote }}}
- {name: UPTIME_KUMA_DB_PORT, value: {{ .external.port | quote }}}
- {name: UPTIME_KUMA_DB_NAME, value: {{ .external.name | quote }}}
- {name: UPTIME_KUMA_DB_USERNAME, value: {{ .external.user | quote }}}
- {name: UPTIME_KUMA_DB_PASSWORD, valueFrom: {secretKeyRef: {name: {{ .external.existingSecret }}, key: db-password}}}
- {name: UPTIME_KUMA_DB_SSL, value: {{ .external.tls | quote }}}
{{- end }}
{{- end }}
{{- end -}}

{{- define "kuma.mounts" -}}
- {name: tmp, mountPath: /tmp}
- {name: config, mountPath: /config}
- {name: data, mountPath: /app/data}
{{- end -}}

{{- define "kuma.container" -}}
image: {{ include "common.images.image" (dict "image" .Values.image "context" $) }}
imagePullPolicy: {{ .Values.image.pullPolicy }}
{{ include "common.security.container" . }}
{{- end -}}

{{- define "kuma.pod" -}}
serviceAccountName: {{ include "common.names.serviceAccount" . }}
automountServiceAccountToken: false
enableServiceLinks: false
{{- with include "common.images.pullSecrets" . }}
{{ trim . }}
{{- end }}
{{ include "common.security.pod" . }}
{{- with .Values.nodeSelector }}
nodeSelector: {{- toYaml . | nindent 2 }}
{{- end }}
{{- with .Values.tolerations }}
tolerations: {{- toYaml . | nindent 2 }}
{{- end }}
{{- with .Values.affinity }}
affinity: {{- toYaml . | nindent 2 }}
{{- end }}
{{- end -}}
