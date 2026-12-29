{{- define "odoo.replicas" -}}
{{- if .Values.ha.enabled -}}{{ max 2 (int .Values.replicaCount) }}{{- else -}}{{ int .Values.replicaCount }}{{- end -}}
{{- end -}}

{{- define "odoo.url" -}}
{{- if .Values.odoo.url -}}{{ trimSuffix "/" .Values.odoo.url }}
{{- else if .Values.exposure.host -}}{{ ternary "https" "http" .Values.exposure.tls.enabled }}://{{ .Values.exposure.host }}
{{- else -}}http://{{ include "common.names.fullname" . }}:{{ .Values.service.port }}
{{- end -}}
{{- end -}}

{{- define "odoo.sharedData" -}}
{{- if or .Values.persistence.data.existingClaim (eq .Values.persistence.data.accessMode "ReadWriteMany") -}}true{{- end -}}
{{- end -}}

{{- define "odoo.validate" -}}
{{- $many := or .Values.ha.enabled .Values.autoscaling.enabled (gt (int .Values.replicaCount) 1) -}}
{{- if and $many (ne (include "odoo.sharedData" .) "true") -}}
{{- fail "more than one replica needs shared data: set persistence.data.accessMode=ReadWriteMany (and a storageClass that supports it)" -}}
{{- end -}}
{{- if and (ne .Values.exposure.type "none") (not .Values.exposure.host) (not .Values.odoo.url) -}}
{{- fail "exposure.host is required: Odoo must know its public address, for example --set exposure.host=odoo.apps.example.com" -}}
{{- end -}}
{{- if and .Values.odoo.url (regexMatch "^https?://[^/]+/.+" (trimSuffix "/" .Values.odoo.url)) -}}
{{- fail "odoo.url must not contain a path" -}}
{{- end -}}
{{- if eq .Values.database.user "postgres" -}}
{{- fail "database.user=postgres: Odoo refuses to run as this user; use a user of its own" -}}
{{- end -}}
{{- if eq .Values.database.mode "external" -}}
{{- include "common.validate.required" (dict "value" .Values.database.external.host "name" "database.external.host" "hint" "address of your PostgreSQL server") -}}
{{- include "common.validate.required" (dict "value" .Values.database.external.existingSecret "name" "database.external.existingSecret" "hint" "Secret with the key db-password") -}}
{{- end -}}
{{- if .Values.odoo.smtp.enabled -}}
{{- include "common.validate.required" (dict "value" .Values.odoo.smtp.host "name" "odoo.smtp.host" "hint" "address of your mail server") -}}
{{- end -}}
{{- end -}}

{{- define "odoo.adminSecret" -}}{{ default (include "common.names.fullname" .) .Values.odoo.admin.existingSecret }}{{- end -}}
{{- define "odoo.dbSecret" -}}{{ ternary .Values.database.external.existingSecret (include "common.names.fullname" .) (eq .Values.database.mode "external") }}{{- end -}}

{{- define "odoo.workers" -}}
{{- if .Values.workers -}}{{ int .Values.workers }}{{- else -}}{{ index (dict "small" 3 "medium" 6 "large" 12) .Values.size }}{{- end -}}
{{- end -}}

{{/* Resources by size: Odoo's workers need more memory than the common presets. */}}
{{- define "odoo.web.resources" -}}
{{- $p := dict
  "small"  (dict "requests" (dict "cpu" "200m" "memory" "768Mi") "limits" (dict "memory" "2Gi"))
  "medium" (dict "requests" (dict "cpu" "1"    "memory" "2Gi")   "limits" (dict "memory" "5Gi"))
  "large"  (dict "requests" (dict "cpu" "2"    "memory" "4Gi")   "limits" (dict "memory" "10Gi")) -}}
{{- include "common.resources" (dict "resources" (default (index $p .Values.size) .Values.resources)) -}}
{{- end -}}

{{/* What the setup Job applies. */}}
{{- define "odoo.site" -}}
{{- $o := .Values.odoo -}}
{{- $smtp := ternary (dict "host" $o.smtp.host "port" (int $o.smtp.port) "security" $o.smtp.security "verify" $o.smtp.verifyCertificate "username" $o.smtp.username "from" $o.smtp.fromAddress) (dict) $o.smtp.enabled -}}
{{- dict "url" (include "odoo.url" .) "adminUser" $o.admin.username "language" $o.language "country" $o.country "timezone" $o.timezone "modules" (default list $o.modules) "parameters" (default dict $o.parameters) "smtp" $smtp "updateModules" .Values.setup.updateModules | toPrettyJson -}}
{{- end -}}

{{/* ---- Parts of the pods that run Odoo's code (web, cron, setup, test) ---- */}}

{{- define "odoo.container.common" -}}
image: {{ include "common.images.image" (dict "image" .Values.image "context" $) }}
imagePullPolicy: {{ .Values.image.pullPolicy }}
{{ include "common.security.container" . }}
{{- end -}}

{{/* CHART_CODE names the code this pod runs: the image and the add-on folders. */}}
{{- define "odoo.env" -}}
- {name: CHART_CODE, value: {{ printf "%s %s" (include "common.images.image" (dict "image" .Values.image "context" $)) (join "," (default list .Values.addons.paths)) | trim | quote }}}
- {name: CHART_URL, value: {{ include "odoo.url" . | quote }}}
- {name: ODOO_RC, value: /config/odoo.conf}
- {name: PGHOST, value: {{ ternary .Values.database.external.host (printf "%s-db" (include "common.names.fullname" .)) (eq .Values.database.mode "external") | quote }}}
- {name: PGPORT, value: {{ ternary .Values.database.external.port 5432 (eq .Values.database.mode "external") | int | quote }}}
- {name: PGDATABASE, value: {{ .Values.database.name | quote }}}
- {name: PGUSER, value: {{ .Values.database.user | quote }}}
- {name: PGSSLMODE, value: {{ ternary .Values.database.external.sslMode "prefer" (eq .Values.database.mode "external") }}}
- name: PGPASSWORD
  valueFrom: {secretKeyRef: {name: {{ include "odoo.dbSecret" . }}, key: db-password}}
{{- with .Values.extraEnv }}
{{ toYaml . }}
{{- end }}
{{- end -}}

{{- define "odoo.mounts" -}}
- {name: data, mountPath: /var/lib/odoo}
- {name: tmp, mountPath: /tmp}
- {name: scripts, mountPath: /scripts, readOnly: true}
- {name: gate, mountPath: /chart-addons/chart_gate, readOnly: true}
- {name: config, mountPath: /config, readOnly: true}
{{- end -}}

{{- define "odoo.volumes" -}}
{{- $full := include "common.names.fullname" . -}}
- name: data
  persistentVolumeClaim:
    claimName: {{ default (printf "%s-data" $full) .Values.persistence.data.existingClaim }}
- {name: tmp, emptyDir: {}}
- name: scripts
  configMap: {name: {{ $full }}-scripts}
- name: gate
  configMap: {name: {{ $full }}-gate}
- name: config
  configMap: {name: {{ $full }}-config}
{{- end -}}

{{- define "odoo.python" -}}/opt/odoo/venv/bin/python{{- end -}}

{{- define "odoo.initWait" -}}
- name: wait-for-setup
  {{- include "odoo.container.common" . | nindent 2 }}
  command: [{{ include "odoo.python" . }}, /scripts/wait.py]
  env: {{- include "odoo.env" . | nindent 4 }}
  volumeMounts: {{- include "odoo.mounts" . | nindent 4 }}
  resources:
    requests: {cpu: 20m, memory: 64Mi}
    limits: {memory: 256Mi}
{{- end -}}

{{/* Pod settings shared by every Odoo pod. */}}
{{- define "odoo.pod.common" -}}
serviceAccountName: {{ include "common.names.serviceAccount" . }}
automountServiceAccountToken: false
enableServiceLinks: false
{{- with include "common.images.pullSecrets" . }}
{{ trim . }}
{{- end }}
{{ include "common.security.pod" . }}
  {{- if not (dig "fsGroupChangePolicy" "" .Values.podSecurityContext) }}
  fsGroupChangePolicy: OnRootMismatch
  {{- end }}
{{- with .Values.nodeSelector }}
nodeSelector: {{- toYaml . | nindent 2 }}
{{- end }}
{{- with .Values.tolerations }}
tolerations: {{- toYaml . | nindent 2 }}
{{- end }}
{{- $aff := deepCopy .Values.affinity }}
{{- if ne (include "odoo.sharedData" .) "true" }}   {{- /* data on one node only: keep its pods together */}}
{{- $term := dict "topologyKey" "kubernetes.io/hostname" "labelSelector" (dict "matchLabels" (dict "app.kubernetes.io/instance" .Release.Name "app.kubernetes.io/name" (include "common.names.name" .) "odoo-data" "true")) }}
{{- $aff = merge $aff (dict "podAffinity" (dict "requiredDuringSchedulingIgnoredDuringExecution" (list $term))) }}
{{- end }}
{{- with $aff }}
affinity: {{- toYaml . | nindent 2 }}
{{- end }}
{{- end -}}

{{/* Labels of the pods that mount Odoo's data. No chart version: it would restart pods for nothing. */}}
{{- define "odoo.pod.labels" -}}
{{ include "common.labels.selector" . }}
odoo-data: "true"
{{- with .context.Values.commonLabels }}
{{ toYaml . }}
{{- end }}
{{- end -}}

{{/* Web and cron pods restart when odoo.conf or the scripts change; settings of the site are applied live by the Job. */}}
{{- define "odoo.pod.annotations" -}}
checksum/conf: {{ printf "%s%s%s" (include "odoo.conf" .) ((.Files.Glob "files/gate/*").AsConfig) ((.Files.Glob "files/scripts/*").AsConfig) | sha256sum }}
{{- end -}}

{{/* Odoo counts virtual memory, about 120 MiB more than a worker really uses. Above "soft" it replaces the worker. */}}
{{- define "odoo.conf" -}}
{{- $c := dict
  "data_dir" "/var/lib/odoo"
  "addons_path" (join "," (concat (list "/opt/odoo/src/odoo/addons" "/opt/odoo/src/addons" "/chart-addons") (default list .Values.addons.paths)))
  "server_wide_modules" "base,rpc,web,chart_gate"
  "db_name" .Values.database.name
  "dbfilter" (printf "^%s$" (.Values.database.name | regexQuoteMeta))
  "list_db" "False"
  "http_interface" "0.0.0.0"
  "http_port" "8069"
  "gevent_port" "8072"
  "proxy_mode" "True"
  "db_maxconn" "16"
  "limit_memory_soft" "805306368"
  "limit_memory_hard" "1610612736"
  "limit_time_cpu" "300"
  "limit_time_real" "600"
  "limit_time_real_cron" (toString (int .Values.cron.timeLimitSeconds)) -}}
{{- if and .Values.odoo.smtp.enabled .Values.odoo.smtp.fromAddress -}}{{- $_ := set $c "email_from" .Values.odoo.smtp.fromAddress -}}{{- end -}}
[options]
{{- range $k, $v := merge (dict) (default dict .Values.odoo.config) $c }}
{{ $k }} = {{ if kindIs "bool" $v }}{{ ternary "True" "False" $v }}{{ else if kindIs "float64" $v }}{{ if eq (floor $v) $v }}{{ int64 $v }}{{ else }}{{ $v }}{{ end }}{{ else }}{{ $v }}{{ end }}
{{- end }}
{{- end -}}

{{- define "odoo.setup.podSpec" -}}
restartPolicy: Never
{{ include "odoo.pod.common" . }}
terminationGracePeriodSeconds: 30
containers:
  - name: setup
    {{- include "odoo.container.common" . | nindent 4 }}
    command: [{{ include "odoo.python" . }}, /scripts/setup.py]
    env:
      {{- include "odoo.env" . | nindent 6 }}
      - {name: PGAPPNAME, value: odoo-setup}
      - {name: ODOO_PGAPPNAME, value: odoo-setup}
      - name: ADMIN_PASSWORD
        valueFrom: {secretKeyRef: {name: {{ include "odoo.adminSecret" . }}, key: admin-password}}
      {{- if and .Values.odoo.smtp.enabled .Values.odoo.smtp.existingSecret }}
      - name: SMTP_PASSWORD
        valueFrom: {secretKeyRef: {name: {{ .Values.odoo.smtp.existingSecret }}, key: smtp-password}}
      {{- end }}
    volumeMounts: {{- include "odoo.mounts" . | nindent 6 }}
    {{- include "common.resources" (dict "resources" .Values.setup.resources) | nindent 4 }}
volumes: {{- include "odoo.volumes" . | nindent 2 }}
{{- end -}}
