{{/* Drupal version from the tag (or appVersion). */}}
{{- define "drupal.version" -}}
{{- default .Chart.AppVersion .Values.image.tag | toString | regexFind "^[0-9]+\\.[0-9]+(\\.[0-9]+)?" | default .Chart.AppVersion -}}
{{- end -}}

{{- define "drupal.replicas" -}}
{{- if .Values.ha.enabled -}}{{ max 2 (int .Values.replicaCount) }}{{- else -}}{{ int .Values.replicaCount }}{{- end -}}
{{- end -}}

{{/* image | copy */}}
{{- define "drupal.codeVolume" -}}
{{- if ne .Values.codeVolume.type "auto" -}}{{ .Values.codeVolume.type }}
{{- else if semverCompare ">=1.35.0-0" .Capabilities.KubeVersion.Version -}}image
{{- else if and (eq (include "common.capabilities.isOpenShift" .) "true") (semverCompare ">=1.33.0-0" .Capabilities.KubeVersion.Version) -}}image
{{- else -}}copy
{{- end -}}
{{- end -}}

{{- define "drupal.url" -}}
{{- if .Values.drupal.url -}}{{ trimSuffix "/" .Values.drupal.url }}
{{- else if .Values.exposure.host -}}{{ ternary "https" "http" .Values.exposure.tls.enabled }}://{{ .Values.exposure.host }}
{{- else -}}http://{{ include "common.names.fullname" . }}:{{ .Values.service.port }}
{{- end -}}
{{- end -}}

{{/* Data on one node only: keep every pod that mounts it together. */}}
{{- define "drupal.sharedData" -}}
{{- if or .Values.persistence.data.existingClaim (eq .Values.persistence.data.accessMode "ReadWriteMany") -}}true{{- end -}}
{{- end -}}

{{- define "drupal.validate" -}}
{{- $many := or .Values.ha.enabled .Values.autoscaling.enabled (gt (int .Values.replicaCount) 1) -}}
{{- if and $many (ne (include "drupal.sharedData" .) "true") -}}
{{- fail "more than one replica needs shared data: set persistence.data.accessMode=ReadWriteMany (and a storageClass that supports it)" -}}
{{- end -}}
{{- if and (ne .Values.exposure.type "none") (not .Values.exposure.host) (not .Values.drupal.url) -}}
{{- fail "exposure.host is required: Drupal must know its public address, for example --set exposure.host=drupal.apps.example.com" -}}
{{- end -}}
{{- if and .Values.drupal.url (regexMatch "^https?://[^/]+/.+" (trimSuffix "/" .Values.drupal.url)) -}}
{{- fail "drupal.url must not contain a path" -}}
{{- end -}}
{{- include "common.validate.required" (dict "value" .Values.drupal.admin.email "name" "drupal.admin.email" "hint" "mail address of the administrator") -}}
{{- if and (eq .Values.database.mode "bundled") (ne .Values.database.type "postgresql") -}}
{{- fail "database.mode=bundled supports only postgresql; use database.mode=external for mariadb and mysql" -}}
{{- end -}}
{{- if eq .Values.database.mode "external" -}}
{{- include "common.validate.required" (dict "value" .Values.database.external.host "name" "database.external.host" "hint" "address of your database server") -}}
{{- include "common.validate.required" (dict "value" .Values.database.external.existingSecret "name" "database.external.existingSecret" "hint" "Secret with the key db-password") -}}
{{- end -}}
{{- if .Values.drupal.smtp.enabled -}}
{{- include "common.validate.required" (dict "value" .Values.drupal.smtp.host "name" "drupal.smtp.host" "hint" "address of your mail server") -}}
{{- end -}}
{{- end -}}

{{- define "drupal.adminSecret" -}}{{ default (include "common.names.fullname" .) .Values.drupal.admin.existingSecret }}{{- end -}}
{{- define "drupal.dbSecret" -}}{{ ternary .Values.database.external.existingSecret (include "common.names.fullname" .) (eq .Values.database.mode "external") }}{{- end -}}
{{/* PHP resources by size; more memory than the common presets. */}}
{{- define "drupal.php.resources" -}}
{{- $p := dict
  "small"  (dict "requests" (dict "cpu" "100m" "memory" "256Mi") "limits" (dict "memory" "1Gi"))
  "medium" (dict "requests" (dict "cpu" "500m" "memory" "1Gi")   "limits" (dict "memory" "2Gi"))
  "large"  (dict "requests" (dict "cpu" "2"    "memory" "2Gi")   "limits" (dict "memory" "4Gi")) -}}
{{- include "common.resources" (dict "resources" (default (index $p .Values.size) .Values.resources)) -}}
{{- end -}}

{{- define "drupal.php.maxChildren" -}}
{{- if .Values.php.maxChildren -}}{{ int .Values.php.maxChildren }}{{- else -}}{{ index (dict "small" 10 "medium" 20 "large" 40) .Values.size }}{{- end -}}
{{- end -}}

{{- define "drupal.dbPort" -}}
{{- if and (eq .Values.database.mode "external") .Values.database.external.port -}}{{ int .Values.database.external.port }}{{- else -}}{{ ternary 5432 3306 (eq .Values.database.type "postgresql") }}{{- end -}}
{{- end -}}

{{/* What the setup Job applies. */}}
{{- define "drupal.site" -}}
{{- $o := .Values.drupal -}}
{{- dict "siteName" $o.siteName "adminUser" $o.admin.username "adminEmail" $o.admin.email "siteMail" (default $o.admin.email $o.smtp.fromAddress) "language" $o.language "recipe" $o.recipe "profile" $o.profile "cron" .Values.cron.enabled "config" (default dict $o.config) "extraRecipes" (default list $o.extraRecipes) "theme" $o.theme | toPrettyJson -}}
{{- end -}}

{{/* ---- Parts of the pods that run Drupal's code (web, setup, test) ---- */}}

{{- define "drupal.container.common" -}}
image: {{ include "common.images.image" (dict "image" .Values.image "context" $) }}
imagePullPolicy: {{ .Values.image.pullPolicy }}
{{ include "common.security.container" . }}
{{- end -}}

{{- define "drupal.env" -}}
envFrom:
  - configMapRef:
      name: {{ include "common.names.fullname" . }}-env
{{- with .Values.extraEnv }}
env: {{- toYaml . | nindent 2 }}
{{- end }}
{{- end -}}

{{- define "drupal.mounts" -}}
- {name: data, mountPath: /var/drupal}
- {name: tmp, mountPath: /tmp}
- {name: secrets, mountPath: /secrets, readOnly: true}
- {name: scripts, mountPath: /scripts, readOnly: true}
- {name: scripts, mountPath: /var/drupal/settings.local.php, subPath: settings.local.php, readOnly: true}
- {name: config, mountPath: /config, readOnly: true}
- {name: config, mountPath: /etc/php.d/99-chart.ini, subPath: php.ini, readOnly: true}
{{- end -}}

{{/* Usage: include "drupal.volumes" (dict "context" $ "adminPassword" true) */}}
{{- define "drupal.volumes" -}}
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
          name: {{ include "drupal.dbSecret" $ }}
          items: [{key: db-password, path: db-password}]
      {{- if and $.Values.drupal.smtp.enabled $.Values.drupal.smtp.existingSecret }}
      - secret:
          name: {{ $.Values.drupal.smtp.existingSecret }}
          items: [{key: smtp-password, path: smtp-password}]
      {{- end }}
      {{- if .setup }}
      - secret:
          name: {{ include "drupal.adminSecret" $ }}
          items: [{key: admin-password, path: admin-password}]
      {{- end }}
{{- if and .web (eq (include "drupal.codeVolume" $) "copy") }}
- {name: code, emptyDir: {}}
{{- else if .web }}
- name: code
  image:
    reference: {{ include "common.images.image" (dict "image" $.Values.image "context" $) }}
    pullPolicy: {{ $.Values.image.pullPolicy }}
{{- end }}
{{- end -}}

{{/* Copies the code for nginx, when it cannot be mounted straight from the image. Only the web pod needs it. */}}
{{- define "drupal.initCode" -}}
{{- if eq (include "drupal.codeVolume" .) "copy" }}
- name: copy-code
  {{- include "drupal.container.common" . | nindent 2 }}
  command: [php, /scripts/copy.php]
  volumeMounts:
    - {name: code, mountPath: /code}
    - {name: scripts, mountPath: /scripts, readOnly: true}
  resources:
    requests: {cpu: 100m, memory: 64Mi}
    limits: {memory: 512Mi}
{{- end }}
{{- end -}}

{{- define "drupal.initWait" -}}
- name: wait-for-setup
  {{- include "drupal.container.common" . | nindent 2 }}
  command: [/usr/local/bin/drupal-entrypoint, php, /scripts/wait.php]
  {{- include "drupal.env" . | nindent 2 }}
  volumeMounts: {{- include "drupal.mounts" . | nindent 4 }}
  resources:
    requests: {cpu: 20m, memory: 64Mi}
    limits: {memory: 512Mi}
{{- end -}}

{{/* Pod settings shared by every Drupal pod. */}}
{{- define "drupal.pod.common" -}}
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
{{- if ne (include "drupal.sharedData" .) "true" }}
{{- $term := dict "topologyKey" "kubernetes.io/hostname" "labelSelector" (dict "matchLabels" (dict "app.kubernetes.io/instance" .Release.Name "app.kubernetes.io/name" (include "common.names.name" .) "drupal-data" "true")) }}
{{- $aff = merge $aff (dict "podAffinity" (dict "requiredDuringSchedulingIgnoredDuringExecution" (list $term))) }}
{{- end }}
{{- with $aff }}
affinity: {{- toYaml . | nindent 2 }}
{{- end }}
{{- end -}}

{{/* Labels of the pods that mount Drupal's data. No chart version: it would restart pods for nothing. */}}
{{- define "drupal.pod.labels" -}}
{{ include "common.labels.selector" . }}
drupal-data: "true"
{{- with .context.Values.commonLabels }}
{{ toYaml . }}
{{- end }}
{{- end -}}

{{/* Restart pods when the configuration they read at start changes. */}}
{{- define "drupal.pod.annotations" -}}
checksum/config: {{ include (print $.Template.BasePath "/configmaps.yaml") . | sha256sum }}
{{- end -}}

{{- define "drupal.setup.podSpec" -}}
restartPolicy: Never
{{ include "drupal.pod.common" . }}
containers:
  - name: setup
    {{- include "drupal.container.common" . | nindent 4 }}
    command: [/usr/local/bin/drupal-entrypoint, php, /scripts/setup.php]
    {{- include "drupal.env" . | nindent 4 }}
    volumeMounts: {{- include "drupal.mounts" . | nindent 6 }}
    {{- include "common.resources" (dict "resources" .Values.setup.resources) | nindent 4 }}
volumes: {{- include "drupal.volumes" (dict "context" . "setup" true) | nindent 2 }}
{{- end -}}
