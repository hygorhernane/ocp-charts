{{- define "wordpress.version" -}}{{ default .Chart.AppVersion .Values.image.tag | toString | regexFind "^[0-9]+\\.[0-9]+(\\.[0-9]+)?" | default .Chart.AppVersion }}{{- end -}}
{{- define "wordpress.adminSecret" -}}{{ default (include "common.names.fullname" .) .Values.wordpress.admin.existingSecret }}{{- end -}}
{{- define "wordpress.dbSecret" -}}{{ ternary .Values.database.external.existingSecret (include "common.names.fullname" .) (eq .Values.database.mode "external") }}{{- end -}}
{{- define "wordpress.url" -}}
{{- if .Values.exposure.host -}}{{ ternary "https" "http" .Values.exposure.tls.enabled }}://{{ .Values.exposure.host }}
{{- else -}}http://{{ include "common.names.fullname" . }}:8080{{- end -}}
{{- end -}}
{{- define "wordpress.shared" -}}{{ if or .Values.persistence.data.existingClaim (eq .Values.persistence.data.accessMode "ReadWriteMany") }}true{{ end }}{{- end -}}
{{- define "wordpress.many" -}}{{ if or .Values.ha.enabled .Values.autoscaling.enabled }}true{{ end }}{{- end -}}
{{- define "wordpress.children" -}}{{ if .Values.php.maxChildren }}{{ int .Values.php.maxChildren }}{{ else }}{{ index (dict "small" 10 "medium" 20 "large" 40) .Values.size }}{{ end }}{{- end -}}

{{/* image | copy */}}
{{- define "wordpress.codeVolume" -}}
{{- if ne .Values.codeVolume.type "auto" -}}{{ .Values.codeVolume.type }}
{{- else if semverCompare ">=1.35.0-0" .Capabilities.KubeVersion.Version -}}image
{{- else if and (eq (include "common.capabilities.isOpenShift" .) "true") (semverCompare ">=1.33.0-0" .Capabilities.KubeVersion.Version) -}}image
{{- else -}}copy{{- end -}}
{{- end -}}

{{- define "wordpress.validate" -}}
{{- $v := .Values -}}
{{- if and (ne $v.exposure.type "none") (not $v.exposure.host) -}}{{ fail "exposure.host is required: WordPress must know its public address (or set exposure.type=none)" }}{{- end -}}
{{- include "common.validate.required" (dict "value" $v.wordpress.admin.email "name" "wordpress.admin.email" "hint" "mail address of the administrator") -}}
{{- if and (include "wordpress.many" .) (not (include "wordpress.shared" .)) -}}{{ fail "several web pods need a shared volume: set persistence.data.accessMode=ReadWriteMany (and a storageClass that supports it)" }}{{- end -}}
{{- if eq $v.database.mode "external" -}}
{{- include "common.validate.required" (dict "value" $v.database.external.host "name" "database.external.host" "hint" "address of your database server") -}}
{{- include "common.validate.required" (dict "value" $v.database.external.existingSecret "name" "database.external.existingSecret" "hint" "a Secret with the key db-password") -}}
{{- end -}}
{{- if and (or $v.monitoring.serviceMonitor.enabled $v.monitoring.dashboards.enabled) (not $v.monitoring.exporter.enabled) -}}{{ fail "monitoring.serviceMonitor and monitoring.dashboards need monitoring.exporter.enabled=true" }}{{- end -}}
{{- if eq (lower $v.wordpress.admin.username) "admin" -}}{{ fail "wordpress.admin.username: choose another name than \"admin\", it is the first one attackers try" }}{{- end -}}
{{- if $v.wordpress.smtp.enabled -}}
{{- include "common.validate.required" (dict "value" $v.wordpress.smtp.host "name" "wordpress.smtp.host" "hint" "address of your mail server") -}}
{{- if and $v.wordpress.smtp.username (not $v.wordpress.smtp.existingSecret) -}}{{ fail "wordpress.smtp.existingSecret is required with a username: a Secret with the key smtp-password" }}{{- end -}}
{{- end -}}
{{- end -}}

{{/* The values that the chart's scripts read. */}}
{{- define "wordpress.site" -}}
{{- $w := .Values.wordpress -}}
{{- $m := $w.smtp -}}
{{- $smtp := false -}}
{{- if $m.enabled }}{{ $smtp = dict "host" $m.host "port" (int $m.port) "security" $m.security "username" $m.username "from" (default $w.admin.email $m.from) }}{{ end -}}
{{- dict "title" $w.title "language" $w.language "timezone" $w.timezone "admin" (pick $w.admin "username" "email") "demo" .Values.demo.enabled
  "doors" (dict "fileMods" $w.fileMods "xmlrpc" $w.xmlrpc "comments" $w.comments "registration" $w.registration "userListing" $w.userListing)
  "plugins" $w.plugins "themes" $w.themes "activeTheme" $w.activeTheme "options" $w.options "smtp" $smtp | toPrettyJson -}}
{{- end -}}

{{/* Changes with the version and with everything the setup works with. The pods wait for the setup that has this mark. */}}
{{- define "wordpress.setupId" -}}
{{- printf "%s|%s|%s|%s|%s" (include "common.images.image" (dict "image" .Values.image "context" $)) (include "wordpress.site" .) (toJson .Values.database) (include "wordpress.url" .) ((.Files.Glob "files/scripts/{setup,demo,lib}.php").AsConfig) | sha256sum | trunc 12 -}}
{{- end -}}

{{- define "wordpress.container" -}}
image: {{ include "common.images.image" (dict "image" .Values.image "context" $) }}
imagePullPolicy: {{ .Values.image.pullPolicy }}
{{ include "common.security.container" . }}
{{- end -}}

{{- define "wordpress.env" -}}
{{- $d := .Values.database -}}{{- $ext := eq $d.mode "external" -}}
{{- $host := ternary $d.external.host (printf "%s-db" (include "common.names.fullname" .)) $ext -}}{{- $port := ternary (int $d.external.port) 3306 $ext -}}
- {name: SETUP_ID, value: {{ include "wordpress.setupId" . | quote }}}
- {name: WORDPRESS_URL, value: {{ include "wordpress.url" . | quote }}}
- {name: WORDPRESS_DB_HOST, value: "{{ $host }}:{{ $port }}"}
- {name: WORDPRESS_DB_HOST_ONLY, value: {{ $host | quote }}}
- {name: WORDPRESS_DB_PORT, value: {{ $port | quote }}}
- {name: WORDPRESS_DB_NAME, value: {{ $d.name | quote }}}
- {name: WORDPRESS_DB_USER, value: {{ $d.user | quote }}}
- {name: WORDPRESS_DB_PASSWORD_FILE, value: /secrets/db-password}
- {name: WORDPRESS_TABLE_PREFIX, value: {{ $d.tablePrefix | quote }}}
- {name: DB_TLS, value: {{ and $ext $d.external.tls | quote }}}
- {name: WORDPRESS_DISABLE_WP_CRON, value: "true"}
- {name: WORDPRESS_CONFIG_EXTRA, value: {{ printf "require '/scripts/config.php';\n%s" .Values.wordpress.extraConfig | quote }}}
- {name: CRON_INTERVAL, value: {{ int .Values.cron.intervalSeconds | quote }}}
{{- end -}}

{{- define "wordpress.mounts" -}}
- {name: tmp, mountPath: /tmp}
- {name: data, mountPath: /var/wordpress}
- {name: config, mountPath: /config, readOnly: true}
- {name: config, mountPath: /etc/php.d/99-chart.ini, subPath: php.ini, readOnly: true}
- {name: scripts, mountPath: /scripts, readOnly: true}
- {name: rules, mountPath: /chart-plugins, readOnly: true}
- {name: secrets, mountPath: /secrets, readOnly: true}
{{- if .Values.trustedCA.existingConfigMap }}
- {name: ca, mountPath: /ca, readOnly: true}
{{- end }}
{{- end -}}

{{/* Settings of every pod that runs WordPress. Usage: include "wordpress.pod" (dict "context" $ "part" "web") */}}
{{- define "wordpress.pod" -}}
{{- $ := .context -}}{{- $v := $.Values -}}
serviceAccountName: {{ include "common.names.serviceAccount" $ }}
automountServiceAccountToken: false
enableServiceLinks: false
{{- with include "common.images.pullSecrets" $ }}
{{ trim . }}
{{- end }}
{{ include "common.security.pod" $ }}
  {{- if not (dig "fsGroupChangePolicy" "" $v.podSecurityContext) }}
  fsGroupChangePolicy: OnRootMismatch
  {{- end }}
{{- with $v.nodeSelector }}
nodeSelector: {{- toYaml . | nindent 2 }}
{{- end }}
{{- with $v.tolerations }}
tolerations: {{- toYaml . | nindent 2 }}
{{- end }}
{{- $aff := deepCopy $v.affinity }}
{{- if not (include "wordpress.shared" $) }}
{{- /* The volume can be on one node only: keep every pod that mounts it there. */ -}}
{{- $aff = merge $aff (dict "podAffinity" (dict "requiredDuringSchedulingIgnoredDuringExecution" (list (dict "topologyKey" "kubernetes.io/hostname" "labelSelector" (dict "matchLabels" (dict "app.kubernetes.io/instance" $.Release.Name "app.kubernetes.io/name" (include "common.names.name" $) "wordpress-data" "true")))))) }}
{{- end }}
{{- with $aff }}
affinity: {{- toYaml . | nindent 2 }}
{{- end }}
{{- end -}}

{{- define "wordpress.volumes" -}}
{{- $ := .context -}}{{- $full := include "common.names.fullname" $ -}}
- {name: tmp, emptyDir: {}}
- {name: data, persistentVolumeClaim: {claimName: {{ default (printf "%s-data" $full) $.Values.persistence.data.existingClaim }}}}
- {name: config, configMap: {name: {{ $full }}}}
- {name: scripts, configMap: {name: {{ $full }}-scripts}}
- {name: rules, configMap: {name: {{ $full }}-scripts, items: [{key: chart-rules.php, path: chart-rules.php}]}}
{{- with $.Values.trustedCA.existingConfigMap }}
- {name: ca, emptyDir: {}}
- {name: ca-sources, configMap: {name: {{ . }}}}
{{- end }}
- name: secrets
  projected:
    defaultMode: 0440
    sources:
      - secret: {name: {{ include "wordpress.dbSecret" $ }}, items: [{key: db-password, path: db-password}]}
      {{- if and $.Values.wordpress.smtp.enabled $.Values.wordpress.smtp.existingSecret }}
      - secret: {name: {{ $.Values.wordpress.smtp.existingSecret }}, items: [{key: smtp-password, path: smtp-password}]}
      {{- end }}
      {{- if .admin }}
      - secret: {name: {{ include "wordpress.adminSecret" $ }}, items: [{key: admin-password, path: admin-password}]}
      {{- end }}
{{- end -}}

{{/* One list of authorities for PHP: the public ones and your own. */}}
{{- define "wordpress.initCa" -}}
{{- if .Values.trustedCA.existingConfigMap }}
- name: authorities
  {{- include "wordpress.container" . | nindent 2 }}
  command: [/usr/bin/php, -n, -r, 'foreach (["/etc/pki/ca-trust/extracted/pem/tls-ca-bundle.pem", ...glob("/ca-sources/*.{crt,pem}", GLOB_BRACE)] as $f) { file_put_contents("/ca/ca.pem", file_get_contents($f) . "\n", FILE_APPEND) || exit(1); }']
  volumeMounts: [{name: ca, mountPath: /ca}, {name: ca-sources, mountPath: /ca-sources, readOnly: true}]
  resources: {requests: {cpu: 10m, memory: 32Mi}, limits: {memory: 128Mi}}
{{- end }}
{{- end -}}

{{- define "wordpress.initWait" -}}
- name: wait-for-setup
  {{- include "wordpress.container" . | nindent 2 }}
  command: [/usr/bin/php, /scripts/wait.php]
  env: {{- include "wordpress.env" . | nindent 4 }}
  volumeMounts: {{- include "wordpress.mounts" . | nindent 4 }}
  resources: {requests: {cpu: 10m, memory: 32Mi}, limits: {memory: 128Mi}}
{{- end -}}

{{/* MariaDB runs this at every start: an account that may read the server's numbers, but no content, and only from inside the pod. */}}
{{- define "wordpress.metricsSql" -}}
CREATE OR REPLACE USER 'exporter'@'127.0.0.1' IDENTIFIED BY '%s' WITH MAX_USER_CONNECTIONS 3;
GRANT PROCESS, REPLICATION CLIENT, SLAVE MONITOR ON *.* TO 'exporter'@'127.0.0.1';
{{ end -}}

{{/* No chart version in these labels: it would restart pods for nothing. */}}
{{- define "wordpress.podLabels" -}}
{{ include "common.labels.selector" . }}
wordpress-data: "true"
{{- with .context.Values.commonLabels }}
{{ toYaml . }}
{{- end }}
{{- end -}}
