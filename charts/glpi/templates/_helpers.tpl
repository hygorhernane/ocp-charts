{{/* GLPI version from the tag (or appVersion). */}}
{{- define "glpi.version" -}}
{{- default .Chart.AppVersion .Values.image.tag | toString | regexFind "^[0-9]+\\.[0-9]+(\\.[0-9]+)?" | default .Chart.AppVersion -}}
{{- end -}}

{{- define "glpi.replicas" -}}
{{- if .Values.ha.enabled -}}{{ max 2 (int .Values.replicaCount) }}{{- else -}}{{ int .Values.replicaCount }}{{- end -}}
{{- end -}}

{{/* image | copy */}}
{{- define "glpi.codeVolume" -}}
{{- if ne .Values.codeVolume.type "auto" -}}{{ .Values.codeVolume.type }}
{{- else if semverCompare ">=1.35.0-0" .Capabilities.KubeVersion.Version -}}image
{{- else if and (eq (include "common.capabilities.isOpenShift" .) "true") (semverCompare ">=1.33.0-0" .Capabilities.KubeVersion.Version) -}}image
{{- else -}}copy
{{- end -}}
{{- end -}}

{{- define "glpi.url" -}}
{{- if .Values.glpi.url -}}{{ trimSuffix "/" .Values.glpi.url }}
{{- else if .Values.exposure.host -}}{{ ternary "https" "http" .Values.exposure.tls.enabled }}://{{ .Values.exposure.host }}
{{- else -}}http://{{ include "common.names.fullname" . }}:{{ .Values.service.port }}
{{- end -}}
{{- end -}}

{{/* Data on one node only: keep every pod that mounts it together. */}}
{{- define "glpi.sharedData" -}}
{{- if or .Values.persistence.data.existingClaim (eq .Values.persistence.data.accessMode "ReadWriteMany") -}}true{{- end -}}
{{- end -}}

{{- define "glpi.validate" -}}
{{- $many := or .Values.ha.enabled .Values.autoscaling.enabled (gt (int .Values.replicaCount) 1) -}}
{{- if and $many (ne (include "glpi.sharedData" .) "true") -}}
{{- fail "more than one replica needs shared data: set persistence.data.accessMode=ReadWriteMany (and a storageClass that supports it)" -}}
{{- end -}}
{{- if and (ne .Values.exposure.type "none") (not .Values.exposure.host) (not .Values.glpi.url) -}}
{{- fail "exposure.host is required: GLPI must know its public address, for example --set exposure.host=glpi.apps.example.com" -}}
{{- end -}}
{{- if and .Values.glpi.url (regexMatch "^https?://[^/]+/.+" (trimSuffix "/" .Values.glpi.url)) -}}
{{- fail "glpi.url must not contain a path" -}}
{{- end -}}
{{- if and (eq .Values.database.mode "bundled") (ne .Values.database.type "mariadb") -}}
{{- fail "database.mode=bundled supports only mariadb; use database.mode=external for mysql" -}}
{{- end -}}
{{- if eq .Values.plugins.mode "startup" -}}
{{- range .Values.plugins.list -}}
{{- if not (and .url .sha256) -}}
{{- fail (printf "plugins.mode=startup needs url and sha256 for the plugin %s" .name) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- if eq .Values.database.mode "external" -}}
{{- include "common.validate.required" (dict "value" .Values.database.external.host "name" "database.external.host" "hint" "address of your database server") -}}
{{- include "common.validate.required" (dict "value" .Values.database.external.existingSecret "name" "database.external.existingSecret" "hint" "Secret with the key db-password") -}}
{{- end -}}
{{- if eq .Values.cache.mode "external" -}}
{{- include "common.validate.required" (dict "value" .Values.cache.external.host "name" "cache.external.host" "hint" "address of your Valkey or Redis server") -}}
{{- end -}}
{{- if .Values.glpi.smtp.enabled -}}
{{- include "common.validate.required" (dict "value" .Values.glpi.smtp.host "name" "glpi.smtp.host" "hint" "address of your mail server") -}}
{{- end -}}
{{- end -}}

{{- define "glpi.adminSecret" -}}{{ default (include "common.names.fullname" .) .Values.glpi.admin.existingSecret }}{{- end -}}
{{- define "glpi.dbSecret" -}}{{ ternary .Values.database.external.existingSecret (include "common.names.fullname" .) (eq .Values.database.mode "external") }}{{- end -}}
{{- define "glpi.cacheSecret" -}}
{{- if eq .Values.cache.mode "bundled" -}}{{ include "common.names.fullname" . }}{{- else if eq .Values.cache.mode "external" -}}{{ .Values.cache.external.existingSecret }}{{- end -}}
{{- end -}}

{{/* PHP resources by size; GLPI needs more memory than the common presets. */}}
{{- define "glpi.php.resources" -}}
{{- $p := dict
  "small"  (dict "requests" (dict "cpu" "100m" "memory" "256Mi") "limits" (dict "memory" "1Gi"))
  "medium" (dict "requests" (dict "cpu" "500m" "memory" "1Gi")   "limits" (dict "memory" "2Gi"))
  "large"  (dict "requests" (dict "cpu" "2"    "memory" "2Gi")   "limits" (dict "memory" "4Gi")) -}}
{{- include "common.resources" (dict "resources" (default (index $p .Values.size) .Values.resources)) -}}
{{- end -}}

{{- define "glpi.php.maxChildren" -}}
{{- if .Values.php.maxChildren -}}{{ int .Values.php.maxChildren }}{{- else -}}{{ index (dict "small" 10 "medium" 20 "large" 40) .Values.size }}{{- end -}}
{{- end -}}

{{/* What the setup Job applies. */}}
{{- define "glpi.site" -}}
{{- $s := deepCopy .Values.glpi.settings -}}
{{- $_ := set $s "url_base" (include "glpi.url" .) -}}
{{- with .Values.glpi.smtp -}}
{{- if .enabled -}}
{{- $_ := set $s "use_notifications" 1 -}}
{{- $_ := set $s "notifications_mailing" 1 -}}
{{- $_ := set $s "smtp_mode" 1 -}}
{{- $_ := set $s "smtp_host" .host -}}
{{- $_ := set $s "smtp_port" (int .port) -}}
{{- $_ := set $s "smtp_username" .username -}}
{{- $_ := set $s "smtp_check_certificate" (ternary 1 0 .verifyCertificate) -}}
{{- with .fromAddress -}}{{- $_ := set $s "from_email" . -}}{{- $_ := set $s "admin_email" . -}}{{- end -}}
{{- end -}}
{{- end -}}
{{- dict "language" .Values.glpi.language "adminUser" .Values.glpi.admin.username "settings" $s "pluginMode" .Values.plugins.mode "plugins" .Values.plugins.list | toPrettyJson -}}
{{- end -}}

{{/* ---- Parts of the pods that run GLPI's code (web, cron, setup, test) ---- */}}

{{- define "glpi.container.common" -}}
image: {{ include "common.images.image" (dict "image" .Values.image "context" $) }}
imagePullPolicy: {{ .Values.image.pullPolicy }}
{{ include "common.security.container" . }}
{{- end -}}

{{- define "glpi.env" -}}
envFrom:
  - configMapRef:
      name: {{ include "common.names.fullname" . }}-env
{{- with .Values.extraEnv }}
env: {{- toYaml . | nindent 2 }}
{{- end }}
{{- end -}}

{{- define "glpi.mounts" -}}
- {name: data, mountPath: /var/glpi}
- {name: tmp, mountPath: /tmp}
- {name: secrets, mountPath: /secrets, readOnly: true}
- {name: scripts, mountPath: /scripts, readOnly: true}
- {name: config, mountPath: /config, readOnly: true}
- {name: config, mountPath: /etc/php.d/99-chart.ini, subPath: php.ini, readOnly: true}
{{- end -}}

{{/* Usage: include "glpi.volumes" (dict "context" $ "adminPassword" true) */}}
{{- define "glpi.volumes" -}}
{{- $ := .context -}}
{{- $full := include "common.names.fullname" $ -}}
- name: data
  persistentVolumeClaim:
    claimName: {{ default (printf "%s-data" $full) $.Values.persistence.data.existingClaim }}
- {name: tmp, emptyDir: {}}
- name: scripts
  configMap: {name: {{ $full }}-scripts}
- name: config
  configMap: {name: {{ $full }}-config}
- name: secrets
  projected:
    sources:
      - secret:
          name: {{ include "glpi.dbSecret" $ }}
          items: [{key: db-password, path: db-password}]
      {{- with include "glpi.cacheSecret" $ }}
      - secret:
          name: {{ . }}
          items: [{key: cache-password, path: cache-password}]
      {{- end }}
      {{- if .setup }}
      - secret:
          name: {{ include "glpi.adminSecret" $ }}
          items: [{key: admin-password, path: admin-password}]
      {{- if and $.Values.glpi.smtp.enabled $.Values.glpi.smtp.existingSecret }}
      - secret:
          name: {{ $.Values.glpi.smtp.existingSecret }}
          items: [{key: smtp-password, path: smtp-password}]
      {{- end }}
      {{- end }}
{{- if and .web (eq (include "glpi.codeVolume" $) "copy") }}
- {name: code, emptyDir: {}}
{{- else if .web }}
- name: code
  image:
    reference: {{ include "common.images.image" (dict "image" $.Values.image "context" $) }}
    pullPolicy: {{ $.Values.image.pullPolicy }}
{{- end }}
{{- end -}}

{{/* Copies the code for nginx, when it cannot be mounted straight from the image. Only the web pod needs it. */}}
{{- define "glpi.initCode" -}}
{{- if eq (include "glpi.codeVolume" .) "copy" }}
- name: copy-code
  {{- include "glpi.container.common" . | nindent 2 }}
  command: [php, /scripts/copy.php]
  volumeMounts:
    - {name: code, mountPath: /code}
    - {name: scripts, mountPath: /scripts, readOnly: true}
  resources:
    requests: {cpu: 100m, memory: 64Mi}
    limits: {memory: 512Mi}
{{- end }}
{{- end -}}

{{- define "glpi.initWait" -}}
- name: wait-for-setup
  {{- include "glpi.container.common" . | nindent 2 }}
  command: [/usr/local/bin/glpi-entrypoint, php, /scripts/wait.php]
  {{- include "glpi.env" . | nindent 2 }}
  volumeMounts: {{- include "glpi.mounts" . | nindent 4 }}
  resources:
    requests: {cpu: 20m, memory: 64Mi}
    limits: {memory: 512Mi}
{{- end -}}

{{/* Pod settings shared by every GLPI pod. */}}
{{- define "glpi.pod.common" -}}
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
{{- if ne (include "glpi.sharedData" .) "true" }}
{{- $term := dict "topologyKey" "kubernetes.io/hostname" "labelSelector" (dict "matchLabels" (dict "app.kubernetes.io/instance" .Release.Name "app.kubernetes.io/name" (include "common.names.name" .) "glpi-data" "true")) }}
{{- $aff = merge $aff (dict "podAffinity" (dict "requiredDuringSchedulingIgnoredDuringExecution" (list $term))) }}
{{- end }}
{{- with $aff }}
affinity: {{- toYaml . | nindent 2 }}
{{- end }}
{{- end -}}

{{/* Labels of the pods that mount GLPI's data. No chart version: it would restart pods for nothing. */}}
{{- define "glpi.pod.labels" -}}
{{ include "common.labels.selector" . }}
glpi-data: "true"
{{- with .context.Values.commonLabels }}
{{ toYaml . }}
{{- end }}
{{- end -}}

{{/* Restart pods when the configuration they read at start changes. */}}
{{- define "glpi.pod.annotations" -}}
checksum/config: {{ include (print $.Template.BasePath "/configmaps.yaml") . | sha256sum }}
{{- end -}}

{{- define "glpi.setup.podSpec" -}}
restartPolicy: Never
{{ include "glpi.pod.common" . }}
containers:
  - name: setup
    {{- include "glpi.container.common" . | nindent 4 }}
    command: [/usr/local/bin/glpi-entrypoint, php, /scripts/setup.php]
    {{- include "glpi.env" . | nindent 4 }}
    volumeMounts: {{- include "glpi.mounts" . | nindent 6 }}
    {{- include "common.resources" (dict "resources" .Values.setup.resources) | nindent 4 }}
volumes: {{- include "glpi.volumes" (dict "context" . "setup" true) | nindent 2 }}
{{- end -}}
