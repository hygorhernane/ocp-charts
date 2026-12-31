{{- define "plone.replicas" -}}
{{- if .Values.ha.enabled -}}{{ max 2 (int .Values.replicaCount) }}{{- else -}}{{ int .Values.replicaCount }}{{- end -}}
{{- end -}}

{{- define "plone.url" -}}
{{- if .Values.plone.url -}}{{ trimSuffix "/" .Values.plone.url }}
{{- else if .Values.exposure.host -}}{{ ternary "https" "http" .Values.exposure.tls.enabled }}://{{ .Values.exposure.host }}
{{- else -}}http://{{ include "common.names.fullname" . }}:{{ .Values.service.port }}
{{- end -}}
{{- end -}}

{{- define "plone.validate" -}}
{{- if and (ne .Values.exposure.type "none") (not .Values.exposure.host) (not .Values.plone.url) -}}
{{- fail "exposure.host is required: Plone must know its public address, for example --set exposure.host=portal.apps.example.com" -}}
{{- end -}}
{{- if and .Values.plone.url (regexMatch "^https?://[^/]+/.+" (trimSuffix "/" .Values.plone.url)) -}}
{{- fail "plone.url must not contain a path" -}}
{{- end -}}
{{- if eq .Values.database.mode "external" -}}
{{- include "common.validate.required" (dict "value" .Values.database.external.host "name" "database.external.host" "hint" "address of your PostgreSQL server") -}}
{{- include "common.validate.required" (dict "value" .Values.database.external.existingSecret "name" "database.external.existingSecret" "hint" "Secret with the key db-password") -}}
{{- end -}}
{{- include "common.validate.required" (dict "value" .Values.plone.admin.email "name" "plone.admin.email" "hint" "mail address of the administrator") -}}
{{- if .Values.plone.smtp.enabled -}}
{{- include "common.validate.required" (dict "value" .Values.plone.smtp.host "name" "plone.smtp.host" "hint" "address of your mail server") -}}
{{- end -}}
{{- if .Values.objectStorage.enabled -}}
{{- if not .Values.backup.enabled -}}{{- fail "objectStorage is only used for backups: set backup.enabled=true too" -}}{{- end -}}
{{- include "common.validate.required" (dict "value" .Values.objectStorage.bucket "name" "objectStorage.bucket" "hint" "name of the bucket") -}}
{{- include "common.validate.required" (dict "value" .Values.objectStorage.existingSecret "name" "objectStorage.existingSecret" "hint" "Secret with the two keys of the bucket") -}}
{{- end -}}
{{- if and .Values.backup.enabled (not .Values.persistence.backup.enabled) (not .Values.objectStorage.enabled) -}}
{{- fail "backups need a place: persistence.backup.enabled, objectStorage.enabled, or both" -}}
{{- end -}}
{{- if and .Values.monitoring.serviceMonitor.enabled (not .Values.monitoring.exporter.enabled) -}}
{{- fail "monitoring.serviceMonitor needs the numbers: set monitoring.exporter.enabled=true too" -}}
{{- end -}}
{{- end -}}

{{- define "plone.adminSecret" -}}{{ default (include "common.names.fullname" .) .Values.plone.admin.existingSecret }}{{- end -}}
{{- define "plone.dbSecret" -}}{{ ternary .Values.database.external.existingSecret (include "common.names.fullname" .) (eq .Values.database.mode "external") }}{{- end -}}

{{- define "plone.workers" -}}
{{- if .Values.workers -}}{{ int .Values.workers }}{{- else -}}{{ index (dict "small" 2 "medium" 3 "large" 4) .Values.size }}{{- end -}}
{{- end -}}

{{- define "plone.backend.resources" -}}
{{- $p := dict
  "small"  (dict "requests" (dict "cpu" "200m" "memory" "512Mi") "limits" (dict "memory" "1536Mi"))
  "medium" (dict "requests" (dict "cpu" "500m" "memory" "1Gi")   "limits" (dict "memory" "2Gi"))
  "large"  (dict "requests" (dict "cpu" "1"    "memory" "2Gi")   "limits" (dict "memory" "4Gi")) -}}
{{- include "common.resources" (dict "resources" (default (index $p .Values.size) .Values.resources)) -}}
{{- end -}}

{{- define "plone.frontend.resources" -}}
{{- $p := dict
  "small"  (dict "requests" (dict "cpu" "100m" "memory" "256Mi") "limits" (dict "memory" "1Gi"))
  "medium" (dict "requests" (dict "cpu" "500m" "memory" "512Mi") "limits" (dict "memory" "1536Mi"))
  "large"  (dict "requests" (dict "cpu" "1"    "memory" "1Gi")   "limits" (dict "memory" "2Gi")) -}}
{{- include "common.resources" (dict "resources" (default (index $p .Values.size) .Values.frontend.resources)) -}}
{{- end -}}

{{/* What the setup Job applies. */}}
{{- define "plone.site" -}}
{{- $o := .Values.plone -}}
{{- $smtp := dict -}}
{{- with $o.smtp -}}{{- if .enabled -}}
{{- $smtp = dict "host" .host "port" (int .port) "security" .security "username" .username "fromAddress" (default $o.admin.email .fromAddress) "fromName" (default $o.siteTitle .fromName) -}}
{{- end -}}{{- end -}}
{{- dict "adminUser" $o.admin.username "adminEmail" $o.admin.email "title" $o.siteTitle "description" $o.siteDescription "language" $o.language
  "timezone" $o.timezone "exampleContent" $o.exampleContent "demo" .Values.demo.enabled "addons" $o.addons "settings" (default dict $o.settings) "smtp" $smtp | toPrettyJson -}}
{{- end -}}

{{/* nginx: public address in the form Zope wants, scheme/host:port. */}}
{{- define "plone.nginx.site" -}}
{{- $u := urlParse (include "plone.url" .) -}}
{{- $host := ternary $u.host (printf "%s:%s" $u.host (ternary "443" "80" (eq $u.scheme "https"))) (contains ":" $u.host) -}}
{{- .Files.Get "files/nginx/site.conf" | replace "@BACKEND@" (printf "%s-backend" (include "common.names.fullname" .)) | replace "@VHOST@" (printf "%s/%s" $u.scheme $host)
  | replace "@SCHEME@" $u.scheme | replace "@NUMBERS@" (ternary "\nserver { listen 127.0.0.1:8083; access_log off; location = /numbers { stub_status; } location / { return 404; } }\n" "" .Values.monitoring.exporter.enabled) | replace "@UPLOAD@" (mul 2 (int .Values.plone.maxUploadSizeMB) | toString) | replace "@TIMEOUT@" (int .Values.requestTimeoutSeconds | toString) -}}
{{- end -}}

{{/* ---- Parts of the pods that run the backend's code (backend, setup, cron, test) ---- */}}

{{- define "plone.container.common" -}}
image: {{ include "common.images.image" (dict "image" .Values.image "context" $) }}
imagePullPolicy: {{ .Values.image.pullPolicy }}
{{ include "common.security.container" . }}
{{- end -}}

{{- define "plone.env" -}}
- {name: CHART_CODE, value: {{ include "common.images.image" (dict "image" .Values.image "context" $) | quote }}}
- {name: CHART_URL, value: {{ include "plone.url" . | quote }}}
- {name: PGHOST, value: {{ ternary .Values.database.external.host (printf "%s-db" (include "common.names.fullname" .)) (eq .Values.database.mode "external") | quote }}}
- {name: PGPORT, value: {{ ternary .Values.database.external.port 5432 (eq .Values.database.mode "external") | int | quote }}}
- {name: PGDATABASE, value: {{ .Values.database.name | quote }}}
- {name: PGUSER, value: {{ .Values.database.user | quote }}}
- {name: PGSSLMODE, value: {{ ternary .Values.database.external.sslMode "prefer" (eq .Values.database.mode "external") }}}
- name: PGPASSWORD
  valueFrom: {secretKeyRef: {name: {{ include "plone.dbSecret" . }}, key: db-password}}
- {name: RELSTORAGE_BLOB_CACHE_SIZE, value: "{{ int .Values.plone.blobCacheSizeMB }}mb"}
- {name: ZODB_CACHE_SIZE, value: {{ index (dict "small" "15000" "medium" "30000" "large" "50000") .Values.size | quote }}}
{{- with .Values.extraEnv }}
{{ toYaml . }}
{{- end }}
{{- end -}}

{{- define "plone.mounts" -}}
- {name: tmp, mountPath: /tmp}
- {name: scripts, mountPath: /scripts, readOnly: true}
- {name: config, mountPath: /config, readOnly: true}
{{- end -}}

{{- define "plone.volumes" -}}
{{- $full := include "common.names.fullname" . -}}
- name: tmp
  emptyDir: {sizeLimit: {{ add (mul 2 (int .Values.plone.blobCacheSizeMB)) (mul 4 (int .Values.plone.maxUploadSizeMB)) 1024 }}Mi}
- name: scripts
  configMap: {name: {{ $full }}-scripts}
- name: config
  configMap: {name: {{ $full }}-config}
{{- end -}}

{{- define "plone.python" -}}/opt/plone/bin/python{{- end -}}

{{/* Pod settings shared by every pod of Plone. "component": pods of it are spread over the nodes. */}}
{{- define "plone.pod.common" -}}
{{- $ := .context -}}
serviceAccountName: {{ include "common.names.serviceAccount" $ }}
automountServiceAccountToken: false
enableServiceLinks: false
{{- with include "common.images.pullSecrets" $ }}
{{ trim . }}
{{- end }}
{{ include "common.security.pod" $ }}
{{- with $.Values.nodeSelector }}
nodeSelector: {{- toYaml . | nindent 2 }}
{{- end }}
{{- with $.Values.tolerations }}
tolerations: {{- toYaml . | nindent 2 }}
{{- end }}
{{- with $.Values.affinity }}
affinity: {{- toYaml . | nindent 2 }}
{{- end }}
{{- if and .component (or $.Values.ha.enabled $.Values.autoscaling.enabled) }}
topologySpreadConstraints:
  - maxSkew: 1
    topologyKey: kubernetes.io/hostname
    whenUnsatisfiable: ScheduleAnyway
    labelSelector:
      matchLabels: {{- include "common.labels.selector" (dict "context" $ "component" .component) | nindent 8 }}
{{- end }}
{{- end -}}

{{/* Labels of the pods. plone-code: may talk to the database. No chart version: it would restart pods for nothing. */}}
{{- define "plone.pod.labels" -}}
{{ include "common.labels.selector" . }}
{{- if ne .component "web" }}
plone-code: "true"
{{- end }}
{{- with .context.Values.commonLabels }}
{{ toYaml . }}
{{- end }}
{{- end -}}

{{/* PodDisruptionBudget and autoscaler for the website and the backend. */}}
{{- define "plone.scaling" -}}
{{- $ := .context -}}
{{- if or $.Values.ha.enabled $.Values.autoscaling.enabled }}
---
apiVersion: policy/v1
kind: PodDisruptionBudget
metadata:
  name: {{ .name }}
  labels: {{- include "common.labels.standard" (dict "context" $ "component" .component) | nindent 4 }}
spec:
  minAvailable: 1
  selector:
    matchLabels: {{- include "common.labels.selector" (dict "context" $ "component" .component) | nindent 6 }}
{{- end }}
{{- if $.Values.autoscaling.enabled }}
---
apiVersion: autoscaling/v2
kind: HorizontalPodAutoscaler
metadata:
  name: {{ .name }}
  labels: {{- include "common.labels.standard" (dict "context" $ "component" .component) | nindent 4 }}
spec:
  scaleTargetRef: {apiVersion: apps/v1, kind: Deployment, name: {{ .name }}}
  minReplicas: {{ $.Values.autoscaling.minReplicas }}
  maxReplicas: {{ $.Values.autoscaling.maxReplicas }}
  metrics:
    - type: Resource
      resource:
        name: cpu
        target: {type: Utilization, averageUtilization: {{ $.Values.autoscaling.targetCPUUtilizationPercentage }}}
{{- end }}
{{- end -}}

{{/* Names of CronJobs may have 52 characters. */}}
{{- define "plone.cronName" -}}{{ include "common.names.fullname" . | trunc 44 | trimSuffix "-" }}{{- end -}}

{{- define "plone.setup.podSpec" -}}
restartPolicy: Never
{{ include "plone.pod.common" (dict "context" $) }}
terminationGracePeriodSeconds: 30
containers:
  - {{- include "plone.setup.container" . | nindent 4 }}
volumes: {{- include "plone.volumes" . | nindent 2 }}
{{- end -}}

{{/* Also the last step of a restore. */}}
{{- define "plone.setup.container" -}}
name: setup
{{ include "plone.container.common" . }}
command: [{{ include "plone.python" . }}, /scripts/setup.py]
env:
  {{- include "plone.env" . | nindent 2 }}
  - name: ADMIN_PASSWORD
    valueFrom: {secretKeyRef: {name: {{ include "plone.adminSecret" . }}, key: admin-password}}
  {{- if and .Values.plone.smtp.enabled .Values.plone.smtp.existingSecret }}
  - name: SMTP_PASSWORD
    valueFrom: {secretKeyRef: {name: {{ .Values.plone.smtp.existingSecret }}, key: smtp-password}}
  {{- end }}
  {{- with .afterRestore }}
  - {name: AFTER_RESTORE, value: {{ . | quote }}}
  {{- end }}
  {{- if .Values.demo.enabled }}
  {{- range list "editor" "reader" }}
  - name: {{ upper . }}_PASSWORD
    valueFrom: {secretKeyRef: {name: {{ include "common.names.fullname" $ }}, key: demo-{{ . }}-password}}
  {{- end }}
  {{- end }}
volumeMounts: {{- include "plone.mounts" . | nindent 2 }}
{{- include "common.resources" (dict "resources" .Values.setup.resources) | nindent 0 }}
{{- end -}}

{{/* backup.py: how many stay, what comes back, and the bucket. */}}
{{- define "plone.backup.env" -}}
{{- $o := .Values.objectStorage -}}
{{- include "plone.env" . }}
- {name: KEEP, value: {{ int .Values.backup.keep | quote }}}
- {name: RESTORE, value: {{ .Values.backup.restore | quote }}}
- {name: VOLUME, value: {{ .Values.persistence.backup.enabled | quote }}}
- {name: BACKEND, value: {{ include "common.names.fullname" . }}-backend}
{{- if $o.enabled }}
- {name: S3_ENDPOINT, value: {{ $o.endpoint | quote }}}
- {name: S3_REGION, value: {{ $o.region | quote }}}
- {name: S3_BUCKET, value: {{ $o.bucket | quote }}}
- {name: S3_PREFIX, value: {{ default (printf "%s/%s" .Release.Namespace (include "common.names.fullname" .)) $o.prefix | quote }}}
- {name: S3_ID, valueFrom: {secretKeyRef: {name: {{ $o.existingSecret }}, key: {{ $o.accessKeyKey }}}}}
- {name: S3_KEY, valueFrom: {secretKeyRef: {name: {{ $o.existingSecret }}, key: {{ $o.secretKeyKey }}}}}
{{- end }}
{{- end -}}
