{{/* Nextcloud version from the tag (or appVersion). */}}
{{- define "nextcloud.version" -}}
{{- default .Chart.AppVersion .Values.image.tag | toString | regexFind "^[0-9]+\\.[0-9]+(\\.[0-9]+)?" | default .Chart.AppVersion -}}
{{- end -}}

{{- define "nextcloud.replicas" -}}
{{- if .Values.ha.enabled -}}{{ max 2 (int .Values.replicaCount) }}{{- else -}}{{ int .Values.replicaCount }}{{- end -}}
{{- end -}}

{{/* image | copy */}}
{{- define "nextcloud.codeVolume" -}}
{{- if ne .Values.codeVolume.type "auto" -}}{{ .Values.codeVolume.type }}
{{- else if semverCompare ">=1.35.0-0" .Capabilities.KubeVersion.Version -}}image
{{- else if and (eq (include "common.capabilities.isOpenShift" .) "true") (semverCompare ">=1.33.0-0" .Capabilities.KubeVersion.Version) -}}image
{{- else -}}copy
{{- end -}}
{{- end -}}

{{- define "nextcloud.url" -}}
{{- if .Values.nextcloud.url -}}{{ trimSuffix "/" .Values.nextcloud.url }}
{{- else if .Values.exposure.host -}}{{ ternary "https" "http" .Values.exposure.tls.enabled }}://{{ .Values.exposure.host }}
{{- else -}}http://{{ include "common.names.fullname" . }}:{{ .Values.service.port }}
{{- end -}}
{{- end -}}

{{/* Data on one node only: keep every pod that mounts it together. */}}
{{- define "nextcloud.sharedData" -}}
{{- if or .Values.persistence.data.existingClaim (eq .Values.persistence.data.accessMode "ReadWriteMany") -}}true{{- end -}}
{{- end -}}

{{- define "nextcloud.validate" -}}
{{- $many := or .Values.ha.enabled .Values.autoscaling.enabled (gt (int .Values.replicaCount) 1) -}}
{{- if and $many (ne (include "nextcloud.sharedData" .) "true") -}}
{{- fail "more than one replica needs shared data: set persistence.data.accessMode=ReadWriteMany (and a storageClass that supports it)" -}}
{{- end -}}
{{- if and $many (eq .Values.cache.mode "none") -}}
{{- fail "more than one replica needs cache.mode=bundled or external: sessions and file locks live there" -}}
{{- end -}}
{{- if and (ne .Values.exposure.type "none") (not .Values.exposure.host) (not .Values.nextcloud.url) -}}
{{- fail "exposure.host is required: Nextcloud must know its public address, for example --set exposure.host=cloud.apps.example.com" -}}
{{- end -}}
{{- if and .Values.nextcloud.url (regexMatch "^https?://[^/]+/.+" (trimSuffix "/" .Values.nextcloud.url)) -}}
{{- fail "nextcloud.url must not contain a path" -}}
{{- end -}}
{{- range $k, $_ := .Values.nextcloud.config -}}
{{- if has $k (list "installed" "version" "secret" "passwordsalt" "instanceid" "maintenance" "config_is_read_only" "datadirectory" "apps_paths" "dbtype" "dbhost" "dbport" "dbname" "dbuser" "dbpassword" "dbtableprefix" "redis" "trusted_domains" "trusted_proxies" "overwriteprotocol" "overwrite.cli.url" "upgrade.disable-web") -}}
{{- fail (printf "nextcloud.config.%s is set by the chart or by Nextcloud itself; use the chart's own options" $k) -}}
{{- end -}}
{{- end -}}
{{- range $k, $_ := .Values.nextcloud.settings -}}
{{- if not (contains "/" $k) -}}{{- fail (printf "nextcloud.settings: write %s as app/name, for example core/%s" $k $k) -}}{{- end -}}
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
{{- with .Values.nextcloud.smtp -}}
{{- if .enabled -}}
{{- include "common.validate.required" (dict "value" .host "name" "nextcloud.smtp.host" "hint" "address of your mail server") -}}
{{- if not (regexMatch "^[^@]+@[^@]+$" .fromAddress) -}}{{- fail "nextcloud.smtp.fromAddress is required: the sender, for example cloud@example.com" -}}{{- end -}}
{{- if and .username (not .existingSecret) -}}{{- fail "nextcloud.smtp.existingSecret is required with a username: Secret with the key smtp-password" -}}{{- end -}}
{{- end -}}
{{- end -}}
{{- if .Values.collabora.enabled -}}
{{- include "common.validate.required" (dict "value" .Values.collabora.host "name" "collabora.host" "hint" "a second host name, for example office.apps.example.com") -}}
{{- if has "richdocuments" .Values.nextcloud.appsDisabled -}}{{- fail "collabora.enabled needs the app richdocuments; remove it from nextcloud.appsDisabled" -}}{{- end -}}
{{- end -}}
{{- end -}}

{{- define "nextcloud.adminSecret" -}}{{ default (include "common.names.fullname" .) .Values.nextcloud.admin.existingSecret }}{{- end -}}
{{- define "nextcloud.dbSecret" -}}{{ ternary .Values.database.external.existingSecret (include "common.names.fullname" .) (eq .Values.database.mode "external") }}{{- end -}}
{{- define "nextcloud.cacheSecret" -}}
{{- if eq .Values.cache.mode "bundled" -}}{{ include "common.names.fullname" . }}{{- else if eq .Values.cache.mode "external" -}}{{ .Values.cache.external.existingSecret }}{{- end -}}
{{- end -}}

{{/* PHP resources by size; more memory than the common presets. */}}
{{- define "nextcloud.php.resources" -}}
{{- $p := dict
  "small"  (dict "requests" (dict "cpu" "100m" "memory" "256Mi") "limits" (dict "memory" "1Gi"))
  "medium" (dict "requests" (dict "cpu" "500m" "memory" "1Gi")   "limits" (dict "memory" "2Gi"))
  "large"  (dict "requests" (dict "cpu" "2"    "memory" "2Gi")   "limits" (dict "memory" "4Gi")) -}}
{{- include "common.resources" (dict "resources" (default (index $p .Values.size) .Values.resources)) -}}
{{- end -}}

{{- define "nextcloud.php.maxChildren" -}}
{{- if .Values.php.maxChildren -}}{{ int .Values.php.maxChildren }}{{- else -}}{{ index (dict "small" 10 "medium" 20 "large" 40) .Values.size }}{{- end -}}
{{- end -}}

{{- define "nextcloud.dbPort" -}}
{{- if and (eq .Values.database.mode "external") .Values.database.external.port -}}{{ int .Values.database.external.port }}{{- else -}}{{ ternary 5432 3306 (eq .Values.database.type "postgresql") }}{{- end -}}
{{- end -}}

{{- define "nextcloud.cacheHost" -}}{{ ternary .Values.cache.external.host (printf "%s-cache" (include "common.names.fullname" .)) (eq .Values.cache.mode "external") }}{{- end -}}
{{- define "nextcloud.cachePort" -}}{{ ternary .Values.cache.external.port 6379 (eq .Values.cache.mode "external") | int }}{{- end -}}
{{- define "nextcloud.dbHost" -}}{{ ternary .Values.database.external.host (printf "%s-db" (include "common.names.fullname" .)) (eq .Values.database.mode "external") }}{{- end -}}

{{/* What the setup Job applies, and the settings every pod reads (files/scripts/config.php adds the passwords). */}}
{{- define "nextcloud.site" -}}
{{- $full := include "common.names.fullname" . -}}
{{- $url := include "nextcloud.url" . -}}
{{- $o := .Values.nextcloud -}}
{{- $c := dict
  "overwrite.cli.url" $url
  "overwriteprotocol" (regexFind "^https?" $url)
  "trusted_domains" (concat (list (regexReplaceAll "^https?://" $url "" | regexFind "^[^:/]+")) $o.extraHosts (list $full) | uniq)
  "trusted_proxies" list
  "default_language" $o.language
  "maintenance_window_start" (int $o.maintenanceWindowStart)
  "setup_create_db_user" false
  "dbtype" (ternary "pgsql" "mysql" (eq .Values.database.type "postgresql"))
  "dbhost" (printf "%s:%s" (include "nextcloud.dbHost" .) (include "nextcloud.dbPort" .))
  "dbname" .Values.database.name
  "dbuser" .Values.database.user
  "dbtableprefix" .Values.database.tablePrefix -}}
{{- if ne .Values.database.type "postgresql" -}}{{- $_ := set $c "mysql.utf8mb4" true -}}{{- end -}}
{{- with $o.phoneRegion -}}{{- $_ := set $c "default_phone_region" . -}}{{- end -}}
{{- if ne .Values.cache.mode "none" -}}
{{- $_ := set $c "memcache.distributed" "\\OC\\Memcache\\Redis" -}}
{{- $_ := set $c "memcache.locking" "\\OC\\Memcache\\Redis" -}}
{{- $_ := set $c "redis" (dict "host" (include "nextcloud.cacheHost" .) "port" (include "nextcloud.cachePort" . | int)) -}}
{{- end -}}
{{- with $o.smtp -}}
{{- if .enabled -}}
{{- $_ := set $c "mail_smtpmode" "smtp" -}}
{{- $_ := set $c "mail_smtphost" .host -}}
{{- $_ := set $c "mail_smtpport" (int .port) -}}
{{- $_ := set $c "mail_smtpsecure" (ternary "ssl" "" (eq .security "ssl")) -}}
{{- $_ := set $c "mail_smtpauth" (ne .username "") -}}
{{- $_ := set $c "mail_smtpname" .username -}}
{{- $_ := set $c "mail_from_address" (splitList "@" .fromAddress | first) -}}
{{- $_ := set $c "mail_domain" (splitList "@" .fromAddress | last) -}}
{{- end -}}
{{- end -}}
{{- $s := deepCopy (default dict $o.settings) -}}
{{- $office := false -}}
{{- $apps := $o.apps -}}
{{- if .Values.collabora.enabled -}}
{{- $apps = append $apps "richdocuments" | uniq -}}
{{- $office = dict "url" (printf "http://%s-collabora:9980" $full) "callback" (printf "http://%s:%v" $full (int .Values.service.port)) -}}
{{- $_ := set $s "richdocuments/public_wopi_url" (printf "%s://%s" (ternary "https" "http" .Values.exposure.tls.enabled) .Values.collabora.host) -}}
{{- $_ := set $s "richdocuments/wopi_allowlist" "10.0.0.0/8,100.64.0.0/10,172.16.0.0/12,192.168.0.0/16,fc00::/7" -}}
{{- end -}}
{{- dict "adminUser" $o.admin.username "adminEmail" $o.admin.email "apps" $apps "appsDisabled" $o.appsDisabled "settings" $s "collabora" $office "config" (merge (dict) $c (default dict $o.config)) | toPrettyJson -}}
{{- end -}}

{{/* ---- Parts of the pods that run Nextcloud's code (web, setup, test) ---- */}}

{{- define "nextcloud.container.common" -}}
image: {{ include "common.images.image" (dict "image" .Values.image "context" $) }}
imagePullPolicy: {{ .Values.image.pullPolicy }}
{{ include "common.security.container" . }}
{{- end -}}

{{- define "nextcloud.env" -}}
envFrom:
  - configMapRef:
      name: {{ include "common.names.fullname" . }}-env
{{- with .Values.extraEnv }}
env: {{- toYaml . | nindent 2 }}
{{- end }}
{{- end -}}

{{- define "nextcloud.mounts" -}}
- {name: data, mountPath: /var/nextcloud}
- {name: tmp, mountPath: /tmp}
- {name: secrets, mountPath: /secrets, readOnly: true}
- {name: scripts, mountPath: /scripts, readOnly: true}
- {name: config, mountPath: /config, readOnly: true}
- {name: config, mountPath: /etc/php.d/99-chart.ini, subPath: php.ini, readOnly: true}
{{- end -}}

{{/* Usage: include "nextcloud.volumes" (dict "context" $ "setup" true) */}}
{{- define "nextcloud.volumes" -}}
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
          name: {{ include "nextcloud.dbSecret" $ }}
          items: [{key: db-password, path: db-password}]
      {{- with include "nextcloud.cacheSecret" $ }}
      - secret:
          name: {{ . }}
          items: [{key: cache-password, path: cache-password}]
      {{- end }}
      {{- if and $.Values.nextcloud.smtp.enabled $.Values.nextcloud.smtp.existingSecret }}
      - secret:
          name: {{ $.Values.nextcloud.smtp.existingSecret }}
          items: [{key: smtp-password, path: smtp-password}]
      {{- end }}
      {{- if .setup }}
      - secret:
          name: {{ include "nextcloud.adminSecret" $ }}
          items: [{key: admin-password, path: admin-password}]
      {{- end }}
{{- if and .web (eq (include "nextcloud.codeVolume" $) "copy") }}
- {name: code, emptyDir: {}}
{{- else if .web }}
- name: code
  image:
    reference: {{ include "common.images.image" (dict "image" $.Values.image "context" $) }}
    pullPolicy: {{ $.Values.image.pullPolicy }}
{{- end }}
{{- end -}}

{{/* Copies the code for nginx, when it cannot be mounted straight from the image. Only the web pod needs it. */}}
{{- define "nextcloud.initCode" -}}
{{- if eq (include "nextcloud.codeVolume" .) "copy" }}
- name: copy-code
  {{- include "nextcloud.container.common" . | nindent 2 }}
  command: [php, /scripts/copy.php]
  volumeMounts:
    - {name: code, mountPath: /code}
    - {name: scripts, mountPath: /scripts, readOnly: true}
  resources:
    requests: {cpu: 100m, memory: 64Mi}
    limits: {memory: 512Mi}
{{- end }}
{{- end -}}

{{- define "nextcloud.initWait" -}}
- name: wait-for-setup
  {{- include "nextcloud.container.common" . | nindent 2 }}
  command: [/usr/local/bin/nextcloud-entrypoint, php, /scripts/wait.php]
  {{- include "nextcloud.env" . | nindent 2 }}
  volumeMounts: {{- include "nextcloud.mounts" . | nindent 4 }}
  resources:
    requests: {cpu: 20m, memory: 64Mi}
    limits: {memory: 512Mi}
{{- end -}}

{{/* Pod settings shared by every Nextcloud pod. */}}
{{- define "nextcloud.pod.common" -}}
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
{{- if ne (include "nextcloud.sharedData" .) "true" }}
{{- $term := dict "topologyKey" "kubernetes.io/hostname" "labelSelector" (dict "matchLabels" (dict "app.kubernetes.io/instance" .Release.Name "app.kubernetes.io/name" (include "common.names.name" .) "nextcloud-data" "true")) }}
{{- $aff = merge $aff (dict "podAffinity" (dict "requiredDuringSchedulingIgnoredDuringExecution" (list $term))) }}
{{- end }}
{{- with $aff }}
affinity: {{- toYaml . | nindent 2 }}
{{- end }}
{{- end -}}

{{/* Labels of the pods that mount Nextcloud's data. No chart version: it would restart pods for nothing. */}}
{{- define "nextcloud.pod.labels" -}}
{{ include "common.labels.selector" . }}
nextcloud-data: "true"
{{- with .context.Values.commonLabels }}
{{ toYaml . }}
{{- end }}
{{- end -}}

{{/* Restart pods when the configuration they read at start changes. */}}
{{- define "nextcloud.pod.annotations" -}}
checksum/config: {{ include (print $.Template.BasePath "/configmaps.yaml") . | sha256sum }}
{{- end -}}

{{- define "nextcloud.setup.podSpec" -}}
restartPolicy: Never
{{ include "nextcloud.pod.common" . }}
containers:
  - name: setup
    {{- include "nextcloud.container.common" . | nindent 4 }}
    command: [/usr/local/bin/nextcloud-entrypoint, php, /scripts/setup.php]
    {{- include "nextcloud.env" . | nindent 4 }}
    env:
      - {name: PGAPPNAME, value: nextcloud-setup}   # so that a later attempt can end what a killed one left open
    volumeMounts: {{- include "nextcloud.mounts" . | nindent 6 }}
    {{- include "common.resources" (dict "resources" .Values.setup.resources) | nindent 4 }}
volumes: {{- include "nextcloud.volumes" (dict "context" . "setup" true) | nindent 2 }}
{{- end -}}
