{{- define "ckan.replicas" -}}
{{- if .Values.ha.enabled -}}{{ max 2 (int .Values.replicaCount) }}{{- else -}}{{ int .Values.replicaCount }}{{- end -}}
{{- end -}}

{{- define "ckan.url" -}}
{{- if .Values.ckan.url -}}{{ trimSuffix "/" .Values.ckan.url }}
{{- else if .Values.exposure.host -}}{{ ternary "https" "http" .Values.exposure.tls.enabled }}://{{ .Values.exposure.host }}
{{- else -}}http://{{ include "common.names.fullname" . }}:{{ .Values.service.port }}
{{- end -}}
{{- end -}}

{{- define "ckan.sharedData" -}}
{{- if or .Values.persistence.data.existingClaim (eq .Values.persistence.data.accessMode "ReadWriteMany") -}}true{{- end -}}
{{- end -}}

{{- define "ckan.validate" -}}
{{- $many := or .Values.ha.enabled .Values.autoscaling.enabled (gt (int .Values.replicaCount) 1) -}}
{{- if and $many (ne (include "ckan.sharedData" .) "true") -}}
{{- fail "more than one replica needs shared data: set persistence.data.accessMode=ReadWriteMany (and a storageClass that supports it)" -}}
{{- end -}}
{{- if and (ne .Values.exposure.type "none") (not .Values.exposure.host) (not .Values.ckan.url) -}}
{{- fail "exposure.host is required: CKAN must know its public address, for example --set exposure.host=ckan.apps.example.com" -}}
{{- end -}}
{{- if and .Values.ckan.url (regexMatch "^https?://[^/]+/.+" (trimSuffix "/" .Values.ckan.url)) -}}
{{- fail "ckan.url must not contain a path" -}}
{{- end -}}
{{- if eq .Values.database.mode "external" -}}
{{- include "common.validate.required" (dict "value" .Values.database.external.host "name" "database.external.host" "hint" "address of your PostgreSQL server") -}}
{{- include "common.validate.required" (dict "value" .Values.database.external.existingSecret "name" "database.external.existingSecret" "hint" "Secret with the key db-password") -}}
{{- end -}}
{{- if eq .Values.cache.mode "external" -}}
{{- include "common.validate.required" (dict "value" .Values.cache.external.host "name" "cache.external.host" "hint" "address of your Valkey or Redis server") -}}
{{- end -}}
{{- if eq .Values.search.mode "external" -}}
{{- include "common.validate.required" (dict "value" .Values.search.external.url "name" "search.external.url" "hint" "address of a Solr core that has CKAN's schema, for example http://solr.example.com:8983/solr/ckan") -}}
{{- end -}}
{{- include "common.validate.required" (dict "value" .Values.ckan.admin.email "name" "ckan.admin.email" "hint" "mail address of the administrator") -}}
{{- if .Values.ckan.smtp.enabled -}}
{{- include "common.validate.required" (dict "value" .Values.ckan.smtp.host "name" "ckan.smtp.host" "hint" "address of your mail server") -}}
{{- end -}}
{{- end -}}

{{- define "ckan.adminSecret" -}}{{ default (include "common.names.fullname" .) .Values.ckan.admin.existingSecret }}{{- end -}}
{{- define "ckan.dbSecret" -}}{{ ternary .Values.database.external.existingSecret (include "common.names.fullname" .) (eq .Values.database.mode "external") }}{{- end -}}

{{- define "ckan.appSecret" -}}{{ default (include "common.names.fullname" .) .Values.ckan.existingSecret }}{{- end -}}
{{- define "ckan.cacheSecret" -}}{{ ternary .Values.cache.external.existingSecret (include "common.names.fullname" .) (eq .Values.cache.mode "external") }}{{- end -}}

{{- define "ckan.workers" -}}
{{- if .Values.workers -}}{{ int .Values.workers }}{{- else -}}{{ index (dict "small" 2 "medium" 4 "large" 8) .Values.size }}{{- end -}}
{{- end -}}

{{- define "ckan.web.resources" -}}
{{- $p := dict
  "small"  (dict "requests" (dict "cpu" "200m" "memory" "512Mi") "limits" (dict "memory" "1Gi"))
  "medium" (dict "requests" (dict "cpu" "1"    "memory" "1Gi")   "limits" (dict "memory" "2Gi"))
  "large"  (dict "requests" (dict "cpu" "2"    "memory" "2Gi")   "limits" (dict "memory" "4Gi")) -}}
{{- include "common.resources" (dict "resources" (default (index $p .Values.size) .Values.resources)) -}}
{{- end -}}

{{/* What the setup Job applies. */}}
{{- define "ckan.site" -}}
{{- dict "adminUser" .Values.ckan.admin.username "adminEmail" .Values.ckan.admin.email | toPrettyJson -}}
{{- end -}}

{{/* CKAN's options. The values of ckan.config win. Secrets are added in the pod (run.py). */}}
{{- define "ckan.conf" -}}
{{- $o := .Values.ckan -}}
{{- $url := include "ckan.url" . -}}
{{- $https := ternary "true" "false" (hasPrefix "https://" $url) -}}
{{- $c := dict
  "ckan.site_url" $url
  "ckan.site_title" $o.siteTitle
  "ckan.site_description" $o.siteDescription
  "ckan.locale_default" $o.language
  "ckan.display_timezone" $o.timezone
  "ckan.plugins" (join " " $o.plugins)
  "ckan.max_resource_size" (toString (int $o.maxUploadSizeMB))
  "ckan.storage_path" "/var/lib/ckan"
  "ckan.webassets.path" "/tmp/ckan/webassets"
  "SESSION_COOKIE_SECURE" $https
  "REMEMBER_COOKIE_SECURE" $https
  "solr_url" (ternary .Values.search.external.url (printf "http://%s-search:8983/solr/ckan" (include "common.names.fullname" .)) (eq .Values.search.mode "external")) -}}
{{- with $o.smtp -}}{{- if .enabled -}}
{{- $c = merge $c (dict "smtp.server" (printf "%s:%v" .host .port) "smtp.starttls" (ternary "true" "false" (eq .security "starttls")) "smtp.starttls_verify" (toString .verifyCertificate) "smtp.user" .username "smtp.mail_from" (default $o.admin.email .fromAddress)) -}}
{{- end -}}{{- end -}}
{{- merge (dict) (default dict $o.config) $c | toPrettyJson -}}
{{- end -}}

{{/* ---- Parts of the pods that run CKAN's code (web, cron, setup, test) ---- */}}

{{- define "ckan.container.common" -}}
image: {{ include "common.images.image" (dict "image" .Values.image "context" $) }}
imagePullPolicy: {{ .Values.image.pullPolicy }}
{{ include "common.security.container" . }}
{{- end -}}

{{/* CHART_CODE names the code this pod runs: the image and the plugins, because plugins have tables too. */}}
{{- define "ckan.env" -}}
- {name: CHART_CODE, value: {{ printf "%s %s" (include "common.images.image" (dict "image" .Values.image "context" $)) (join "," .Values.ckan.plugins) | trim | quote }}}
- {name: CHART_URL, value: {{ include "ckan.url" . | quote }}}
- {name: PGHOST, value: {{ ternary .Values.database.external.host (printf "%s-db" (include "common.names.fullname" .)) (eq .Values.database.mode "external") | quote }}}
- {name: PGPORT, value: {{ ternary .Values.database.external.port 5432 (eq .Values.database.mode "external") | int | quote }}}
- {name: PGDATABASE, value: {{ .Values.database.name | quote }}}
- {name: PGUSER, value: {{ .Values.database.user | quote }}}
- {name: PGSSLMODE, value: {{ ternary .Values.database.external.sslMode "prefer" (eq .Values.database.mode "external") }}}
- name: PGPASSWORD
  valueFrom: {secretKeyRef: {name: {{ include "ckan.dbSecret" . }}, key: db-password}}
- {name: REDIS_HOST, value: {{ ternary .Values.cache.external.host (printf "%s-cache" (include "common.names.fullname" .)) (eq .Values.cache.mode "external") | quote }}}
- {name: REDIS_PORT, value: {{ ternary .Values.cache.external.port 6379 (eq .Values.cache.mode "external") | int | quote }}}
{{- with include "ckan.cacheSecret" . }}
- name: REDIS_PASSWORD
  valueFrom: {secretKeyRef: {name: {{ . }}, key: cache-password}}
{{- end }}
- name: SECRET_KEY
  valueFrom: {secretKeyRef: {name: {{ include "ckan.appSecret" . }}, key: secret-key}}
{{- if and .Values.ckan.smtp.enabled .Values.ckan.smtp.existingSecret }}
- name: SMTP_PASSWORD
  valueFrom: {secretKeyRef: {name: {{ .Values.ckan.smtp.existingSecret }}, key: smtp-password}}
{{- end }}
{{- with .Values.extraEnv }}
{{ toYaml . }}
{{- end }}
{{- end -}}

{{- define "ckan.mounts" -}}
- {name: data, mountPath: /var/lib/ckan}
- {name: tmp, mountPath: /tmp}
- {name: scripts, mountPath: /scripts, readOnly: true}
- {name: config, mountPath: /config, readOnly: true}
{{- end -}}

{{- define "ckan.volumes" -}}
{{- $full := include "common.names.fullname" . -}}
- name: data
  persistentVolumeClaim:
    claimName: {{ default (printf "%s-data" $full) .Values.persistence.data.existingClaim }}
- {name: tmp, emptyDir: {}}
- name: scripts
  configMap: {name: {{ $full }}-scripts}
- name: config
  configMap: {name: {{ $full }}-config}
{{- end -}}

{{- define "ckan.python" -}}/opt/ckan/bin/python{{- end -}}

{{- define "ckan.initWait" -}}
- name: wait-for-setup
  {{- include "ckan.container.common" . | nindent 2 }}
  command: [{{ include "ckan.python" . }}, /scripts/wait.py]
  env: {{- include "ckan.env" . | nindent 4 }}
  volumeMounts: {{- include "ckan.mounts" . | nindent 4 }}
  resources:
    requests: {cpu: 20m, memory: 64Mi}
    limits: {memory: 256Mi}
{{- end -}}

{{/* Pod settings shared by every CKAN pod. */}}
{{- define "ckan.pod.common" -}}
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
{{- if ne (include "ckan.sharedData" .) "true" }}   {{- /* data on one node only: keep its pods together */}}
{{- $term := dict "topologyKey" "kubernetes.io/hostname" "labelSelector" (dict "matchLabels" (dict "app.kubernetes.io/instance" .Release.Name "app.kubernetes.io/name" (include "common.names.name" .) "ckan-data" "true")) }}
{{- $aff = merge $aff (dict "podAffinity" (dict "requiredDuringSchedulingIgnoredDuringExecution" (list $term))) }}
{{- end }}
{{- with $aff }}
affinity: {{- toYaml . | nindent 2 }}
{{- end }}
{{- end -}}

{{/* Labels of the pods that mount CKAN's data. No chart version: it would restart pods for nothing. */}}
{{- define "ckan.pod.labels" -}}
{{ include "common.labels.selector" . }}
ckan-data: "true"
{{- with .context.Values.commonLabels }}
{{ toYaml . }}
{{- end }}
{{- end -}}

{{/* Pods restart when the options or the scripts change. */}}
{{- define "ckan.pod.annotations" -}}
checksum/conf: {{ printf "%s%s" (include "ckan.conf" .) ((.Files.Glob "files/scripts/*").AsConfig) | sha256sum }}
{{- end -}}

{{- define "ckan.setup.podSpec" -}}
restartPolicy: Never
{{ include "ckan.pod.common" . }}
terminationGracePeriodSeconds: 30
containers:
  - name: setup
    {{- include "ckan.container.common" . | nindent 4 }}
    command: [{{ include "ckan.python" . }}, /scripts/setup.py]
    env:
      {{- include "ckan.env" . | nindent 6 }}
      - name: ADMIN_PASSWORD
        valueFrom: {secretKeyRef: {name: {{ include "ckan.adminSecret" . }}, key: admin-password}}
    volumeMounts: {{- include "ckan.mounts" . | nindent 6 }}
    {{- include "common.resources" (dict "resources" .Values.setup.resources) | nindent 4 }}
volumes: {{- include "ckan.volumes" . | nindent 2 }}
{{- end -}}
