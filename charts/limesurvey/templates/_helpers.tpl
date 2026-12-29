{{/* LimeSurvey version from the tag (or appVersion). */}}
{{- define "limesurvey.version" -}}
{{- default .Chart.AppVersion .Values.image.tag | toString | regexFind "^[0-9]+\\.[0-9]+(\\.[0-9]+)?" | default .Chart.AppVersion -}}
{{- end -}}

{{- define "limesurvey.replicas" -}}
{{- if .Values.ha.enabled -}}{{ max 2 (int .Values.replicaCount) }}{{- else -}}{{ int .Values.replicaCount }}{{- end -}}
{{- end -}}

{{/* image | copy */}}
{{- define "limesurvey.codeVolume" -}}
{{- if ne .Values.codeVolume.type "auto" -}}{{ .Values.codeVolume.type }}
{{- else if semverCompare ">=1.35.0-0" .Capabilities.KubeVersion.Version -}}image
{{- else if and (eq (include "common.capabilities.isOpenShift" .) "true") (semverCompare ">=1.33.0-0" .Capabilities.KubeVersion.Version) -}}image
{{- else -}}copy
{{- end -}}
{{- end -}}

{{- define "limesurvey.url" -}}
{{- if .Values.limesurvey.url -}}{{ trimSuffix "/" .Values.limesurvey.url }}
{{- else if .Values.exposure.host -}}{{ ternary "https" "http" .Values.exposure.tls.enabled }}://{{ .Values.exposure.host }}
{{- else -}}http://{{ include "common.names.fullname" . }}:{{ .Values.service.port }}
{{- end -}}
{{- end -}}

{{/* Data on one node only: keep every pod that mounts it together. */}}
{{- define "limesurvey.sharedData" -}}
{{- if or .Values.persistence.data.existingClaim (eq .Values.persistence.data.accessMode "ReadWriteMany") -}}true{{- end -}}
{{- end -}}

{{- define "limesurvey.validate" -}}
{{- $many := or .Values.ha.enabled .Values.autoscaling.enabled (gt (int .Values.replicaCount) 1) -}}
{{- if and $many (ne (include "limesurvey.sharedData" .) "true") -}}
{{- fail "more than one replica needs shared data: set persistence.data.accessMode=ReadWriteMany (and a storageClass that supports it)" -}}
{{- end -}}
{{- if and (ne .Values.exposure.type "none") (not .Values.exposure.host) (not .Values.limesurvey.url) -}}
{{- fail "exposure.host is required: LimeSurvey must know its public address, for example --set exposure.host=limesurvey.apps.example.com" -}}
{{- end -}}
{{- if and .Values.limesurvey.url (regexMatch "^https?://[^/]+/.+" (trimSuffix "/" .Values.limesurvey.url)) -}}
{{- fail "limesurvey.url must not contain a path" -}}
{{- end -}}
{{- include "common.validate.required" (dict "value" .Values.limesurvey.admin.email "name" "limesurvey.admin.email" "hint" "mail address of the administrator") -}}
{{- if and (eq .Values.database.mode "bundled") (ne .Values.database.type "mariadb") -}}
{{- fail "database.mode=bundled supports only mariadb; use database.mode=external for mysql and postgresql" -}}
{{- end -}}
{{- if eq .Values.database.mode "external" -}}
{{- include "common.validate.required" (dict "value" .Values.database.external.host "name" "database.external.host" "hint" "address of your database server") -}}
{{- include "common.validate.required" (dict "value" .Values.database.external.existingSecret "name" "database.external.existingSecret" "hint" "Secret with the key db-password") -}}
{{- end -}}
{{- if .Values.limesurvey.smtp.enabled -}}
{{- include "common.validate.required" (dict "value" .Values.limesurvey.smtp.host "name" "limesurvey.smtp.host" "hint" "address of your mail server") -}}
{{- end -}}
{{- end -}}

{{- define "limesurvey.adminSecret" -}}{{ default (include "common.names.fullname" .) .Values.limesurvey.admin.existingSecret }}{{- end -}}
{{- define "limesurvey.dbSecret" -}}{{ ternary .Values.database.external.existingSecret (include "common.names.fullname" .) (eq .Values.database.mode "external") }}{{- end -}}
{{/* PHP resources by size; more memory than the common presets. */}}
{{- define "limesurvey.php.resources" -}}
{{- $p := dict
  "small"  (dict "requests" (dict "cpu" "100m" "memory" "256Mi") "limits" (dict "memory" "1Gi"))
  "medium" (dict "requests" (dict "cpu" "500m" "memory" "1Gi")   "limits" (dict "memory" "2Gi"))
  "large"  (dict "requests" (dict "cpu" "2"    "memory" "2Gi")   "limits" (dict "memory" "4Gi")) -}}
{{- include "common.resources" (dict "resources" (default (index $p .Values.size) .Values.resources)) -}}
{{- end -}}

{{- define "limesurvey.php.maxChildren" -}}
{{- if .Values.php.maxChildren -}}{{ int .Values.php.maxChildren }}{{- else -}}{{ index (dict "small" 10 "medium" 20 "large" 40) .Values.size }}{{- end -}}
{{- end -}}

{{- define "limesurvey.dbPort" -}}
{{- if and (eq .Values.database.mode "external") .Values.database.external.port -}}{{ int .Values.database.external.port }}{{- else -}}{{ ternary 5432 3306 (eq .Values.database.type "postgresql") }}{{- end -}}
{{- end -}}

{{/* What the setup Job applies. */}}
{{- define "limesurvey.site" -}}
{{- $o := .Values.limesurvey -}}
{{- $s := dict -}}
{{- with $o.smtp -}}
{{- if .enabled -}}
{{- $_ := set $s "emailmethod" "smtp" -}}
{{- $_ := set $s "emailsmtphost" (printf "%s:%d" .host (int .port)) -}}
{{- $_ := set $s "emailsmtpssl" (get (dict "starttls" "tls" "ssl" "ssl" "none" "") .security) -}}
{{- $_ := set $s "emailsmtpuser" .username -}}
{{- with .fromAddress -}}{{- $_ := set $s "siteadminemail" . -}}{{- $_ := set $s "siteadminbounce" . -}}{{- end -}}
{{- end -}}
{{- end -}}
{{- dict "adminUser" $o.admin.username "adminName" $o.admin.name "adminEmail" $o.admin.email "language" $o.language "extraHosts" $o.extraHosts "config" (default dict $o.config) "settings" (merge (dict) (default dict $o.settings) $s) | toPrettyJson -}}
{{- end -}}

{{/* ---- Parts of the pods that run LimeSurvey's code (web, setup, test) ---- */}}

{{- define "limesurvey.container.common" -}}
image: {{ include "common.images.image" (dict "image" .Values.image "context" $) }}
imagePullPolicy: {{ .Values.image.pullPolicy }}
{{ include "common.security.container" . }}
{{- end -}}

{{- define "limesurvey.env" -}}
envFrom:
  - configMapRef:
      name: {{ include "common.names.fullname" . }}-env
{{- with .Values.extraEnv }}
env: {{- toYaml . | nindent 2 }}
{{- end }}
{{- end -}}

{{- define "limesurvey.mounts" -}}
- {name: data, mountPath: /var/limesurvey}
- {name: tmp, mountPath: /tmp}
- {name: secrets, mountPath: /secrets, readOnly: true}
- {name: scripts, mountPath: /scripts, readOnly: true}
- {name: scripts, mountPath: /var/www/html/application/config/config.php, subPath: config.php, readOnly: true}
- {name: config, mountPath: /config, readOnly: true}
- {name: config, mountPath: /etc/php.d/99-chart.ini, subPath: php.ini, readOnly: true}
{{- end -}}

{{/* Usage: include "limesurvey.volumes" (dict "context" $ "adminPassword" true) */}}
{{- define "limesurvey.volumes" -}}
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
          name: {{ include "limesurvey.dbSecret" $ }}
          items: [{key: db-password, path: db-password}]
      {{- if .setup }}
      - secret:
          name: {{ include "limesurvey.adminSecret" $ }}
          items: [{key: admin-password, path: admin-password}]
      {{- if and $.Values.limesurvey.smtp.enabled $.Values.limesurvey.smtp.existingSecret }}
      - secret:
          name: {{ $.Values.limesurvey.smtp.existingSecret }}
          items: [{key: smtp-password, path: smtp-password}]
      {{- end }}
      {{- end }}
{{- if and .web (eq (include "limesurvey.codeVolume" $) "copy") }}
- {name: code, emptyDir: {}}
{{- else if .web }}
- name: code
  image:
    reference: {{ include "common.images.image" (dict "image" $.Values.image "context" $) }}
    pullPolicy: {{ $.Values.image.pullPolicy }}
{{- end }}
{{- end -}}

{{/* Copies the code for nginx, when it cannot be mounted straight from the image. Only the web pod needs it. */}}
{{- define "limesurvey.initCode" -}}
{{- if eq (include "limesurvey.codeVolume" .) "copy" }}
- name: copy-code
  {{- include "limesurvey.container.common" . | nindent 2 }}
  command: [php, /scripts/copy.php]
  volumeMounts:
    - {name: code, mountPath: /code}
    - {name: scripts, mountPath: /scripts, readOnly: true}
  resources:
    requests: {cpu: 100m, memory: 64Mi}
    limits: {memory: 512Mi}
{{- end }}
{{- end -}}

{{- define "limesurvey.initWait" -}}
- name: wait-for-setup
  {{- include "limesurvey.container.common" . | nindent 2 }}
  command: [/usr/local/bin/limesurvey-entrypoint, php, /scripts/wait.php]
  {{- include "limesurvey.env" . | nindent 2 }}
  volumeMounts: {{- include "limesurvey.mounts" . | nindent 4 }}
  resources:
    requests: {cpu: 20m, memory: 64Mi}
    limits: {memory: 512Mi}
{{- end -}}

{{/* Pod settings shared by every LimeSurvey pod. */}}
{{- define "limesurvey.pod.common" -}}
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
{{- if ne (include "limesurvey.sharedData" .) "true" }}
{{- $term := dict "topologyKey" "kubernetes.io/hostname" "labelSelector" (dict "matchLabels" (dict "app.kubernetes.io/instance" .Release.Name "app.kubernetes.io/name" (include "common.names.name" .) "limesurvey-data" "true")) }}
{{- $aff = merge $aff (dict "podAffinity" (dict "requiredDuringSchedulingIgnoredDuringExecution" (list $term))) }}
{{- end }}
{{- with $aff }}
affinity: {{- toYaml . | nindent 2 }}
{{- end }}
{{- end -}}

{{/* Labels of the pods that mount LimeSurvey's data. No chart version: it would restart pods for nothing. */}}
{{- define "limesurvey.pod.labels" -}}
{{ include "common.labels.selector" . }}
limesurvey-data: "true"
{{- with .context.Values.commonLabels }}
{{ toYaml . }}
{{- end }}
{{- end -}}

{{/* Restart pods when the configuration they read at start changes. */}}
{{- define "limesurvey.pod.annotations" -}}
checksum/config: {{ include (print $.Template.BasePath "/configmaps.yaml") . | sha256sum }}
{{- end -}}

{{- define "limesurvey.setup.podSpec" -}}
restartPolicy: Never
{{ include "limesurvey.pod.common" . }}
containers:
  - name: setup
    {{- include "limesurvey.container.common" . | nindent 4 }}
    command: [/usr/local/bin/limesurvey-entrypoint, php, /scripts/setup.php]
    {{- include "limesurvey.env" . | nindent 4 }}
    volumeMounts: {{- include "limesurvey.mounts" . | nindent 6 }}
    {{- include "common.resources" (dict "resources" .Values.setup.resources) | nindent 4 }}
volumes: {{- include "limesurvey.volumes" (dict "context" . "setup" true) | nindent 2 }}
{{- end -}}
