{{- define "vw.secret" -}}{{ default (include "common.names.fullname" .) .Values.vaultwarden.existingSecret }}{{- end -}}
{{- define "vw.dbSecret" -}}{{ ternary .Values.database.external.existingSecret (printf "%s-db" (include "common.names.fullname" .)) (eq .Values.database.mode "external") }}{{- end -}}
{{- define "vw.service" -}}http://{{ include "common.names.fullname" . }}:8080{{- end -}}
{{- define "vw.prepare" -}}{{ if or .Values.vaultwarden.admin.enabled .Values.trustedCA.existingConfigMap }}true{{ end }}{{- end -}}
{{- define "vw.cronName" -}}{{ include "common.names.fullname" . | trunc 43 | trimSuffix "-" }}{{- end -}}

{{- define "vw.validate" -}}
{{- $v := .Values -}}{{- $a := $v.vaultwarden -}}{{- $full := include "common.names.fullname" . -}}
{{- include "common.validate.required" (dict "value" $v.exposure.host "name" "exposure.host" "hint" "the public name, also with exposure.type=none: the apps, the links in e-mails and passkeys are tied to it") -}}
{{- if $a.smtp.enabled -}}
{{- include "common.validate.required" (dict "value" $a.smtp.host "name" "vaultwarden.smtp.host" "hint" "address of your mail server") -}}
{{- include "common.validate.required" (dict "value" $a.smtp.from "name" "vaultwarden.smtp.from" "hint" "the sender's address") -}}
{{- if and $a.smtp.username (not $a.smtp.existingSecret) -}}{{ fail "vaultwarden.smtp.existingSecret is required with a username: a Secret with the key smtp-password" }}{{- end -}}
{{- if and $a.smtp.username (eq $a.smtp.security "none") -}}{{ fail "vaultwarden.smtp.security=none would send the mail password readable through the network" }}{{- end -}}
{{- else -}}
{{- if $a.registrationDomains -}}{{ fail "vaultwarden.registrationDomains needs vaultwarden.smtp: without a confirmation by mail everybody could claim to have such an address" }}{{- end -}}
{{- if $a.passwordHints -}}{{ fail "vaultwarden.passwordHints needs vaultwarden.smtp: the hint is sent by mail" }}{{- end -}}
{{- end -}}
{{- if and $a.registration $a.registrationDomains -}}{{ fail "vaultwarden.registration opens the page to everybody and registrationDomains to a few: set one of them" }}{{- end -}}
{{- if and $a.invite (not $a.admin.enabled) -}}{{ fail "vaultwarden.invite needs vaultwarden.admin.enabled: the invitations go through the administration page" }}{{- end -}}
{{- if $v.demo.enabled -}}
{{- if not $a.admin.enabled -}}{{ fail "demo.enabled needs vaultwarden.admin.enabled: the example person is invited through the administration page" }}{{- end -}}
{{- if $a.smtp.enabled -}}{{ fail "demo.enabled and vaultwarden.smtp.enabled do not go together: with mail, an invitation must be answered from the mailbox, and demo@example.com has none" }}{{- end -}}
{{- if $v.auth.oidc.only -}}{{ fail "demo.enabled and auth.oidc.only do not go together: the example person is not in your company" }}{{- end -}}
{{- if ne (lower (toString $a.organizations)) "all" -}}{{ fail "demo.enabled needs vaultwarden.organizations=all: the example person makes an organisation" }}{{- end -}}
{{- end -}}
{{- if and $a.push.enabled (not $a.push.existingSecret) -}}{{ fail "vaultwarden.push.existingSecret is required: a Secret with the keys push-id and push-key from https://bitwarden.com/host" }}{{- end -}}
{{- if $v.auth.oidc.enabled -}}
{{- include "common.validate.required" (dict "value" $v.auth.oidc.issuer "name" "auth.oidc.issuer" "hint" "address of your sign-in service") -}}
{{- include "common.validate.required" (dict "value" $v.auth.oidc.existingSecret "name" "auth.oidc.existingSecret" "hint" "a Secret with the key oidc-client-secret") -}}
{{- else if $v.auth.oidc.only -}}{{ fail "auth.oidc.only needs auth.oidc.enabled" }}
{{- end -}}
{{- $db := printf "%s-db" $full -}}
{{- if eq $v.database.mode "external" -}}
{{- include "common.validate.required" (dict "value" $v.database.external.host "name" "database.external.host" "hint" "address of your PostgreSQL server") -}}
{{- include "common.validate.required" (dict "value" $v.database.external.existingSecret "name" "database.external.existingSecret" "hint" "a Secret with the key db-password") -}}
{{- if lookup "apps/v1" "StatefulSet" .Release.Namespace $db -}}{{ fail (printf "the safes of your people are in the chart's own database, and database.mode=external would leave them behind. Copy them first (README, Move to another database), then: kubectl delete statefulset %s" $db) }}{{- end -}}
{{- end -}}
{{- if and $v.backup.enabled (not $v.persistence.backup.enabled) (not $v.objectStorage.enabled) -}}{{ fail "backup.enabled needs a place that stays: persistence.backup.enabled or objectStorage.enabled" }}{{- end -}}
{{- if $v.objectStorage.enabled -}}
{{- if not $v.backup.enabled -}}{{ fail "objectStorage is for the backups: set backup.enabled too" }}{{- end -}}
{{- include "common.validate.required" (dict "value" $v.objectStorage.bucket "name" "objectStorage.bucket" "hint" "the bucket for the backups") -}}
{{- include "common.validate.required" (dict "value" $v.objectStorage.existingSecret "name" "objectStorage.existingSecret" "hint" "a Secret with the two keys of the bucket") -}}
{{- end -}}
{{- $own := dict "DOMAIN" "exposure.host" "ADMIN_TOKEN" "vaultwarden.admin" "DISABLE_ADMIN_TOKEN" "vaultwarden.admin" "DATABASE_URL" "database" "SIGNUPS_ALLOWED" "vaultwarden.registration" "SIGNUPS_VERIFY" "vaultwarden.registrationDomains" "SIGNUPS_DOMAINS_WHITELIST" "vaultwarden.registrationDomains" "INVITATIONS_ALLOWED" "vaultwarden.invitations" "ORG_CREATION_USERS" "vaultwarden.organizations" "LOG_LEVEL" "vaultwarden.logLevel" "DISABLE_ICON_DOWNLOAD" "vaultwarden.icons" "PASSWORD_HINTS_ALLOWED" "vaultwarden.passwordHints" "SHOW_PASSWORD_HINT" "vaultwarden.passwordHints" "ORG_EVENTS_ENABLED" "vaultwarden.audit" "EVENTS_DAYS_RETAIN" "vaultwarden.audit" -}}
{{- range $k, $_ := $a.config -}}
{{- if hasKey $own $k -}}{{ fail (printf "vaultwarden.config.%s: use the option %s" $k (index $own $k)) }}{{- end -}}
{{- if regexMatch "^(SMTP_|SSO_|PUSH_|PG|ROCKET_|DATA_FOLDER|CONFIG_FILE|ENV_FILE|TMP_FOLDER|WEB_VAULT_FOLDER|RSA_KEY|SSL_CERT)" $k -}}{{ fail (printf "vaultwarden.config.%s is set by the chart: use its own option if there is one" $k) }}{{- end -}}
{{- end -}}
{{- end -}}

{{/* Settings of every pod of this chart, except the database. */}}
{{- define "vw.pod" -}}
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

{{- define "vw.tools" -}}
image: {{ include "common.images.image" (dict "image" .Values.tools.image "context" $) }}
imagePullPolicy: {{ .Values.tools.image.pullPolicy }}
{{ include "common.security.container" . }}
resources:
  requests: {cpu: 10m, memory: 48Mi}
  limits: {memory: 256Mi}
{{- end -}}

{{- define "vw.toolsEnv" -}}
- {name: PYTHONDONTWRITEBYTECODE, value: "1"}
- {name: PYTHONUNBUFFERED, value: "1"}
- {name: SERVER, value: {{ include "vw.service" . | quote }}}
{{- end -}}

{{/* How PostgreSQL is reached; Vaultwarden, pg_dump and psql all read these names. */}}
{{- define "vw.dbEnv" -}}
{{- $d := .Values.database -}}{{- $ext := eq $d.mode "external" -}}{{- $e := $d.external -}}
- {name: PGHOST, value: {{ ternary $e.host (printf "%s-db" (include "common.names.fullname" .)) $ext | quote }}}
- {name: PGPORT, value: {{ ternary (int $e.port) 5432 $ext | quote }}}
- {name: PGDATABASE, value: {{ $d.name | quote }}}
- {name: PGUSER, value: {{ $d.user | quote }}}
- {name: PGPASSWORD, valueFrom: {secretKeyRef: {name: {{ include "vw.dbSecret" . }}, key: db-password}}}
- {name: PGSSLMODE, value: {{ ternary $e.sslMode "disable" $ext }}}
{{- if and $ext (eq $e.sslMode "verify-full") }}
- {name: PGSSLROOTCERT, value: {{ ternary "/prepared/ca.pem" "/etc/pki/ca-trust/extracted/pem/tls-ca-bundle.pem" (ne .Values.trustedCA.existingConfigMap "") }}}
{{- end }}
{{- end -}}

{{/* The step before Vaultwarden, the backup and the restore: certificate authorities, and for Vaultwarden the hash of the admin token. */}}
{{- define "vw.prepareStep" -}}
- name: prepare
  {{- include "vw.tools" . | nindent 2 }}
  command: [python3, /scripts/prepare.py]
  env: {{- include "vw.toolsEnv" . | nindent 4 }}
  volumeMounts:
    - {name: scripts, mountPath: /scripts, readOnly: true}
    - {name: prepared, mountPath: /prepared}
    {{- if and .Values.vaultwarden.admin.enabled .admin }}
    - {name: admin, mountPath: /secrets, readOnly: true}
    {{- end }}
    {{- if .Values.trustedCA.existingConfigMap }}
    - {name: company-ca, mountPath: /company-ca, readOnly: true}
    {{- end }}
{{- end -}}

{{/* Vaultwarden's settings by their own names. */}}
{{- define "vw.env" -}}
{{- $v := .Values -}}{{- $a := $v.vaultwarden -}}{{- $o := $v.auth.oidc -}}
{{ include "vw.dbEnv" . }}
{{- if $a.admin.enabled }}
- {name: ADMIN_TOKEN_FILE, value: /prepared/admin-token}
{{- end }}
{{- if and $a.smtp.enabled $a.smtp.username }}
- {name: SMTP_PASSWORD, valueFrom: {secretKeyRef: {name: {{ $a.smtp.existingSecret }}, key: smtp-password}}}
{{- end }}
{{- if $o.enabled }}
- {name: SSO_CLIENT_SECRET, valueFrom: {secretKeyRef: {name: {{ $o.existingSecret }}, key: oidc-client-secret}}}
{{- end }}
{{- if $a.push.enabled }}
- {name: PUSH_INSTALLATION_ID, valueFrom: {secretKeyRef: {name: {{ $a.push.existingSecret }}, key: push-id}}}
- {name: PUSH_INSTALLATION_KEY, valueFrom: {secretKeyRef: {name: {{ $a.push.existingSecret }}, key: push-key}}}
{{- end }}
{{- /* The settings come from here only: what somebody changes on the page /admin is not written down. */}}
{{- $e := dict "DOMAIN" (printf "https://%s" $v.exposure.host) "DATABASE_URL" "postgresql://" "DB_CONNECTION_RETRIES" 0 "CONFIG_FILE" "/settings-come-from-the-chart/config.json"
  "SIGNUPS_ALLOWED" $a.registration "SIGNUPS_VERIFY" $a.smtp.enabled "SIGNUPS_DOMAINS_WHITELIST" (join "," $a.registrationDomains) "INVITATIONS_ALLOWED" $a.invitations "ORG_CREATION_USERS" $a.organizations
  "ADMIN_SESSION_LIFETIME" (int $a.admin.sessionMinutes) "ORG_EVENTS_ENABLED" $a.audit.enabled "DISABLE_ICON_DOWNLOAD" (not $a.icons) "PASSWORD_HINTS_ALLOWED" $a.passwordHints "SHOW_PASSWORD_HINT" false
  "IP_HEADER" "X-Forwarded-For" "LOG_LEVEL" $a.logLevel "EXTENDED_LOGGING" true "PUSH_ENABLED" $a.push.enabled "SSO_ENABLED" $o.enabled -}}
{{- if $a.audit.enabled }}{{ $_ := set $e "EVENTS_DAYS_RETAIN" (int $a.audit.keepDays) }}{{ end -}}
{{- if and $a.push.enabled (eq $a.push.region "eu") }}{{ $e = merge $e (dict "PUSH_RELAY_URI" "https://api.bitwarden.eu" "PUSH_IDENTITY_URI" "https://identity.bitwarden.eu") }}{{ end -}}
{{- if $a.smtp.enabled }}{{ $e = merge $e (dict "SMTP_HOST" $a.smtp.host "SMTP_PORT" (int $a.smtp.port) "SMTP_SECURITY" (get (dict "starttls" "starttls" "tls" "force_tls" "none" "off") $a.smtp.security) "SMTP_USERNAME" $a.smtp.username "SMTP_FROM" $a.smtp.from "SMTP_FROM_NAME" $a.smtp.fromName) }}{{ end -}}
{{- if $o.enabled }}{{ $e = merge $e (dict "SSO_AUTHORITY" $o.issuer "SSO_CLIENT_ID" $o.clientId "SSO_SCOPES" (join " " $o.scopes) "SSO_ONLY" $o.only "SSO_SIGNUPS_ALLOWED" $o.registration "SSO_ALLOW_UNKNOWN_EMAIL_VERIFICATION" $o.allowUnverifiedEmail) }}{{ end -}}
{{- if $v.trustedCA.existingConfigMap }}{{ $_ := set $e "SSL_CERT_FILE" "/prepared/ca.pem" }}{{ end -}}
{{- $e = mergeOverwrite $e (deepCopy $a.config) -}}
{{- range $k := keys $e | sortAlpha }}{{ $x := index $e $k }}{{ if not (kindIs "string" $x) }}{{ $x = toJson $x }}{{ end }}{{ if ne $x "" }}
- {name: {{ $k }}, value: {{ $x | quote }}}
{{- end }}{{ end }}
{{- end -}}

{{- define "vw.resources" -}}
{{- if .Values.resources -}}
{{- toYaml .Values.resources -}}
{{- else -}}
{{- $p := index (dict "small" (list "50m" "96Mi" "512Mi") "medium" (list "250m" "256Mi" "1Gi") "large" (list "1" "512Mi" "2Gi")) .Values.size -}}
requests: {cpu: {{ index $p 0 | quote }}, memory: {{ index $p 1 }}}
limits: {memory: {{ index $p 2 }}}
{{- end -}}
{{- end -}}

{{- define "vw.backupEnv" -}}
{{- $o := .Values.objectStorage -}}
{{ include "vw.toolsEnv" . }}
- {name: NAME, value: {{ include "common.names.fullname" . }}}
- {name: APP, value: "Vaultwarden {{ .Chart.AppVersion }}"}
- {name: KEEP, value: {{ .Values.backup.keep | quote }}}
- {name: VOLUME, value: {{ .Values.persistence.backup.enabled | quote }}}
- {name: RESTORE, value: {{ .Values.backup.restore | quote }}}
{{- if .Values.trustedCA.existingConfigMap }}
- {name: SSL_CERT_FILE, value: /prepared/ca.pem}
{{- end }}
{{- if $o.enabled }}
- {name: S3_ENDPOINT, value: {{ $o.endpoint | quote }}}
- {name: S3_REGION, value: {{ $o.region | quote }}}
- {name: S3_BUCKET, value: {{ $o.bucket | quote }}}
- {name: S3_PREFIX, value: {{ default (printf "%s/%s" .Release.Namespace (include "common.names.fullname" .)) $o.prefix | quote }}}
- {name: S3_ID, valueFrom: {secretKeyRef: {name: {{ $o.existingSecret }}, key: {{ $o.accessKeyKey }}}}}
- {name: S3_KEY, valueFrom: {secretKeyRef: {name: {{ $o.existingSecret }}, key: {{ $o.secretKeyKey }}}}}
{{- end }}
{{- end -}}

{{/* The passwords that the setup and helm test need, from the Secrets they are in. */}}
{{- define "vw.people" -}}
{{- if .Values.vaultwarden.admin.enabled }}
- secret: {name: {{ include "vw.secret" . }}, items: [{key: admin-token, path: admin-token}]}
{{- end }}
{{- if .Values.demo.enabled }}
- secret: {name: {{ include "common.names.fullname" . }}, items: [{key: demo-password, path: demo-password}]}
{{- end }}
{{- end -}}

{{- define "vw.setupPod" -}}
restartPolicy: OnFailure
{{ include "vw.pod" . }}
containers:
  - name: setup
    {{- include "vw.tools" . | nindent 4 }}
    command: [python3, /scripts/setup.py]
    env:
      {{- include "vw.toolsEnv" . | nindent 6 }}
      - {name: DEMO, value: {{ .Values.demo.enabled | quote }}}
      - {name: INVITE, value: {{ .Values.vaultwarden.invite | toJson | quote }}}
    volumeMounts:
      - {name: scripts, mountPath: /scripts, readOnly: true}
      - {name: secrets, mountPath: /secrets, readOnly: true}
volumes:
  - {name: scripts, configMap: {name: {{ include "common.names.fullname" . }}-scripts}}
  - name: secrets
    projected:
      sources: {{- include "vw.people" . | nindent 8 }}
{{- end }}
