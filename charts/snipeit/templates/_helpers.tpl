{{/* Snipe-IT version from the tag (or appVersion). */}}
{{- define "snipeit.version" -}}
{{- default .Chart.AppVersion .Values.image.tag | toString | regexFind "^[0-9]+\\.[0-9]+(\\.[0-9]+)?" | default .Chart.AppVersion -}}
{{- end -}}

{{- define "snipeit.replicas" -}}
{{- if .Values.ha.enabled -}}{{ max 2 (int .Values.replicaCount) }}{{- else -}}{{ int .Values.replicaCount }}{{- end -}}
{{- end -}}

{{/* image | copy */}}
{{- define "snipeit.codeVolume" -}}
{{- if ne .Values.codeVolume.type "auto" -}}{{ .Values.codeVolume.type }}
{{- else if semverCompare ">=1.35.0-0" .Capabilities.KubeVersion.Version -}}image
{{- else if and (eq (include "common.capabilities.isOpenShift" .) "true") (semverCompare ">=1.33.0-0" .Capabilities.KubeVersion.Version) -}}image
{{- else -}}copy
{{- end -}}
{{- end -}}

{{- define "snipeit.url" -}}
{{- if .Values.snipeit.url -}}{{ trimSuffix "/" .Values.snipeit.url }}
{{- else if .Values.exposure.host -}}{{ ternary "https" "http" .Values.exposure.tls.enabled }}://{{ .Values.exposure.host }}
{{- else -}}http://{{ include "common.names.fullname" . }}:{{ .Values.service.port }}
{{- end -}}
{{- end -}}

{{/* Data on one node only: keep every pod that mounts it together. */}}
{{- define "snipeit.sharedData" -}}
{{- if or .Values.persistence.data.existingClaim (eq .Values.persistence.data.accessMode "ReadWriteMany") -}}true{{- end -}}
{{- end -}}

{{- define "snipeit.validate" -}}
{{- $many := or .Values.ha.enabled .Values.autoscaling.enabled (gt (int .Values.replicaCount) 1) -}}
{{- if and $many (ne (include "snipeit.sharedData" .) "true") -}}
{{- fail "more than one replica needs shared data: set persistence.data.accessMode=ReadWriteMany (and a storageClass that supports it)" -}}
{{- end -}}
{{- if and (ne .Values.exposure.type "none") (not .Values.exposure.host) (not .Values.snipeit.url) -}}
{{- fail "exposure.host is required: Snipe-IT must know its public address, for example --set exposure.host=snipeit.apps.example.com" -}}
{{- end -}}
{{- if and .Values.snipeit.url (regexMatch "^https?://[^/]+/.+" (trimSuffix "/" .Values.snipeit.url)) -}}
{{- fail "snipeit.url must not contain a path" -}}
{{- end -}}
{{- include "common.validate.required" (dict "value" .Values.snipeit.admin.email "name" "snipeit.admin.email" "hint" "mail address of the administrator") -}}
{{- if eq .Values.database.mode "external" -}}
{{- include "common.validate.required" (dict "value" .Values.database.external.host "name" "database.external.host" "hint" "address of your database server") -}}
{{- include "common.validate.required" (dict "value" .Values.database.external.existingSecret "name" "database.external.existingSecret" "hint" "Secret with the key db-password") -}}
{{- end -}}
{{- if .Values.snipeit.smtp.enabled -}}
{{- include "common.validate.required" (dict "value" .Values.snipeit.smtp.host "name" "snipeit.smtp.host" "hint" "address of your mail server") -}}
{{- end -}}
{{- end -}}

{{- define "snipeit.adminSecret" -}}{{ default (include "common.names.fullname" .) .Values.snipeit.admin.existingSecret }}{{- end -}}
{{- define "snipeit.appSecret" -}}{{ default (include "common.names.fullname" .) .Values.snipeit.existingSecret }}{{- end -}}
{{- define "snipeit.dbSecret" -}}{{ ternary .Values.database.external.existingSecret (include "common.names.fullname" .) (eq .Values.database.mode "external") }}{{- end -}}
{{/* PHP resources by size; more memory than the common presets. */}}
{{- define "snipeit.php.resources" -}}
{{- $p := dict
  "small"  (dict "requests" (dict "cpu" "100m" "memory" "256Mi") "limits" (dict "memory" "1Gi"))
  "medium" (dict "requests" (dict "cpu" "500m" "memory" "1Gi")   "limits" (dict "memory" "2Gi"))
  "large"  (dict "requests" (dict "cpu" "2"    "memory" "2Gi")   "limits" (dict "memory" "4Gi")) -}}
{{- include "common.resources" (dict "resources" (default (index $p .Values.size) .Values.resources)) -}}
{{- end -}}

{{- define "snipeit.php.maxChildren" -}}
{{- if .Values.php.maxChildren -}}{{ int .Values.php.maxChildren }}{{- else -}}{{ index (dict "small" 10 "medium" 20 "large" 40) .Values.size }}{{- end -}}
{{- end -}}

{{- define "snipeit.dbPort" -}}
{{- if and (eq .Values.database.mode "external") .Values.database.external.port -}}{{ int .Values.database.external.port }}{{- else -}}3306{{- end -}}
{{- end -}}

{{/* What the setup Job applies. */}}
{{- define "snipeit.site" -}}
{{- $o := .Values.snipeit -}}
{{- dict "siteName" $o.siteName "adminUser" $o.admin.username "adminFirstName" $o.admin.firstName "adminLastName" $o.admin.lastName "adminEmail" $o.admin.email "language" $o.language "currency" $o.currency "settings" (default dict $o.settings) | toPrettyJson -}}
{{- end -}}

{{/* ---- Parts of the pods that run Snipe-IT's code (web, setup, test) ---- */}}

{{- define "snipeit.container.common" -}}
image: {{ include "common.images.image" (dict "image" .Values.image "context" $) }}
imagePullPolicy: {{ .Values.image.pullPolicy }}
{{ include "common.security.container" . }}
{{- end -}}

{{- define "snipeit.env" -}}
envFrom:
  - configMapRef:
      name: {{ include "common.names.fullname" . }}-env
env:
  - {name: APP_KEY, valueFrom: {secretKeyRef: {name: {{ include "snipeit.appSecret" . }}, key: app-key}}}
  - {name: DB_PASSWORD, valueFrom: {secretKeyRef: {name: {{ include "snipeit.dbSecret" . }}, key: db-password}}}
  {{- if and .Values.snipeit.smtp.enabled .Values.snipeit.smtp.existingSecret }}
  - {name: MAIL_PASSWORD, valueFrom: {secretKeyRef: {name: {{ .Values.snipeit.smtp.existingSecret }}, key: smtp-password}}}
  {{- end }}
{{- with .Values.extraEnv }}
{{ toYaml . | indent 2 }}
{{- end }}
{{- end -}}

{{- define "snipeit.mounts" -}}
- {name: data, mountPath: /var/snipeit}
- {name: tmp, mountPath: /tmp}
- {name: secrets, mountPath: /secrets, readOnly: true}
- {name: scripts, mountPath: /scripts, readOnly: true}
- {name: config, mountPath: /config, readOnly: true}
- {name: config, mountPath: /etc/php.d/99-chart.ini, subPath: php.ini, readOnly: true}
{{- end -}}

{{/* Usage: include "snipeit.volumes" (dict "context" $ "adminPassword" true) */}}
{{- define "snipeit.volumes" -}}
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
          name: {{ include "snipeit.dbSecret" $ }}
          items: [{key: db-password, path: db-password}]
      {{- if .setup }}
      - secret:
          name: {{ include "snipeit.adminSecret" $ }}
          items: [{key: admin-password, path: admin-password}]
      {{- end }}
{{- if and .web (eq (include "snipeit.codeVolume" $) "copy") }}
- {name: code, emptyDir: {}}
{{- else if .web }}
- name: code
  image:
    reference: {{ include "common.images.image" (dict "image" $.Values.image "context" $) }}
    pullPolicy: {{ $.Values.image.pullPolicy }}
{{- end }}
{{- end -}}

{{/* Copies the code for nginx, when it cannot be mounted straight from the image. Only the web pod needs it. */}}
{{- define "snipeit.initCode" -}}
{{- if eq (include "snipeit.codeVolume" .) "copy" }}
- name: copy-code
  {{- include "snipeit.container.common" . | nindent 2 }}
  command: [php, /scripts/copy.php]
  volumeMounts:
    - {name: code, mountPath: /code}
    - {name: scripts, mountPath: /scripts, readOnly: true}
  resources:
    requests: {cpu: 100m, memory: 64Mi}
    limits: {memory: 512Mi}
{{- end }}
{{- end -}}

{{- define "snipeit.initWait" -}}
- name: wait-for-setup
  {{- include "snipeit.container.common" . | nindent 2 }}
  command: [/usr/local/bin/snipeit-entrypoint, php, /scripts/wait.php]
  {{- include "snipeit.env" . | nindent 2 }}
  volumeMounts: {{- include "snipeit.mounts" . | nindent 4 }}
  resources:
    requests: {cpu: 20m, memory: 64Mi}
    limits: {memory: 512Mi}
{{- end -}}

{{/* Pod settings shared by every Snipe-IT pod. */}}
{{- define "snipeit.pod.common" -}}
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
{{- if ne (include "snipeit.sharedData" .) "true" }}
{{- $term := dict "topologyKey" "kubernetes.io/hostname" "labelSelector" (dict "matchLabels" (dict "app.kubernetes.io/instance" .Release.Name "app.kubernetes.io/name" (include "common.names.name" .) "snipeit-data" "true")) }}
{{- $aff = merge $aff (dict "podAffinity" (dict "requiredDuringSchedulingIgnoredDuringExecution" (list $term))) }}
{{- end }}
{{- with $aff }}
affinity: {{- toYaml . | nindent 2 }}
{{- end }}
{{- end -}}

{{/* Labels of the pods that mount Snipe-IT's data. No chart version: it would restart pods for nothing. */}}
{{- define "snipeit.pod.labels" -}}
{{ include "common.labels.selector" . }}
snipeit-data: "true"
{{- with .context.Values.commonLabels }}
{{ toYaml . }}
{{- end }}
{{- end -}}

{{/* Restart pods when the configuration they read at start changes. */}}
{{- define "snipeit.pod.annotations" -}}
checksum/config: {{ include (print $.Template.BasePath "/configmaps.yaml") . | sha256sum }}
{{- end -}}

{{- define "snipeit.setup.podSpec" -}}
restartPolicy: Never
{{ include "snipeit.pod.common" . }}
containers:
  - name: setup
    {{- include "snipeit.container.common" . | nindent 4 }}
    command: [/usr/local/bin/snipeit-entrypoint, php, /scripts/setup.php]
    {{- include "snipeit.env" . | nindent 4 }}
    volumeMounts: {{- include "snipeit.mounts" . | nindent 6 }}
    {{- include "common.resources" (dict "resources" .Values.setup.resources) | nindent 4 }}
volumes: {{- include "snipeit.volumes" (dict "context" . "setup" true) | nindent 2 }}
{{- end -}}
