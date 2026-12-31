{{- define "ghost.secret" -}}{{ default (printf "%s-admin" (include "common.names.fullname" .)) .Values.ghost.admin.existingSecret }}{{- end -}}
{{- define "ghost.dbSecret" -}}
{{- if eq .Values.database.mode "external" -}}{{ .Values.database.external.existingSecret }}{{- else -}}{{ default (printf "%s-db" (include "common.names.fullname" .)) .Values.database.existingSecret }}{{- end -}}
{{- end -}}
{{- define "ghost.dbHost" -}}{{ if eq .Values.database.mode "external" }}{{ .Values.database.external.host }}{{ else }}{{ include "common.names.fullname" . }}-db{{ end }}{{- end -}}
{{- define "ghost.dbTls" -}}{{ if eq .Values.database.mode "bundled" }}own{{ else if .Values.database.external.tls }}public{{ end }}{{- end -}}
{{- define "ghost.dbTlsSecret" -}}{{ default (printf "%s-db-tls" (include "common.names.fullname" .)) .Values.database.tls.existingSecret }}{{- end -}}
{{- define "ghost.dbPort" -}}{{ if eq .Values.database.mode "external" }}{{ int .Values.database.external.port }}{{ else }}3306{{ end }}{{- end -}}
{{- define "ghost.contentClaim" -}}{{ default (printf "%s-content" (include "common.names.fullname" .)) .Values.persistence.content.existingClaim }}{{- end -}}
{{- define "ghost.cronName" -}}{{ include "common.names.fullname" . | trunc 44 | trimSuffix "-" }}{{- end -}}
{{- define "ghost.url" -}}
{{- if .Values.exposure.host -}}{{ ternary "https" "http" .Values.exposure.tls.enabled }}://{{ .Values.exposure.host }}{{- else -}}http://{{ include "common.names.fullname" . }}:8080{{- end -}}
{{- end -}}

{{- define "ghost.validate" -}}
{{- $v := .Values -}}
{{- if and (ne $v.exposure.type "none") (not $v.exposure.host) -}}{{ fail "exposure.host is required: the public name of the site (or set exposure.type=none)" }}{{- end -}}
{{- if not $v.ghost.admin.email -}}{{ fail "ghost.admin.email is required: the owner of the site signs in with it" }}{{- end -}}
{{- if and (eq $v.ghost.registration "all") (not $v.ghost.smtp.enabled) -}}{{ fail "ghost.registration=all needs ghost.smtp.enabled=true: Ghost sends new members a link by e-mail" }}{{- end -}}
{{- if and (eq (toString $v.ghost.deviceVerification) "true") (not $v.ghost.smtp.enabled) -}}{{ fail "ghost.deviceVerification=true needs ghost.smtp.enabled=true: without the code from the e-mail nobody could sign in" }}{{- end -}}
{{- if $v.ghost.smtp.enabled -}}
{{- include "common.validate.required" (dict "value" $v.ghost.smtp.host "name" "ghost.smtp.host" "hint" "address of your mail server") -}}
{{- if and $v.ghost.smtp.username (not $v.ghost.smtp.existingSecret) -}}{{ fail "ghost.smtp.existingSecret is required with ghost.smtp.username: a Secret with the key smtp-password" }}{{- end -}}
{{- end -}}
{{- if eq $v.database.mode "external" -}}
{{- include "common.validate.required" (dict "value" $v.database.external.host "name" "database.external.host" "hint" "address of your MySQL 8 server") -}}
{{- include "common.validate.required" (dict "value" $v.database.external.existingSecret "name" "database.external.existingSecret" "hint" "a Secret with the key db-password") -}}
{{- end -}}
{{- if $v.objectStorage.enabled -}}
{{- if not $v.backup.enabled -}}{{ fail "objectStorage is for the backups: it needs backup.enabled=true" }}{{- end -}}
{{- include "common.validate.required" (dict "value" $v.objectStorage.bucket "name" "objectStorage.bucket" "hint" "the name of the bucket") -}}
{{- include "common.validate.required" (dict "value" $v.objectStorage.existingSecret "name" "objectStorage.existingSecret" "hint" "a Secret with the access key and the secret key") -}}
{{- end -}}
{{- if and (or $v.monitoring.serviceMonitor.enabled $v.monitoring.dashboards.enabled) (not $v.monitoring.exporter.enabled) -}}{{ fail "monitoring.serviceMonitor and monitoring.dashboards need monitoring.exporter.enabled=true" }}{{- end -}}
{{- $own := dict "url" "exposure.host" "database" "database" "server" "nothing: the chart needs it" "mail" "ghost.smtp" "paths" "nothing: the chart needs it" "privacy" "ghost.updateCheck, ghost.gravatar and ghost.indexNow" "logging" "nothing: the log goes to the pod's log" -}}
{{- range $k, $_ := $v.ghost.config -}}{{- if hasKey $own $k -}}{{ fail (printf "ghost.config.%s: set this with %s" $k (get $own $k)) }}{{- end -}}{{- end -}}
{{- end -}}

{{/* Ghost's settings file, without passwords: Ghost reads those from the files of the Secrets. */}}
{{- define "ghost.config" -}}
{{- $v := .Values -}}{{- $g := $v.ghost -}}{{- $m := $g.smtp -}}
{{- $db := dict "host" (include "ghost.dbHost" .) "port" (int (include "ghost.dbPort" .)) "user" $v.database.user "database" $v.database.name "charset" "utf8mb4" -}}
{{- if include "ghost.dbTls" . }}{{ $_ := set $db "ssl" (dict "rejectUnauthorized" true "verifyIdentity" true "minVersion" "TLSv1.2") }}{{ end -}}
{{- $mail := dict "transport" "SMTP" "from" (default $g.admin.email $m.from) "options" (dict "host" "127.0.0.1" "port" 9) -}}
{{- if $m.enabled -}}
{{- $o := dict "host" $m.host "port" (int $m.port) "secure" (eq $m.security "ssl") -}}
{{- if eq $m.security "starttls" }}{{ $_ := set $o "requireTLS" true }}{{ end -}}{{- if eq $m.security "none" }}{{ $_ := set $o "ignoreTLS" true }}{{ end -}}
{{- if $m.username }}{{ $_ := set $o "auth" (dict "user" $m.username) }}{{ end -}}
{{- $_ := set $mail "options" $o -}}
{{- end -}}
{{- $verify := ternary $m.enabled (eq (toString $g.deviceVerification) "true") (eq (toString $g.deviceVerification) "auto") -}}
{{- $c := dict
  "url" (include "ghost.url" .)
  "server" (dict "host" "127.0.0.1" "port" 2368 "shutdownTimeout" 25000)
  "database" (dict "client" "mysql" "connection" $db "pool" (dict "min" 2 "max" (index (dict "small" 10 "medium" 20 "large" 40) $v.size)))
  "mail" $mail
  "privacy" (dict "useUpdateCheck" $g.updateCheck "useGravatar" $g.gravatar "useIndexNow" $g.indexNow)
  "security" (dict "staffDeviceVerification" $verify)
  "sendWelcomeEmail" false
  "logging" (dict "level" "info" "transports" (list "stdout"))
  "paths" (dict "contentPath" "/var/lib/ghost/content") -}}
{{- mustMergeOverwrite $c (deepCopy $g.config) | toPrettyJson -}}
{{- end -}}

{{/* What the setup job makes at the first installation. */}}
{{- define "ghost.firstTime" -}}
{{- $g := .Values.ghost -}}
{{- dict "title" (default .Release.Name $g.title) "name" $g.admin.name "email" $g.admin.email "demo" .Values.demo.enabled
  "settings" (dict "description" $g.description "locale" $g.language "timezone" $g.timezone "members_signup_access" $g.registration "social_web" $g.socialWeb "explore_ping" false "explore_ping_growth" false) | toPrettyJson -}}
{{- end -}}

{{- define "ghost.container" -}}
image: {{ include "common.images.image" (dict "image" .Values.image "context" $) }}
imagePullPolicy: {{ .Values.image.pullPolicy }}
{{ include "common.security.container" . }}
{{- end -}}

{{- define "ghost.env" -}}
- {name: url, value: {{ include "ghost.url" . | quote }}}
- {name: server__host, value: 127.0.0.1}      # only nginx, in the same pod, talks to Ghost
- {name: privacy__useUpdateCheck, value: {{ .Values.ghost.updateCheck | quote }}}
- {name: database__connection__password_FILE, value: /secrets/db-password}
{{- if eq (include "ghost.dbTls" .) "own" }}
- {name: database__connection__ssl__ca_FILE, value: /secrets/db-ca.crt}
{{- end }}
{{- if and .Values.ghost.smtp.enabled .Values.ghost.smtp.username }}
- {name: mail__options__auth__pass_FILE, value: /secrets/smtp-password}
{{- end }}
- {name: LOCAL_SCRIPTS, value: {{ .Values.ghost.localScripts | quote }}}
{{- if .Values.trustedCA.existingConfigMap }}
- {name: NODE_EXTRA_CA_CERTS, value: /ca/all.pem}
{{- end }}
{{- end -}}
{{- define "ghost.envFrom" -}}{{ with .Values.ghost.envFrom }}envFrom: {{- toYaml . | nindent 2 }}{{ end }}{{- end -}}

{{- define "ghost.mounts" -}}
- {name: tmp, mountPath: /tmp}
- {name: settings, mountPath: /opt/ghost/config.production.json, subPath: config.production.json, readOnly: true}
- {name: settings, mountPath: /chart, readOnly: true}
- {name: scripts, mountPath: /scripts, readOnly: true}
- {name: secrets, mountPath: /secrets, readOnly: true}
{{- if .Values.trustedCA.existingConfigMap }}
- {name: ca, mountPath: /ca, readOnly: true}
{{- end }}
{{- end -}}

{{/* Usage: include "ghost.volumes" (dict "context" $ "admin" true) */}}
{{- define "ghost.volumes" -}}
{{- $c := .context -}}{{- $full := include "common.names.fullname" $c -}}
- {name: tmp, emptyDir: {}}
- {name: settings, configMap: {name: {{ $full }}}}
- {name: scripts, configMap: {name: {{ $full }}-scripts}}
- name: secrets
  projected:
    defaultMode: 0440
    sources:
      - secret: {name: {{ include "ghost.dbSecret" $c }}, items: [{key: db-password, path: db-password}]}
      {{- if eq (include "ghost.dbTls" $c) "own" }}
      - secret: {name: {{ include "ghost.dbTlsSecret" $c }}, items: [{key: ca.crt, path: db-ca.crt}]}
      {{- end }}
      {{- if and $c.Values.ghost.smtp.enabled $c.Values.ghost.smtp.username }}
      - secret: {name: {{ $c.Values.ghost.smtp.existingSecret }}, items: [{key: smtp-password, path: smtp-password}]}
      {{- end }}
      {{- if .admin }}
      - secret: {name: {{ include "ghost.secret" $c }}, items: [{key: admin-password, path: admin-password}]}
      {{- end }}
{{- with $c.Values.trustedCA.existingConfigMap }}
- {name: ca, emptyDir: {}}
- {name: ca-own, configMap: {name: {{ . }}}}
{{- end }}
{{- end -}}

{{/* Your authorities, joined in one file that Node.js reads. */}}
{{- define "ghost.caStep" -}}
{{- if .Values.trustedCA.existingConfigMap }}
- name: authorities
  {{- include "ghost.container" . | nindent 2 }}
  command: [node, /scripts/authorities.js]
  resources: {requests: {cpu: 10m, memory: 48Mi}, limits: {memory: 128Mi}}
  volumeMounts: [{name: ca, mountPath: /ca}, {name: ca-own, mountPath: /ca-own, readOnly: true}, {name: scripts, mountPath: /scripts, readOnly: true}]
{{- end }}
{{- end -}}

{{/* Settings of every pod of this chart. */}}
{{- define "ghost.pod" -}}
serviceAccountName: {{ include "common.names.serviceAccount" . }}
automountServiceAccountToken: false
enableServiceLinks: false
{{- with include "common.images.pullSecrets" . }}
{{ trim . }}
{{- end }}
{{ include "common.security.pod" . }}
{{- with .Values.nodeSelector }}
nodeSelector: {{- toYaml . | nindent 2 }}
{{- end }}
{{- with .Values.tolerations }}
tolerations: {{- toYaml . | nindent 2 }}
{{- end }}
{{- end -}}

{{/* The account of the exporter. It can sign in from inside the database's own pod only. */}}
{{- define "ghost.metricsSql" -}}
CREATE USER IF NOT EXISTS 'exporter'@'127.0.0.1' IDENTIFIED BY '%[1]s' WITH MAX_USER_CONNECTIONS 3;
ALTER USER 'exporter'@'127.0.0.1' IDENTIFIED BY '%[1]s';
GRANT PROCESS, REPLICATION CLIENT, SELECT ON *.* TO 'exporter'@'127.0.0.1';
{{ end -}}

{{- define "ghost.resources" -}}
{{- $p := get (dict "small" (list "100m" "384Mi" "1Gi") "medium" (list "500m" "768Mi" "2Gi") "large" (list "1" "1536Mi" "4Gi")) .Values.size -}}
{{- if .Values.resources }}{{ toYaml .Values.resources }}{{ else -}}
requests: {cpu: {{ index $p 0 | quote }}, memory: {{ index $p 1 }}}
limits: {memory: {{ index $p 2 }}}
{{- end }}
{{- end -}}

{{/* Usage: include "ghost.copyStep" (dict "context" $ "what" "dump") */}}
{{- define "ghost.copyStep" -}}
{{- $c := .context -}}{{- $v := $c.Values -}}
- name: {{ .what }}
  image: {{ include "common.images.image" (dict "image" $v.database.image "context" $c) }}
  imagePullPolicy: {{ $v.database.image.pullPolicy }}
  {{- include "common.security.container" $c | nindent 2 }}
  command: [bash, /scripts/backup.sh, {{ .what }}]
  env:
    - {name: DB_HOST, value: {{ include "ghost.dbHost" $c | quote }}}
    - {name: DB_PORT, value: {{ include "ghost.dbPort" $c | quote }}}
    - {name: DB_NAME, value: {{ $v.database.name | quote }}}
    - {name: DB_USER, value: {{ $v.database.user | quote }}}
    - {name: DB_TLS, value: {{ include "ghost.dbTls" $c | quote }}}
    - {name: WEB, value: {{ include "common.names.fullname" $c | quote }}}
    - {name: KEEP, value: {{ int $v.backup.keep | quote }}}
    - {name: RESTORE, value: {{ $v.backup.restore | quote }}}
  resources: {requests: {cpu: 50m, memory: 64Mi}, limits: {memory: 512Mi}}
  volumeMounts:
    - {name: tmp, mountPath: /tmp}
    - {name: scripts, mountPath: /scripts, readOnly: true}
    - {name: secrets, mountPath: /secrets, readOnly: true}
    - {name: backup, mountPath: /backup}
    - {name: content, mountPath: /var/lib/ghost, readOnly: {{ eq .what "dump" }}}
    {{- if $v.trustedCA.existingConfigMap }}
    - {name: ca, mountPath: /ca, readOnly: true}
    {{- end }}
{{- end -}}

{{/* Usage: include "ghost.bucketStep" (dict "context" $ "what" "put") */}}
{{- define "ghost.bucketStep" -}}
{{- $c := .context -}}{{- $v := $c.Values -}}{{- $o := $v.objectStorage -}}
- name: bucket
  {{- include "ghost.container" $c | nindent 2 }}
  command: [node, /scripts/bucket.js, {{ .what }}]
  env:
    - {name: S3_ENDPOINT, value: {{ $o.endpoint | quote }}}
    - {name: S3_REGION, value: {{ $o.region | quote }}}
    - {name: S3_BUCKET, value: {{ $o.bucket | quote }}}
    - {name: S3_PREFIX, value: {{ default (printf "%s/%s" $c.Release.Namespace (include "common.names.fullname" $c)) $o.prefix | quote }}}
    - {name: KEEP, value: {{ int $v.backup.keep | quote }}}
    - {name: RESTORE, value: {{ $v.backup.restore | quote }}}
    - {name: AWS_ACCESS_KEY_ID, valueFrom: {secretKeyRef: {name: {{ $o.existingSecret }}, key: {{ $o.accessKeyKey }}}}}
    - {name: AWS_SECRET_ACCESS_KEY, valueFrom: {secretKeyRef: {name: {{ $o.existingSecret }}, key: {{ $o.secretKeyKey }}}}}
    {{- if $v.trustedCA.existingConfigMap }}
    - {name: NODE_EXTRA_CA_CERTS, value: /ca/all.pem}
    {{- end }}
  resources: {requests: {cpu: 50m, memory: 128Mi}, limits: {memory: 512Mi}}
  volumeMounts:
    {{- include "ghost.mounts" $c | nindent 4 }}
    - {name: backup, mountPath: /backup}
{{- end -}}
