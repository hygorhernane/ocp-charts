{{- define "openproject.replicas" -}}
{{- if .Values.ha.enabled -}}{{ max 2 (int .Values.replicaCount) }}{{- else -}}{{ int .Values.replicaCount }}{{- end -}}
{{- end -}}

{{- define "openproject.url" -}}
{{- if .Values.openproject.url -}}{{ trimSuffix "/" .Values.openproject.url }}
{{- else if .Values.exposure.host -}}{{ ternary "https" "http" .Values.exposure.tls.enabled }}://{{ .Values.exposure.host }}
{{- else -}}http://{{ include "common.names.fullname" . }}:{{ .Values.service.port }}
{{- end -}}
{{- end -}}

{{- define "openproject.sharedData" -}}
{{- if or .Values.persistence.data.existingClaim (eq .Values.persistence.data.accessMode "ReadWriteMany") -}}true{{- end -}}
{{- end -}}

{{- define "openproject.validate" -}}
{{- $many := or .Values.ha.enabled .Values.autoscaling.enabled (gt (int .Values.replicaCount) 1) -}}
{{- if and $many (ne (include "openproject.sharedData" .) "true") -}}
{{- fail "more than one replica needs shared data: set persistence.data.accessMode=ReadWriteMany (and a storageClass that supports it)" -}}
{{- end -}}
{{- if and (ne .Values.exposure.type "none") (not .Values.exposure.host) (not .Values.openproject.url) -}}
{{- fail "exposure.host is required: OpenProject must know its public address, for example --set exposure.host=openproject.apps.example.com" -}}
{{- end -}}
{{- if and .Values.openproject.url (regexMatch "^https?://[^/]+/.+" (trimSuffix "/" .Values.openproject.url)) -}}
{{- fail "openproject.url must not contain a path" -}}
{{- end -}}
{{- if eq .Values.database.mode "external" -}}
{{- include "common.validate.required" (dict "value" .Values.database.external.host "name" "database.external.host" "hint" "address of your PostgreSQL server") -}}
{{- include "common.validate.required" (dict "value" .Values.database.external.existingSecret "name" "database.external.existingSecret" "hint" "Secret with the key db-password") -}}
{{- end -}}
{{- if eq .Values.cache.mode "external" -}}
{{- include "common.validate.required" (dict "value" .Values.cache.external.host "name" "cache.external.host" "hint" "address of your memcached server") -}}
{{- end -}}
{{- include "common.validate.required" (dict "value" .Values.openproject.admin.email "name" "openproject.admin.email" "hint" "mail address of the administrator") -}}
{{- if .Values.openproject.smtp.enabled -}}
{{- include "common.validate.required" (dict "value" .Values.openproject.smtp.host "name" "openproject.smtp.host" "hint" "address of your mail server") -}}
{{- end -}}
{{- end -}}

{{- define "openproject.adminSecret" -}}{{ default (include "common.names.fullname" .) .Values.openproject.admin.existingSecret }}{{- end -}}
{{- define "openproject.dbSecret" -}}{{ ternary .Values.database.external.existingSecret (include "common.names.fullname" .) (eq .Values.database.mode "external") }}{{- end -}}

{{- define "openproject.appSecret" -}}{{ default (include "common.names.fullname" .) .Values.openproject.existingSecret }}{{- end -}}

{{- define "openproject.workers" -}}
{{- if .Values.workers -}}{{ int .Values.workers }}{{- else -}}{{ index (dict "small" 2 "medium" 3 "large" 6) .Values.size }}{{- end -}}
{{- end -}}

{{- define "openproject.web.resources" -}}
{{- $p := dict
  "small"  (dict "requests" (dict "cpu" "250m" "memory" "1Gi")   "limits" (dict "memory" "2Gi"))
  "medium" (dict "requests" (dict "cpu" "1"    "memory" "2Gi")   "limits" (dict "memory" "4Gi"))
  "large"  (dict "requests" (dict "cpu" "2"    "memory" "4Gi")   "limits" (dict "memory" "8Gi")) -}}
{{- include "common.resources" (dict "resources" (default (index $p .Values.size) .Values.resources)) -}}
{{- end -}}

{{/* Public address of the server for writing documents together. */}}
{{- define "openproject.collaborationUrl" -}}
{{- if .Values.collaboration.url -}}{{ .Values.collaboration.url }}
{{- else -}}{{ include "openproject.url" . | replace "http" "ws" }}/hocuspocus
{{- end -}}
{{- end -}}

{{/* OpenProject's settings as variables. The values of openproject.settings win. */}}
{{- define "openproject.conf" -}}
{{- $o := .Values.openproject -}}
{{- $url := urlParse (include "openproject.url" .) -}}
{{- $c := dict
  "host_name" $url.host
  "https" (eq $url.scheme "https")
  "app_title" $o.siteTitle
  "default_language" $o.language
  "user_default_timezone" $o.timezone
  "attachment_max_size" (mul $o.maxUploadSizeMB 1024)
  "mail_from" (default $o.admin.email $o.smtp.fromAddress)
  "rails_cache_store" "memcache"
  "cache_memcache_server" (ternary (printf "%s:%v" .Values.cache.external.host .Values.cache.external.port) (printf "%s-cache:11211" (include "common.names.fullname" .)) (eq .Values.cache.mode "external"))
  "security_badge_displayed" false
  "web_workers" (include "openproject.workers" .) -}}
{{- if .Values.collaboration.enabled -}}{{- $_ := set $c "collaborative_editing_hocuspocus_url" (include "openproject.collaborationUrl" .) -}}{{- end -}}
{{- with $o.smtp -}}{{- if .enabled -}}
{{- $c = merge $c (dict "email_delivery_method" "smtp" "smtp_address" .host "smtp_port" .port "smtp_domain" $url.hostname "smtp_user_name" .username "smtp_authentication" (ternary "plain" "none" (ne .username ""))
  "smtp_enable_starttls_auto" (eq .security "starttls") "smtp_ssl" (eq .security "ssl") "smtp_openssl_verify_mode" (ternary "peer" "none" .verifyCertificate)) -}}
{{- end -}}{{- end -}}
{{- $c = merge (dict) (default dict $o.settings) $c -}}
{{- $_ := set $c "additional_host_names" (concat (list (include "common.names.fullname" .)) (default list $c.additional_host_names)) -}}   {{/* the server for shared documents calls the Service */}}
{{- range $k, $v := $c }}
OPENPROJECT_{{ $k | upper | replace "_" "__" }}: {{ if kindIs "float64" $v }}{{ $v | int64 | quote }}{{ else if or (kindIs "map" $v) (kindIs "slice" $v) }}{{ $v | toJson | quote }}{{ else }}{{ $v | toString | quote }}{{ end }}
{{- end }}
{{- end -}}

{{/* ---- Parts of the pods that run OpenProject's code (web, cron, setup, test) ---- */}}

{{- define "openproject.container.common" -}}
image: {{ include "common.images.image" (dict "image" .Values.image "context" $) }}
imagePullPolicy: {{ .Values.image.pullPolicy }}
{{ include "common.security.container" . }}
{{- end -}}

{{- define "openproject.env" -}}
- {name: CHART_CODE, value: {{ include "common.images.image" (dict "image" .Values.image "context" $) | quote }}}
- {name: CHART_URL, value: {{ include "openproject.url" . | quote }}}
- {name: PGHOST, value: {{ ternary .Values.database.external.host (printf "%s-db" (include "common.names.fullname" .)) (eq .Values.database.mode "external") | quote }}}
- {name: PGPORT, value: {{ ternary .Values.database.external.port 5432 (eq .Values.database.mode "external") | int | quote }}}
- {name: PGDATABASE, value: {{ .Values.database.name | quote }}}
- {name: PGUSER, value: {{ .Values.database.user | quote }}}
- {name: PGSSLMODE, value: {{ ternary .Values.database.external.sslMode "prefer" (eq .Values.database.mode "external") }}}
- name: PGPASSWORD
  valueFrom: {secretKeyRef: {name: {{ include "openproject.dbSecret" . }}, key: db-password}}
- {name: DATABASE_URL, value: "postgres://$(PGUSER)@$(PGHOST):$(PGPORT)/$(PGDATABASE)"}   # the password stays in PGPASSWORD
- name: SECRET_KEY_BASE
  valueFrom: {secretKeyRef: {name: {{ include "openproject.appSecret" . }}, key: secret-key}}
{{- if .Values.collaboration.enabled }}
- name: OPENPROJECT_COLLABORATIVE__EDITING__HOCUSPOCUS__SECRET
  valueFrom: {secretKeyRef: {name: {{ include "openproject.appSecret" . }}, key: collaboration-secret}}
{{- end }}
{{- if and .Values.openproject.smtp.enabled .Values.openproject.smtp.existingSecret }}
- name: OPENPROJECT_SMTP__PASSWORD
  valueFrom: {secretKeyRef: {name: {{ .Values.openproject.smtp.existingSecret }}, key: smtp-password}}
{{- end }}
{{- with .Values.extraEnv }}
{{ toYaml . }}
{{- end }}
{{- end -}}

{{- define "openproject.envFrom" -}}
envFrom: [{configMapRef: {name: {{ include "common.names.fullname" . }}-env}}]
{{- end -}}

{{- define "openproject.mounts" -}}
- {name: data, mountPath: /var/openproject/assets}
- {name: tmp, mountPath: /tmp}
- {name: scripts, mountPath: /scripts, readOnly: true}
{{- end -}}

{{- define "openproject.volumes" -}}
{{- $full := include "common.names.fullname" . -}}
- name: data
  persistentVolumeClaim:
    claimName: {{ default (printf "%s-data" $full) .Values.persistence.data.existingClaim }}
- {name: tmp, emptyDir: {}}
- name: scripts
  configMap: {name: {{ $full }}-scripts}
{{- end -}}

{{- define "openproject.initWait" -}}
- name: wait-for-setup
  {{- include "openproject.container.common" . | nindent 2 }}
  command: [ruby, /scripts/wait.rb]
  {{- include "openproject.envFrom" . | nindent 2 }}
  env: {{- include "openproject.env" . | nindent 4 }}
  volumeMounts: {{- include "openproject.mounts" . | nindent 4 }}
  resources:
    requests: {cpu: 20m, memory: 64Mi}
    limits: {memory: 256Mi}
{{- end -}}

{{/* Pod settings shared by every OpenProject pod. */}}
{{- define "openproject.pod.common" -}}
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
{{- if ne (include "openproject.sharedData" .) "true" }}   {{- /* data on one node only: keep its pods together */}}
{{- $term := dict "topologyKey" "kubernetes.io/hostname" "labelSelector" (dict "matchLabels" (dict "app.kubernetes.io/instance" .Release.Name "app.kubernetes.io/name" (include "common.names.name" .) "openproject-data" "true")) }}
{{- $aff = merge $aff (dict "podAffinity" (dict "requiredDuringSchedulingIgnoredDuringExecution" (list $term))) }}
{{- end }}
{{- with $aff }}
affinity: {{- toYaml . | nindent 2 }}
{{- end }}
{{- end -}}

{{/* Labels of the pods that mount OpenProject's data. No chart version: it would restart pods for nothing. */}}
{{- define "openproject.pod.labels" -}}
{{ include "common.labels.selector" . }}
openproject-data: "true"
{{- with .context.Values.commonLabels }}
{{ toYaml . }}
{{- end }}
{{- end -}}

{{/* Pods restart when the options or the scripts change. */}}
{{- define "openproject.pod.annotations" -}}
checksum/conf: {{ printf "%s%s" (include "openproject.conf" .) ((.Files.Glob "files/scripts/*").AsConfig) | sha256sum }}
{{- end -}}

{{- define "openproject.setup.podSpec" -}}
restartPolicy: Never
{{ include "openproject.pod.common" . }}
terminationGracePeriodSeconds: 30
containers:
  - name: setup
    {{- include "openproject.container.common" . | nindent 4 }}
    command: [/usr/local/bin/openproject-entrypoint, bundle, exec, ruby, /scripts/setup.rb]
    {{- include "openproject.envFrom" . | nindent 4 }}
    env:
      {{- include "openproject.env" . | nindent 6 }}
      - name: OPENPROJECT_SEED__ADMIN__USER__PASSWORD
        valueFrom: {secretKeyRef: {name: {{ include "openproject.adminSecret" . }}, key: admin-password}}
      - {name: OPENPROJECT_SEED__ADMIN__USER__MAIL, value: {{ .Values.openproject.admin.email | quote }}}
      - {name: OPENPROJECT_SEED__ADMIN__USER__NAME, value: {{ .Values.openproject.admin.name | quote }}}
      - {name: OPENPROJECT_SEED__ADMIN__USER__PASSWORD__RESET, value: "false"}
    volumeMounts: {{- include "openproject.mounts" . | nindent 6 }}
    {{- include "common.resources" (dict "resources" .Values.setup.resources) | nindent 4 }}
volumes: {{- include "openproject.volumes" . | nindent 2 }}
{{- end -}}
