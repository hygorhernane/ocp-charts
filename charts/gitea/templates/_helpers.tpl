{{- define "gitea.secret" -}}{{ default (include "common.names.fullname" .) .Values.gitea.existingSecret }}{{- end -}}
{{- define "gitea.dbSecret" -}}{{ ternary .Values.database.external.existingSecret (include "gitea.secret" .) (eq .Values.database.mode "external") }}{{- end -}}
{{- define "gitea.cacheSecret" -}}{{ ternary .Values.cache.external.existingSecret (printf "%s-cache" (include "common.names.fullname" .)) (eq .Values.cache.mode "external") }}{{- end -}}
{{- define "gitea.replicas" -}}{{ ternary (int .Values.ha.replicas) 1 .Values.ha.enabled }}{{- end -}}
{{- define "gitea.url" -}}
{{- if .Values.exposure.host -}}{{ ternary "https" "http" .Values.exposure.tls.enabled }}://{{ .Values.exposure.host }}/
{{- else -}}http://{{ include "common.names.fullname" . }}:3000/{{- end -}}
{{- end -}}
{{- define "gitea.sshHost" -}}{{ default (default (include "common.names.fullname" .) .Values.exposure.host) .Values.ssh.host }}{{- end -}}
{{- define "gitea.hasCa" -}}{{ if or .Values.trustedCA.existingConfigMap .Values.trustedCA.openshift }}true{{ end }}{{- end -}}

{{- define "gitea.validate" -}}
{{- $v := .Values -}}
{{- if and (ne $v.exposure.type "none") (not $v.exposure.host) -}}{{ fail "exposure.host is required: the public name of Gitea, used in every clone address (or set exposure.type=none)" }}{{- end -}}
{{- if eq $v.gitea.admin.username "admin" -}}{{ fail "gitea.admin.username: \"admin\" is a reserved name in Gitea, choose another" }}{{- end -}}
{{- if eq $v.database.mode "external" -}}
{{- include "common.validate.required" (dict "value" $v.database.external.host "name" "database.external.host" "hint" "address of your PostgreSQL server") -}}
{{- include "common.validate.required" (dict "value" $v.database.external.existingSecret "name" "database.external.existingSecret" "hint" "Secret with the key db-password") -}}
{{- end -}}
{{- if eq $v.cache.mode "external" -}}
{{- include "common.validate.required" (dict "value" $v.cache.external.host "name" "cache.external.host" "hint" "address of your Valkey or Redis server") -}}
{{- end -}}
{{- if $v.ha.enabled -}}
{{- if eq $v.cache.mode "none" -}}{{ fail "ha.enabled needs a cache for sessions and work that all pods share: cache.mode=external (or bundled)" }}{{- end -}}
{{- if and (ne $v.persistence.data.accessMode "ReadWriteMany") (not $v.persistence.data.existingClaim) -}}{{ fail "ha.enabled needs persistence.data.accessMode=ReadWriteMany: all pods work on the same repositories" }}{{- end -}}
{{- end -}}
{{- if eq $v.auth.type "oidc" -}}
{{- include "common.validate.required" (dict "value" $v.auth.oidc.issuer "name" "auth.oidc.issuer" "hint" "the address of the sign-in service") -}}
{{- include "common.validate.required" (dict "value" $v.auth.oidc.existingSecret "name" "auth.oidc.existingSecret" "hint" "a Secret with the key oidc-client-secret") -}}
{{- end -}}
{{- if $v.objectStorage.enabled -}}
{{- include "common.validate.required" (dict "value" $v.objectStorage.endpoint "name" "objectStorage.endpoint" "hint" "host of the S3 service, without https://") -}}
{{- include "common.validate.required" (dict "value" $v.objectStorage.bucket "name" "objectStorage.bucket" "hint" "the bucket") -}}
{{- include "common.validate.required" (dict "value" $v.objectStorage.existingSecret "name" "objectStorage.existingSecret" "hint" "a Secret with the access key and the secret key") -}}
{{- end -}}
{{- if $v.gitea.smtp.enabled -}}
{{- include "common.validate.required" (dict "value" $v.gitea.smtp.host "name" "gitea.smtp.host" "hint" "your mail server") -}}
{{- include "common.validate.required" (dict "value" $v.gitea.smtp.from "name" "gitea.smtp.from" "hint" "the sender's address") -}}
{{- end -}}
{{- if and $v.monitoring.rules.enabled (not $v.monitoring.serviceMonitor.enabled) -}}{{ fail "monitoring.rules.enabled needs monitoring.serviceMonitor.enabled" }}{{- end -}}
{{- end -}}

{{/* app.ini without any password: those come from files (gitea.env). */}}
{{- define "gitea.settings" -}}
{{- $v := .Values -}}{{- $full := include "common.names.fullname" . -}}{{- $url := include "gitea.url" . -}}
{{- $g := $v.gitea -}}{{- $oidc := eq $v.auth.type "oidc" -}}{{- $cache := ne $v.cache.mode "none" -}}
{{- $s := dict
  "server" (dict "ROOT_URL" $url "DOMAIN" (default $full $v.exposure.host) "HTTP_PORT" 3000 "APP_DATA_PATH" "/var/lib/gitea/data" "OFFLINE_MODE" true "LFS_START_SERVER" true
    "DISABLE_SSH" (not $v.ssh.enabled) "START_SSH_SERVER" $v.ssh.enabled "SSH_DOMAIN" (include "gitea.sshHost" .) "SSH_PORT" $v.ssh.port "SSH_LISTEN_PORT" 2222 "BUILTIN_SSH_SERVER_USER" "git"
    "GRACEFUL_HAMMER_TIME" "40s" "LANDING_PAGE" (ternary "explore" "login" $g.publicAccess))
  "repository" (dict "ROOT" "/var/lib/gitea/git/repositories" "DEFAULT_PRIVATE" "private" "DISABLE_HTTP_GIT" false)
  "repository.local" (dict "LOCAL_COPY_PATH" "/tmp/gitea/local-repo")
  "repository.upload" (dict "TEMP_PATH" "/tmp/gitea/uploads")
  "database" (dict "DB_TYPE" "postgres" "NAME" $v.database.name "USER" $v.database.user "LOG_SQL" false
    "HOST" (ternary (printf "%s:%v" $v.database.external.host (int $v.database.external.port)) (printf "%s-db:5432" $full) (eq $v.database.mode "external")) "SSL_MODE" (ternary $v.database.external.sslMode "disable" (eq $v.database.mode "external")))
  "security" (dict "INSTALL_LOCK" true "MIN_PASSWORD_LENGTH" 12 "DISABLE_GIT_HOOKS" true)
  "service" (dict "DISABLE_REGISTRATION" (not (or $g.registration $oidc)) "ALLOW_ONLY_EXTERNAL_REGISTRATION" (and $oidc (not $g.registration)) "SHOW_REGISTRATION_BUTTON" $g.registration "REQUIRE_SIGNIN_VIEW" (not $g.publicAccess)
    "DEFAULT_KEEP_EMAIL_PRIVATE" true "ENABLE_CAPTCHA" $g.registration "ENABLE_PASSWORD_SIGNIN_FORM" (not (and $oidc $v.auth.oidc.only)))
  "openid" (dict "ENABLE_OPENID_SIGNIN" false "ENABLE_OPENID_SIGNUP" false)
  "oauth2_client" (dict "ENABLE_AUTO_REGISTRATION" $oidc "USERNAME" "preferred_username" "ACCOUNT_LINKING" "login")
  "session" (dict "PROVIDER" (ternary "redis" "db" $cache) "COOKIE_SECURE" (hasPrefix "https:" $url))
  "cache" (dict "ADAPTER" (ternary "redis" "memory" $cache))
  "queue" (dict "TYPE" (ternary "redis" "level" $cache) "DATADIR" "/var/lib/gitea/data/queues")
  "global_lock" (dict "SERVICE_TYPE" (ternary "redis" "memory" $cache))
  "indexer" (dict "ISSUE_INDEXER_TYPE" (ternary "db" "bleve" $v.ha.enabled) "ISSUE_INDEXER_PATH" "/var/lib/gitea/data/indexers/issues.bleve" "REPO_INDEXER_ENABLED" false)
  "picture" (dict "AVATAR_UPLOAD_PATH" "/var/lib/gitea/data/avatars" "REPOSITORY_AVATAR_UPLOAD_PATH" "/var/lib/gitea/data/repo-avatars")
  "attachment" (dict "PATH" "/var/lib/gitea/data/attachments")
  "lfs" (dict "PATH" "/var/lib/gitea/git/lfs")
  "log" (dict "MODE" "console" "LEVEL" "info" "ROOT_PATH" "/var/lib/gitea/data/log")
  "metrics" (dict "ENABLED" true)
  "actions" (dict "ENABLED" $g.actions)
  "i18n" (dict "LANGS" (ternary "en-US" (printf "%s,en-US" $g.language) (eq $g.language "en-US")) "NAMES" (ternary "English" (printf "%s,English" $g.language) (eq $g.language "en-US")))
  "time" (dict "DEFAULT_UI_LOCATION" $g.timezone)
  "cron.update_checker" (dict "ENABLED" false)
  "other" (dict "SHOW_FOOTER_VERSION" false) -}}
{{- if eq $g.language "en-US" }}{{ $_ := unset $s "i18n" }}{{ end -}}
{{- if $g.smtp.enabled }}{{ $_ := set $s "mailer" (dict "ENABLED" true "PROTOCOL" $g.smtp.protocol "SMTP_ADDR" $g.smtp.host "SMTP_PORT" $g.smtp.port "FROM" $g.smtp.from) }}{{ $_ := set $s.service "ENABLE_NOTIFY_MAIL" true }}{{ end -}}
{{- if $v.objectStorage.enabled }}{{ $_ := set $s "storage" (dict "STORAGE_TYPE" "minio" "MINIO_ENDPOINT" $v.objectStorage.endpoint "MINIO_BUCKET" $v.objectStorage.bucket "MINIO_LOCATION" $v.objectStorage.region "MINIO_USE_SSL" $v.objectStorage.tls "MINIO_BUCKET_LOOKUP" "path" "SERVE_DIRECT" false) }}{{ end -}}
{{- $all := merge (deepCopy $g.config) $s -}}
APP_NAME = {{ $g.title }}
RUN_MODE = prod
WORK_PATH = /var/lib/gitea
{{- range $section := keys $all | sortAlpha }}

[{{ $section }}]
{{- $m := index $all $section }}
{{- range $k := keys $m | sortAlpha }}
{{ $k }} = {{ index $m $k }}
{{- end }}
{{- end }}
{{- end -}}

{{/* Every password, read from a file by Gitea's own tool at the start. */}}
{{- define "gitea.env" -}}
{{- $v := .Values -}}
- {name: GITEA_APP_INI, value: /config/app.ini}
- {name: TZ, value: {{ $v.gitea.timezone | quote }}}
- {name: GITEA__database__PASSWD__FILE, value: /secrets/db-password}
- {name: GITEA__security__SECRET_KEY__FILE, value: /secrets/secret-key}
- {name: GITEA__security__INTERNAL_TOKEN__FILE, value: /secrets/internal-token}
- {name: GITEA__oauth2__JWT_SECRET__FILE, value: /secrets/jwt-secret}
- {name: GITEA__server__LFS_JWT_SECRET__FILE, value: /secrets/lfs-jwt-secret}
- {name: GITEA__metrics__TOKEN__FILE, value: /secrets/metrics-token}
{{- if ne $v.cache.mode "none" }}
{{- $ext := eq $v.cache.mode "external" }}
- {name: CACHE_ADDRESS, value: {{ ternary (printf "%s:%v" $v.cache.external.host (int $v.cache.external.port)) (printf "%s-cache:6379" (include "common.names.fullname" .)) $ext | quote }}}
- {name: CACHE_SCHEME, value: {{ ternary "rediss" "redis" (and $ext $v.cache.external.tls) }}}
{{- end }}
{{- if and $v.gitea.smtp.enabled $v.gitea.smtp.existingSecret }}
- {name: GITEA__mailer__USER__FILE, value: /smtp/smtp-user}
- {name: GITEA__mailer__PASSWD__FILE, value: /smtp/smtp-password}
{{- end }}
{{- if $v.objectStorage.enabled }}
- {name: GITEA__storage__MINIO_ACCESS_KEY_ID__FILE, value: /s3/access-key}
- {name: GITEA__storage__MINIO_SECRET_ACCESS_KEY__FILE, value: /s3/secret-key}
{{- end }}
{{- if include "gitea.hasCa" . }}
- {name: SSL_CERT_FILE, value: /config/ca.pem}
- {name: GIT_SSL_CAINFO, value: /config/ca.pem}
{{- end }}
{{- end -}}

{{- define "gitea.mounts" -}}
{{- $v := .Values -}}
- {name: tmp, mountPath: /tmp}
- {name: config, mountPath: /config}
- {name: data, mountPath: /var/lib/gitea}
- {name: scripts, mountPath: /scripts, readOnly: true}
- {name: secrets, mountPath: /secrets, readOnly: true}
{{- if and $v.gitea.smtp.enabled $v.gitea.smtp.existingSecret }}
- {name: smtp, mountPath: /smtp, readOnly: true}
{{- end }}
{{- if $v.objectStorage.enabled }}
- {name: s3, mountPath: /s3, readOnly: true}
{{- end }}
{{- end -}}

{{- define "gitea.container" -}}
image: {{ include "common.images.image" (dict "image" .Values.image "context" $) }}
imagePullPolicy: {{ .Values.image.pullPolicy }}
{{ include "common.security.container" . }}
{{- end -}}

{{- define "gitea.pod" -}}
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
