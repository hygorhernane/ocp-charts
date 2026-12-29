{{/* Matomo version from the tag (or appVersion). */}}
{{- define "matomo.version" -}}
{{- default .Chart.AppVersion .Values.image.tag | toString | regexFind "^[0-9]+\\.[0-9]+(\\.[0-9]+)?" | default .Chart.AppVersion -}}
{{- end -}}

{{- define "matomo.replicas" -}}
{{- if .Values.ha.enabled -}}{{ max 2 (int .Values.replicaCount) }}{{- else -}}{{ int .Values.replicaCount }}{{- end -}}
{{- end -}}

{{/* image | copy */}}
{{- define "matomo.codeVolume" -}}
{{- if ne .Values.codeVolume.type "auto" -}}{{ .Values.codeVolume.type }}
{{- else if semverCompare ">=1.35.0-0" .Capabilities.KubeVersion.Version -}}image
{{- else if and (eq (include "common.capabilities.isOpenShift" .) "true") (semverCompare ">=1.33.0-0" .Capabilities.KubeVersion.Version) -}}image
{{- else -}}copy
{{- end -}}
{{- end -}}

{{- define "matomo.url" -}}
{{- if .Values.matomo.url -}}{{ trimSuffix "/" .Values.matomo.url }}
{{- else if .Values.exposure.host -}}{{ ternary "https" "http" .Values.exposure.tls.enabled }}://{{ .Values.exposure.host }}
{{- else -}}http://{{ include "common.names.fullname" . }}:{{ .Values.service.port }}
{{- end -}}
{{- end -}}

{{/* Data on one node only: keep every pod that mounts it together. */}}
{{- define "matomo.sharedData" -}}
{{- if or .Values.persistence.data.existingClaim (eq .Values.persistence.data.accessMode "ReadWriteMany") -}}true{{- end -}}
{{- end -}}

{{- define "matomo.validate" -}}
{{- $many := or .Values.ha.enabled .Values.autoscaling.enabled (gt (int .Values.replicaCount) 1) -}}
{{- if and $many (ne (include "matomo.sharedData" .) "true") -}}
{{- fail "more than one replica needs shared data: set persistence.data.accessMode=ReadWriteMany (and a storageClass that supports it)" -}}
{{- end -}}
{{- if and (ne .Values.exposure.type "none") (not .Values.exposure.host) (not .Values.matomo.url) -}}
{{- fail "exposure.host is required: Matomo must know its public address, for example --set exposure.host=matomo.apps.example.com" -}}
{{- end -}}
{{- if and .Values.matomo.url (regexMatch "^https?://[^/]+/.+" (trimSuffix "/" .Values.matomo.url)) -}}
{{- fail "matomo.url must not contain a path" -}}
{{- end -}}
{{- include "common.validate.required" (dict "value" .Values.matomo.admin.email "name" "matomo.admin.email" "hint" "mail address of the administrator") -}}
{{- if eq .Values.database.mode "external" -}}
{{- include "common.validate.required" (dict "value" .Values.database.external.host "name" "database.external.host" "hint" "address of your database server") -}}
{{- include "common.validate.required" (dict "value" .Values.database.external.existingSecret "name" "database.external.existingSecret" "hint" "Secret with the key db-password") -}}
{{- end -}}
{{- if .Values.matomo.smtp.enabled -}}
{{- include "common.validate.required" (dict "value" .Values.matomo.smtp.host "name" "matomo.smtp.host" "hint" "address of your mail server") -}}
{{- end -}}
{{- end -}}

{{- define "matomo.adminSecret" -}}{{ default (include "common.names.fullname" .) .Values.matomo.admin.existingSecret }}{{- end -}}
{{- define "matomo.dbSecret" -}}{{ ternary .Values.database.external.existingSecret (include "common.names.fullname" .) (eq .Values.database.mode "external") }}{{- end -}}
{{/* PHP resources by size; more memory than the common presets. */}}
{{- define "matomo.php.resources" -}}
{{- $p := dict
  "small"  (dict "requests" (dict "cpu" "100m" "memory" "256Mi") "limits" (dict "memory" "1Gi"))
  "medium" (dict "requests" (dict "cpu" "500m" "memory" "1Gi")   "limits" (dict "memory" "2Gi"))
  "large"  (dict "requests" (dict "cpu" "2"    "memory" "2Gi")   "limits" (dict "memory" "4Gi")) -}}
{{- include "common.resources" (dict "resources" (default (index $p .Values.size) .Values.resources)) -}}
{{- end -}}

{{- define "matomo.php.maxChildren" -}}
{{- if .Values.php.maxChildren -}}{{ int .Values.php.maxChildren }}{{- else -}}{{ index (dict "small" 10 "medium" 20 "large" 40) .Values.size }}{{- end -}}
{{- end -}}

{{- define "matomo.dbPort" -}}
{{- if and (eq .Values.database.mode "external") .Values.database.external.port -}}{{ int .Values.database.external.port }}{{- else -}}3306{{- end -}}
{{- end -}}

{{/* What the setup Job applies. */}}
{{- define "matomo.site" -}}
{{- $o := .Values.matomo -}}
{{- $url := urlParse (include "matomo.url" .) -}}
{{- $g := dict "trusted_hosts" (concat (list $url.host) $o.extraHosts (list (printf "%s:%v" (include "common.names.fullname" .) .Values.service.port))) "enable_auto_update" 0 "enable_installer" 0 "enable_browser_archiving_triggering" (ternary 0 1 .Values.cron.enabled) -}}
{{- $m := dict "transport" "" -}}
{{- with $o.smtp -}}
{{- if .enabled -}}
{{- $m = dict "transport" "smtp" "host" .host "port" .port "username" .username "type" (ternary "Plain" "" (ne .username "")) "encryption" (get (dict "starttls" "tls" "ssl" "ssl" "none" "none") .security) -}}
{{- end -}}
{{- $_ := set $g "noreply_email_address" (default $o.admin.email .fromAddress) -}}
{{- end -}}
{{- $config := merge (dict) (default dict $o.config) (dict "General" $g "mail" $m) -}}
{{- dict "adminUser" $o.admin.username "adminEmail" $o.admin.email "language" $o.language "timezone" $o.timezone "currency" $o.currency "firstSite" $o.firstSite "config" $config | toPrettyJson -}}
{{- end -}}

{{/* ---- Parts of the pods that run Matomo's code (web, setup, test) ---- */}}

{{- define "matomo.container.common" -}}
image: {{ include "common.images.image" (dict "image" .Values.image "context" $) }}
imagePullPolicy: {{ .Values.image.pullPolicy }}
{{ include "common.security.container" . }}
{{- end -}}

{{- define "matomo.env" -}}
envFrom:
  - configMapRef:
      name: {{ include "common.names.fullname" . }}-env
{{- with .Values.extraEnv }}
env: {{- toYaml . | nindent 2 }}
{{- end }}
{{- end -}}

{{- define "matomo.mounts" -}}
- {name: data, mountPath: /var/matomo}
- {name: tmp, mountPath: /tmp}
- {name: secrets, mountPath: /secrets, readOnly: true}
- {name: scripts, mountPath: /scripts, readOnly: true}
- {name: config, mountPath: /config, readOnly: true}
- {name: config, mountPath: /etc/php.d/99-chart.ini, subPath: php.ini, readOnly: true}
{{- end -}}

{{/* Usage: include "matomo.volumes" (dict "context" $ "adminPassword" true) */}}
{{- define "matomo.volumes" -}}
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
          name: {{ include "matomo.dbSecret" $ }}
          items: [{key: db-password, path: db-password}]
      {{- if .setup }}
      - secret:
          name: {{ include "matomo.adminSecret" $ }}
          items: [{key: admin-password, path: admin-password}]
      {{- if and $.Values.matomo.smtp.enabled $.Values.matomo.smtp.existingSecret }}
      - secret:
          name: {{ $.Values.matomo.smtp.existingSecret }}
          items: [{key: smtp-password, path: smtp-password}]
      {{- end }}
      {{- end }}
{{- if and .web (eq (include "matomo.codeVolume" $) "copy") }}
- {name: code, emptyDir: {}}
{{- else if .web }}
- name: code
  image:
    reference: {{ include "common.images.image" (dict "image" $.Values.image "context" $) }}
    pullPolicy: {{ $.Values.image.pullPolicy }}
{{- end }}
{{- end -}}

{{/* Copies the code for nginx, when it cannot be mounted straight from the image. Only the web pod needs it. */}}
{{- define "matomo.initCode" -}}
{{- if eq (include "matomo.codeVolume" .) "copy" }}
- name: copy-code
  {{- include "matomo.container.common" . | nindent 2 }}
  command: [php, /scripts/copy.php]
  volumeMounts:
    - {name: code, mountPath: /code}
    - {name: scripts, mountPath: /scripts, readOnly: true}
  resources:
    requests: {cpu: 100m, memory: 64Mi}
    limits: {memory: 512Mi}
{{- end }}
{{- end -}}

{{- define "matomo.initWait" -}}
- name: wait-for-setup
  {{- include "matomo.container.common" . | nindent 2 }}
  command: [/usr/local/bin/matomo-entrypoint, php, /scripts/wait.php]
  {{- include "matomo.env" . | nindent 2 }}
  volumeMounts: {{- include "matomo.mounts" . | nindent 4 }}
  resources:
    requests: {cpu: 20m, memory: 64Mi}
    limits: {memory: 512Mi}
{{- end -}}

{{/* Pod settings shared by every Matomo pod. */}}
{{- define "matomo.pod.common" -}}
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
{{- if ne (include "matomo.sharedData" .) "true" }}
{{- $term := dict "topologyKey" "kubernetes.io/hostname" "labelSelector" (dict "matchLabels" (dict "app.kubernetes.io/instance" .Release.Name "app.kubernetes.io/name" (include "common.names.name" .) "matomo-data" "true")) }}
{{- $aff = merge $aff (dict "podAffinity" (dict "requiredDuringSchedulingIgnoredDuringExecution" (list $term))) }}
{{- end }}
{{- with $aff }}
affinity: {{- toYaml . | nindent 2 }}
{{- end }}
{{- end -}}

{{/* Labels of the pods that mount Matomo's data. No chart version: it would restart pods for nothing. */}}
{{- define "matomo.pod.labels" -}}
{{ include "common.labels.selector" . }}
matomo-data: "true"
{{- with .context.Values.commonLabels }}
{{ toYaml . }}
{{- end }}
{{- end -}}

{{/* Restart pods when the configuration they read at start changes. */}}
{{- define "matomo.pod.annotations" -}}
checksum/config: {{ include (print $.Template.BasePath "/configmaps.yaml") . | sha256sum }}
{{- end -}}

{{- define "matomo.setup.podSpec" -}}
restartPolicy: Never
{{ include "matomo.pod.common" . }}
containers:
  - name: setup
    {{- include "matomo.container.common" . | nindent 4 }}
    command: [/usr/local/bin/matomo-entrypoint, php, /scripts/setup.php]
    {{- include "matomo.env" . | nindent 4 }}
    volumeMounts: {{- include "matomo.mounts" . | nindent 6 }}
    {{- include "common.resources" (dict "resources" .Values.setup.resources) | nindent 4 }}
volumes: {{- include "matomo.volumes" (dict "context" . "setup" true) | nindent 2 }}
{{- end -}}
