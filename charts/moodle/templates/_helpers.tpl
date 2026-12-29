{{/* Moodle version from the tag (or appVersion). */}}
{{- define "moodle.version" -}}
{{- default .Chart.AppVersion .Values.image.tag | toString | regexFind "^[0-9]+\\.[0-9]+(\\.[0-9]+)?" | default .Chart.AppVersion -}}
{{- end -}}

{{/* Moodle 5 serves only public/; 4.5 serves the whole code folder. */}}
{{- define "moodle.webRoot" -}}
{{- ternary "/var/www/html/public" "/var/www/html" (semverCompare ">=5.0" (include "moodle.version" .)) -}}
{{- end -}}

{{- define "moodle.replicas" -}}
{{- if .Values.ha.enabled -}}{{ max 2 (int .Values.replicaCount) }}{{- else -}}{{ int .Values.replicaCount }}{{- end -}}
{{- end -}}

{{/* image | copy */}}
{{- define "moodle.codeVolume" -}}
{{- if and .Values.plugins.list (eq .Values.plugins.mode "startup") -}}copy
{{- else if ne .Values.codeVolume.type "auto" -}}{{ .Values.codeVolume.type }}
{{- else if semverCompare ">=1.35.0-0" .Capabilities.KubeVersion.Version -}}image
{{- else if and (eq (include "common.capabilities.isOpenShift" .) "true") (semverCompare ">=1.33.0-0" .Capabilities.KubeVersion.Version) -}}image
{{- else -}}copy
{{- end -}}
{{- end -}}

{{- define "moodle.url" -}}
{{- if .Values.moodle.url -}}{{ trimSuffix "/" .Values.moodle.url }}
{{- else if .Values.exposure.host -}}{{ ternary "https" "http" .Values.exposure.tls.enabled }}://{{ .Values.exposure.host }}
{{- else -}}http://{{ include "common.names.fullname" . }}:{{ .Values.service.port }}
{{- end -}}
{{- end -}}

{{/* Data on one node only: keep every pod that mounts it together. */}}
{{- define "moodle.sharedData" -}}
{{- if or .Values.persistence.data.existingClaim (eq .Values.persistence.data.accessMode "ReadWriteMany") -}}true{{- end -}}
{{- end -}}

{{- define "moodle.validate" -}}
{{- $many := or .Values.ha.enabled .Values.autoscaling.enabled (gt (int .Values.replicaCount) 1) -}}
{{- if and $many (ne (include "moodle.sharedData" .) "true") -}}
{{- fail "more than one replica needs shared data: set persistence.data.accessMode=ReadWriteMany (and a storageClass that supports it)" -}}
{{- end -}}
{{- if and (ne .Values.exposure.type "none") (not .Values.exposure.host) (not .Values.moodle.url) -}}
{{- fail "exposure.host is required: Moodle must know its public address, for example --set exposure.host=moodle.apps.example.com" -}}
{{- end -}}
{{- if and .Values.moodle.url (regexMatch "^https?://[^/]+/.+" (trimSuffix "/" .Values.moodle.url)) -}}
{{- fail "moodle.url must not contain a path" -}}
{{- end -}}
{{- if and (eq .Values.database.mode "bundled") (ne .Values.database.type "postgresql") -}}
{{- fail "database.mode=bundled supports only postgresql; use database.mode=external for mariadb or mysql" -}}
{{- end -}}
{{- if eq .Values.database.mode "external" -}}
{{- include "common.validate.required" (dict "value" .Values.database.external.host "name" "database.external.host" "hint" "address of your database server") -}}
{{- include "common.validate.required" (dict "value" .Values.database.external.existingSecret "name" "database.external.existingSecret" "hint" "Secret with the key db-password") -}}
{{- end -}}
{{- if eq .Values.cache.mode "external" -}}
{{- include "common.validate.required" (dict "value" .Values.cache.external.host "name" "cache.external.host" "hint" "address of your Valkey or Redis server") -}}
{{- end -}}
{{- if .Values.moodle.smtp.enabled -}}
{{- include "common.validate.required" (dict "value" .Values.moodle.smtp.host "name" "moodle.smtp.host" "hint" "address of your mail server") -}}
{{- end -}}
{{- end -}}

{{- define "moodle.adminSecret" -}}{{ default (include "common.names.fullname" .) .Values.moodle.site.admin.existingSecret }}{{- end -}}
{{- define "moodle.dbSecret" -}}{{ ternary .Values.database.external.existingSecret (include "common.names.fullname" .) (eq .Values.database.mode "external") }}{{- end -}}
{{- define "moodle.cacheSecret" -}}
{{- if eq .Values.cache.mode "bundled" -}}{{ include "common.names.fullname" . }}{{- else if eq .Values.cache.mode "external" -}}{{ .Values.cache.external.existingSecret }}{{- end -}}
{{- end -}}

{{/* PHP resources by size; Moodle needs more memory than the common presets. */}}
{{- define "moodle.php.resources" -}}
{{- $p := dict
  "small"  (dict "requests" (dict "cpu" "100m" "memory" "256Mi") "limits" (dict "memory" "1Gi"))
  "medium" (dict "requests" (dict "cpu" "500m" "memory" "1Gi")   "limits" (dict "memory" "2Gi"))
  "large"  (dict "requests" (dict "cpu" "2"    "memory" "2Gi")   "limits" (dict "memory" "4Gi")) -}}
{{- include "common.resources" (dict "resources" (default (index $p .Values.size) .Values.resources)) -}}
{{- end -}}

{{- define "moodle.php.maxChildren" -}}
{{- if .Values.php.maxChildren -}}{{ int .Values.php.maxChildren }}{{- else -}}{{ index (dict "small" 10 "medium" 20 "large" 40) .Values.size }}{{- end -}}
{{- end -}}

{{/* Settings the setup Job applies. */}}
{{- define "moodle.site" -}}
{{- $s := deepCopy .Values.moodle.settings -}}
{{- with .Values.moodle.smtp -}}
{{- if .enabled -}}
{{- $_ := set $s "smtphosts" (printf "%s:%v" .host (int .port)) -}}
{{- $_ := set $s "smtpsecure" (ternary "" .security (eq .security "none")) -}}
{{- $_ := set $s "smtpuser" .username -}}
{{- with .noReplyAddress -}}{{- $_ := set $s "noreplyaddress" . -}}{{- end -}}
{{- end -}}
{{- end -}}
{{- $site := .Values.moodle.site -}}
{{- dict "fullName" $site.fullName "shortName" $site.shortName "language" $site.language "adminUser" $site.admin.username "adminEmail" $site.admin.email "settings" $s "languages" .Values.moodle.languages | toPrettyJson -}}
{{- end -}}

{{/* ---- Parts of the pods that run Moodle's code (web, cron, setup, test) ---- */}}

{{- define "moodle.container.common" -}}
image: {{ include "common.images.image" (dict "image" .Values.image "context" $) }}
imagePullPolicy: {{ .Values.image.pullPolicy }}
{{ include "common.security.container" . }}
{{- end -}}

{{- define "moodle.env" -}}
envFrom:
  - configMapRef:
      name: {{ include "common.names.fullname" . }}-env
{{- with .Values.extraEnv }}
env: {{- toYaml . | nindent 2 }}
{{- end }}
{{- end -}}

{{- define "moodle.mounts" -}}
- {name: data, mountPath: /var/moodledata}
- {name: tmp, mountPath: /tmp}
- {name: secrets, mountPath: /secrets, readOnly: true}
- {name: scripts, mountPath: /scripts, readOnly: true}
- {name: config, mountPath: /config, readOnly: true}
- {name: config, mountPath: /etc/php.d/99-chart.ini, subPath: php.ini, readOnly: true}
{{- if eq (include "moodle.codeVolume" .) "copy" }}
- {name: code, mountPath: /var/www/html, readOnly: true}
{{- end }}
{{- end -}}

{{/* Usage: include "moodle.volumes" (dict "context" $ "adminPassword" true) */}}
{{- define "moodle.volumes" -}}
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
          name: {{ include "moodle.dbSecret" $ }}
          items: [{key: db-password, path: db-password}]
      {{- with include "moodle.cacheSecret" $ }}
      - secret:
          name: {{ . }}
          items: [{key: cache-password, path: cache-password}]
      {{- end }}
      {{- if .setup }}
      - secret:
          name: {{ include "moodle.adminSecret" $ }}
          items: [{key: admin-password, path: admin-password}]
      {{- if and $.Values.moodle.smtp.enabled $.Values.moodle.smtp.existingSecret }}
      - secret:
          name: {{ $.Values.moodle.smtp.existingSecret }}
          items: [{key: smtp-password, path: smtp-password}]
      {{- end }}
      {{- end }}
{{- if eq (include "moodle.codeVolume" $) "copy" }}
- {name: code, emptyDir: {}}
{{- else if .web }}
- name: code
  image:
    reference: {{ include "common.images.image" (dict "image" $.Values.image "context" $) }}
    pullPolicy: {{ $.Values.image.pullPolicy }}
{{- end }}
{{- end -}}

{{/* Copies the code and installs start-up plugins, when the code is not used straight from the image. */}}
{{- define "moodle.initCode" -}}
{{- if eq (include "moodle.codeVolume" .) "copy" }}
- name: copy-code
  {{- include "moodle.container.common" . | nindent 2 }}
  command: [php, /scripts/copy.php]
  volumeMounts:
    - {name: code, mountPath: /code}
    - {name: scripts, mountPath: /scripts, readOnly: true}
  resources:
    requests: {cpu: 100m, memory: 64Mi}
    limits: {memory: 512Mi}
{{- if and .Values.plugins.list (eq .Values.plugins.mode "startup") }}
- name: plugins
  {{- include "moodle.container.common" . | nindent 2 }}
  command: [php, /usr/local/bin/moodle-plugins, install, --list, /config/plugins.json, --dest, /code]
  volumeMounts:
    - {name: code, mountPath: /code}
    - {name: tmp, mountPath: /tmp}
    - {name: config, mountPath: /config, readOnly: true}
  resources:
    requests: {cpu: 50m, memory: 64Mi}
    limits: {memory: 512Mi}
{{- end }}
{{- end }}
{{- end -}}

{{- define "moodle.initWait" -}}
- name: wait-for-setup
  {{- include "moodle.container.common" . | nindent 2 }}
  command: [php, /scripts/wait.php]
  {{- include "moodle.env" . | nindent 2 }}
  volumeMounts: {{- include "moodle.mounts" . | nindent 4 }}
  resources:
    requests: {cpu: 20m, memory: 64Mi}
    limits: {memory: 512Mi}
{{- end -}}

{{/* Pod settings shared by every Moodle pod. */}}
{{- define "moodle.pod.common" -}}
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
{{- if ne (include "moodle.sharedData" .) "true" }}
{{- $term := dict "topologyKey" "kubernetes.io/hostname" "labelSelector" (dict "matchLabels" (dict "app.kubernetes.io/instance" .Release.Name "app.kubernetes.io/name" (include "common.names.name" .) "moodle-data" "true")) }}
{{- $aff = merge $aff (dict "podAffinity" (dict "requiredDuringSchedulingIgnoredDuringExecution" (list $term))) }}
{{- end }}
{{- with $aff }}
affinity: {{- toYaml . | nindent 2 }}
{{- end }}
{{- end -}}

{{/* Labels of the pods that mount Moodle's data. No chart version: it would restart pods for nothing. */}}
{{- define "moodle.pod.labels" -}}
{{ include "common.labels.selector" . }}
moodle-data: "true"
{{- with .context.Values.commonLabels }}
{{ toYaml . }}
{{- end }}
{{- end -}}

{{/* Restart pods when the configuration they read at start changes. */}}
{{- define "moodle.pod.annotations" -}}
checksum/config: {{ include (print $.Template.BasePath "/configmaps.yaml") . | sha256sum }}
{{- end -}}

{{- define "moodle.setup.podSpec" -}}
restartPolicy: Never
{{ include "moodle.pod.common" . }}
{{- with include "moodle.initCode" . }}
initContainers: {{- . | nindent 2 }}
{{- end }}
containers:
  - name: setup
    {{- include "moodle.container.common" . | nindent 4 }}
    command: [php, /scripts/setup.php]
    {{- include "moodle.env" . | nindent 4 }}
    volumeMounts: {{- include "moodle.mounts" . | nindent 6 }}
    {{- include "common.resources" (dict "resources" .Values.setup.resources) | nindent 4 }}
volumes: {{- include "moodle.volumes" (dict "context" . "setup" true) | nindent 2 }}
{{- end -}}
