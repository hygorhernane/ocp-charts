{{- define "metabase.secret" -}}{{ default (include "common.names.fullname" .) .Values.metabase.existingSecret }}{{- end -}}
{{- define "metabase.dbSecret" -}}{{ ternary .Values.database.external.existingSecret (printf "%s-db" (include "common.names.fullname" .)) (eq .Values.database.mode "external") }}{{- end -}}
{{- define "metabase.url" -}}
{{- if .Values.exposure.host -}}{{ ternary "https" "http" .Values.exposure.tls.enabled }}://{{ .Values.exposure.host }}
{{- else -}}http://{{ include "common.names.fullname" . }}:3000{{- end -}}
{{- end -}}

{{- define "metabase.validate" -}}
{{- $v := .Values -}}
{{- if and (ne $v.exposure.type "none") (not $v.exposure.host) -}}{{ fail "exposure.host is required: Metabase puts it into e-mails and links (or set exposure.type=none)" }}{{- end -}}
{{- include "common.validate.required" (dict "value" $v.metabase.admin.email "name" "metabase.admin.email" "hint" "mail address of the administrator, who signs in with it") -}}
{{- if eq $v.database.mode "external" -}}
{{- include "common.validate.required" (dict "value" $v.database.external.host "name" "database.external.host" "hint" "address of your PostgreSQL server") -}}
{{- include "common.validate.required" (dict "value" $v.database.external.existingSecret "name" "database.external.existingSecret" "hint" "a Secret with the key db-password") -}}
{{- end -}}
{{- if eq $v.auth.type "ldap" -}}
{{- include "common.validate.required" (dict "value" $v.auth.ldap.host "name" "auth.ldap.host" "hint" "address of your directory") -}}
{{- include "common.validate.required" (dict "value" $v.auth.ldap.userBase "name" "auth.ldap.userBase" "hint" "where the people are, for example ou=people,dc=example,dc=com") -}}
{{- if and $v.auth.ldap.adminGroup (not $v.auth.ldap.groupBase) -}}{{ fail "auth.ldap.adminGroup needs auth.ldap.groupBase: where the groups are" }}{{- end -}}
{{- if and $v.auth.ldap.bindDn (not $v.auth.ldap.existingSecret) -}}{{ fail "auth.ldap.existingSecret is required with bindDn: a Secret with the key ldap-password" }}{{- end -}}
{{- end -}}
{{- if $v.metabase.smtp.enabled -}}
{{- include "common.validate.required" (dict "value" $v.metabase.smtp.host "name" "metabase.smtp.host" "hint" "address of your mail server") -}}
{{- include "common.validate.required" (dict "value" $v.metabase.smtp.from "name" "metabase.smtp.from" "hint" "the sender's address") -}}
{{- if and $v.metabase.smtp.username (not $v.metabase.smtp.existingSecret) -}}{{ fail "metabase.smtp.existingSecret is required with a username: a Secret with the key smtp-password" }}{{- end -}}
{{- end -}}
{{- if and (or $v.monitoring.serviceMonitor.enabled $v.monitoring.dashboards.enabled) (not $v.monitoring.metrics.enabled) -}}{{ fail "monitoring.serviceMonitor and monitoring.dashboards need monitoring.metrics.enabled=true" }}{{- end -}}
{{- $n := dict -}}{{- range $v.metabase.databases }}{{ if hasKey $n .name }}{{ fail (printf "metabase.databases: the name %q is there twice" .name) }}{{ end }}{{ $_ := set $n .name 1 }}{{ if hasKey .details "password" }}{{ fail (printf "metabase.databases, %q: no passwords in the values. Put it into a Secret with the key password and name it in existingSecret" .name) }}{{ end }}{{ end -}}
{{- end -}}

{{/* What the chart's program reads. */}}
{{- define "metabase.chart" -}}
{{- $m := .Values.metabase -}}
{{- dict "title" $m.title "language" $m.language "admin" $m.admin "databases" $m.databases "drivers" $m.drivers "demo" .Values.demo.enabled
  "doors" (dict "enable-public-sharing" $m.publicSharing "ai-features-enabled?" $m.ai "mcp-enabled?" $m.ai "check-for-updates" $m.updateCheck) | toPrettyJson -}}
{{- end -}}

{{/* Changes with the version and with everything the setup works with. The pods wait for the setup that has this mark. */}}
{{- define "metabase.setupId" -}}
{{- printf "%s|%s|%s|%s" (include "common.images.image" (dict "image" .Values.image "context" $)) (include "metabase.chart" .) (toJson .Values.database) (.Files.Get "files/scripts/Chart.java") | sha256sum | trunc 12 -}}
{{- end -}}

{{- define "metabase.caFile" -}}{{ ternary "/ca/ca.pem" "/etc/pki/ca-trust/extracted/pem/tls-ca-bundle.pem" (ne .Values.trustedCA.existingConfigMap "") }}{{- end -}}

{{/* Usage: include "metabase.container" (dict "context" $ "run" "setup"); without run: Metabase itself. */}}
{{- define "metabase.container" -}}
image: {{ include "common.images.image" (dict "image" .context.Values.image "context" .context) }}
imagePullPolicy: {{ .context.Values.image.pullPolicy }}
{{ include "common.security.container" .context }}
{{- if .run }}
command: [java, -Xmx320m, -XX:-UsePerfData, -XX:+UseSerialGC, -XX:TieredStopAtLevel=1, -cp, /opt/metabase/metabase.jar, /scripts/Chart.java, {{ .run }}]
{{- end }}
{{- end -}}

{{- define "metabase.dbEnv" -}}
{{- $d := .Values.database -}}{{- $ext := eq $d.mode "external" -}}{{- $e := $d.external -}}
{{- $u := ternary (printf "%s:%d" $e.host (int $e.port)) (printf "%s-db:5432" (include "common.names.fullname" .)) $ext -}}
- {name: MB_DB_CONNECTION_URI, value: "jdbc:postgresql://{{ $u }}/{{ $d.name | urlquery }}?ApplicationName=metabase{{ if $ext }}&sslmode={{ $e.sslMode }}{{ if hasPrefix "verify" $e.sslMode }}&sslrootcert={{ include "metabase.caFile" . }}{{ end }}{{ end }}"}
- {name: MB_DB_USER, value: {{ $d.user | quote }}}
- {name: MB_DB_PASS, valueFrom: {secretKeyRef: {name: {{ include "metabase.dbSecret" . }}, key: db-password}}}
- {name: SETUP_ID, value: {{ include "metabase.setupId" . | quote }}}
- {name: SITE_URL, value: {{ include "metabase.url" . | quote }}}
- {name: CA_FILE, value: {{ include "metabase.caFile" . }}}
{{- end -}}

{{/* All settings of Metabase. They win over its own pages, which show them as fixed. */}}
{{- define "metabase.env" -}}
{{- $v := .Values -}}{{- $m := $v.metabase -}}{{- $l := $v.auth.ldap -}}{{- $s := include "metabase.secret" . -}}
{{ include "metabase.dbEnv" . }}
- {name: MB_ENCRYPTION_SECRET_KEY, valueFrom: {secretKeyRef: {name: {{ $s }}, key: encryption-key}}}
- {name: MB_SESSION_SECRET_KEY, valueFrom: {secretKeyRef: {name: {{ $s }}, key: session-key}}}
{{- if and $m.smtp.enabled $m.smtp.existingSecret }}
- {name: MB_EMAIL_SMTP_PASSWORD, valueFrom: {secretKeyRef: {name: {{ $m.smtp.existingSecret }}, key: smtp-password}}}
{{- end }}
{{- if and (eq $v.auth.type "ldap") $l.existingSecret }}
- {name: MB_LDAP_PASSWORD, valueFrom: {secretKeyRef: {name: {{ $l.existingSecret }}, key: ldap-password}}}
{{- end }}
{{- $e := dict "SITE_URL" (include "metabase.url" .) "SITE_NAME" $m.title "SITE_LOCALE" $m.language "REPORT_TIMEZONE" $m.timezone "ADMIN_EMAIL" $m.admin.email "LOAD_SAMPLE_CONTENT" $v.demo.enabled "PLUGINS_DIR" "/plugins"
  "ANON_TRACKING_ENABLED" false "CHECK_FOR_UPDATES" $m.updateCheck "ENABLE_PUBLIC_SHARING" $m.publicSharing "AI_FEATURES_ENABLED" $m.ai "METABOT_ENABLED" $m.ai "EMBEDDED_METABOT_ENABLED" $m.ai "MCP_ENABLED" $m.ai
  "CUSTOM_GEOJSON_ENABLED" false "PASSWORD_LENGTH" 12 "PASSWORD_COMPLEXITY" "normal" "COLORIZE_LOGS" false "EMOJI_IN_LOGS" false -}}
{{- if $m.smtp.enabled }}{{ $e = merge $e (dict "EMAIL_SMTP_HOST" $m.smtp.host "EMAIL_SMTP_PORT" $m.smtp.port "EMAIL_SMTP_SECURITY" $m.smtp.security "EMAIL_SMTP_USERNAME" $m.smtp.username "EMAIL_FROM_ADDRESS" $m.smtp.from "EMAIL_FROM_NAME" $m.title) }}{{ end -}}
{{- if eq $v.auth.type "ldap" }}{{ $e = merge $e (dict "LDAP_ENABLED" true "LDAP_HOST" $l.host "LDAP_PORT" $l.port "LDAP_SECURITY" $l.security "LDAP_BIND_DN" $l.bindDn "LDAP_USER_BASE" $l.userBase "LDAP_USER_FILTER" $l.userFilter) -}}
{{- if $l.adminGroup }}{{ $e = merge $e (dict "LDAP_GROUP_SYNC" true "LDAP_GROUP_BASE" $l.groupBase "LDAP_GROUP_MAPPINGS" (dict $l.adminGroup (list 2) | toJson)) }}{{ end }}{{ end -}}
{{- if $v.monitoring.metrics.enabled }}{{ $_ := set $e "PROMETHEUS_SERVER_PORT" 9191 }}{{ end -}}
{{- range $k, $x := $m.settings }}{{ $_ := set $e ($k | trimSuffix "?" | replace "-" "_" | upper) $x }}{{ end -}}
{{- range $k := keys $e | sortAlpha }}{{ $x := index $e $k }}{{ if not (kindIs "string" $x) }}{{ $x = toJson $x }}{{ end }}{{ if ne $x "" }}
- {name: MB_{{ $k }}, value: {{ $x | quote }}}
{{- end }}{{ end }}
- name: JAVA_TOOL_OPTIONS
  {{- /* Java needs about 0.6 GB besides its heap. With resources of your own the image's rule counts: 75% of the limit. */}}
  value: "{{ if not $v.resources }}-Xmx{{ get (dict "small" "1300m" "medium" "3g" "large" "6500m") $v.size }} {{ end }}-Duser.timezone={{ $m.timezone }}{{ if $v.trustedCA.existingConfigMap }} -Djavax.net.ssl.trustStore=/ca/ca.p12 -Djavax.net.ssl.trustStoreType=PKCS12 -Djavax.net.ssl.trustStorePassword=changeit{{ end }}"
{{- end -}}

{{- define "metabase.mounts" -}}
- {name: tmp, mountPath: /tmp}
- {name: plugins, mountPath: /plugins}
- {name: scripts, mountPath: /scripts, readOnly: true}
- {name: config, mountPath: /config, readOnly: true}
{{- if .Values.trustedCA.existingConfigMap }}
- {name: ca, mountPath: /ca}
- {name: ca-sources, mountPath: /ca-sources, readOnly: true}
{{- end }}
{{- end -}}

{{- define "metabase.volumes" -}}
{{- $full := include "common.names.fullname" . -}}
- {name: tmp, emptyDir: {}}
- {name: plugins, emptyDir: {}}      # drivers and the example database, unpacked at every start
- {name: scripts, configMap: {name: {{ $full }}-scripts}}
- {name: config, configMap: {name: {{ $full }}}}
{{- with .Values.trustedCA.existingConfigMap }}
- {name: ca, emptyDir: {}}
- {name: ca-sources, configMap: {name: {{ . }}}}
{{- end }}
{{- end -}}

{{/* Settings of every pod that runs Metabase. */}}
{{- define "metabase.pod" -}}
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
{{- with .Values.affinity }}
affinity: {{- toYaml . | nindent 2 }}
{{- end }}
{{- end -}}

{{/* Small steps before Metabase starts. */}}
{{- define "metabase.steps" -}}
{{- $small := "resources: {requests: {cpu: 50m, memory: 256Mi}, limits: {memory: 640Mi}}" -}}
{{- if .Values.trustedCA.existingConfigMap }}
- name: authorities
  {{- include "metabase.container" (dict "context" $ "run" "authorities") | nindent 2 }}
  volumeMounts: {{- include "metabase.mounts" . | nindent 4 }}
  {{ $small }}
{{- end }}
{{- if .Values.metabase.drivers }}
- name: drivers
  {{- include "metabase.container" (dict "context" $ "run" "drivers") | nindent 2 }}
  volumeMounts: {{- include "metabase.mounts" . | nindent 4 }}
  {{ $small }}
{{- end }}
{{- end -}}

{{- define "metabase.resources" -}}
{{- $p := get (dict "small" (list "250m" "1Gi" "2Gi") "medium" (list "1" "3Gi" "4Gi") "large" (list "2" "6Gi" "8Gi")) .Values.size -}}
{{- if .Values.resources }}
{{- toYaml .Values.resources }}
{{- else -}}
requests: {cpu: {{ index $p 0 | quote }}, memory: {{ index $p 1 }}}
limits: {memory: {{ index $p 2 }}}
{{- end }}
{{- end -}}
