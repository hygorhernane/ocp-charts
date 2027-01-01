{{/* Names of Secrets: yours, or the chart's own. */}}
{{- define "openedx.secret" -}}{{ default (printf "%s-keys" (include "common.names.fullname" .)) .Values.openedx.existingSecret }}{{- end -}}
{{- define "openedx.adminSecret" -}}{{ default (printf "%s-admin" (include "common.names.fullname" .)) .Values.openedx.admin.existingSecret }}{{- end -}}
{{- define "openedx.dbSecret" -}}{{ if eq .Values.database.mode "external" }}{{ .Values.database.external.existingSecret }}{{ else }}{{ default (printf "%s-db" (include "common.names.fullname" .)) .Values.database.existingSecret }}{{ end }}{{- end -}}
{{- define "openedx.mongodbSecret" -}}{{ if eq .Values.mongodb.mode "external" }}{{ .Values.mongodb.external.existingSecret }}{{ else }}{{ default (printf "%s-mongodb" (include "common.names.fullname" .)) .Values.mongodb.existingSecret }}{{ end }}{{- end -}}
{{- define "openedx.cacheSecret" -}}{{ if eq .Values.cache.mode "external" }}{{ .Values.cache.external.existingSecret }}{{ else }}{{ default (printf "%s-cache" (include "common.names.fullname" .)) .Values.cache.existingSecret }}{{ end }}{{- end -}}
{{- define "openedx.searchSecret" -}}{{ if eq .Values.search.mode "external" }}{{ .Values.search.external.existingSecret }}{{ else }}{{ default (printf "%s-search" (include "common.names.fullname" .)) .Values.search.existingSecret }}{{ end }}{{- end -}}
{{- define "openedx.mediaClaim" -}}{{ default (printf "%s-media" (include "common.names.fullname" .)) .Values.persistence.media.existingClaim }}{{- end -}}
{{- define "openedx.search" -}}{{ if eq .Values.search.mode "external" }}{{ .Values.search.external.host }}:{{ int .Values.search.external.port }}{{ else }}{{ include "common.names.fullname" . }}-search:7700{{ end }}{{- end -}}

{{/* The three addresses. Usage: include "openedx.host" (dict "context" $ "site" "studio"). Without exposure.host (exposure.type none): names inside the cluster. */}}
{{- define "openedx.host" -}}
{{- $e := .context.Values.exposure -}}{{- $h := default (printf "learn.%s.internal" (include "common.names.fullname" .context)) $e.host -}}
{{- if eq .site "lms" }}{{ $h }}{{ else if eq .site "studio" }}{{ default (printf "studio.%s" $h) $e.studioHost }}{{ else }}{{ default (printf "apps.%s" $h) $e.pagesHost }}{{ end -}}
{{- end -}}
{{- define "openedx.url" -}}{{ ternary "https" "http" .context.Values.exposure.tls.enabled }}://{{ include "openedx.host" . }}{{- end -}}

{{- define "openedx.validate" -}}
{{- $v := .Values -}}
{{- if and (ne $v.exposure.type "none") (not $v.exposure.host) -}}{{ fail "exposure.host is required: the public name of the learning site (or set exposure.type=none)" }}{{- end -}}
{{- include "common.validate.required" (dict "value" $v.openedx.contactEmail "name" "openedx.contactEmail" "hint" "learners who need help see this address") -}}
{{- if $v.openedx.smtp.enabled -}}
{{- include "common.validate.required" (dict "value" $v.openedx.smtp.host "name" "openedx.smtp.host" "hint" "address of your mail server") -}}
{{- if and $v.openedx.smtp.username (not $v.openedx.smtp.existingSecret) -}}{{ fail "openedx.smtp.existingSecret is required with openedx.smtp.username: a Secret with the key smtp-password" }}{{- end -}}
{{- end -}}
{{- if and $v.openedx.registration (not $v.openedx.smtp.enabled) (not $v.openedx.skipEmailVerification) -}}{{ fail "openedx.registration=true needs openedx.smtp.enabled=true, because new accounts get a link by e-mail (or openedx.skipEmailVerification=true)" }}{{- end -}}
{{- range $name := list "database" "mongodb" "search" -}}
{{- $x := index $v $name -}}
{{- if eq $x.mode "external" -}}
{{- include "common.validate.required" (dict "value" $x.external.host "name" (printf "%s.external.host" $name) "hint" "address of your server") -}}
{{- include "common.validate.required" (dict "value" $x.external.existingSecret "name" (printf "%s.external.existingSecret" $name) "hint" "a Secret with the password; values.yaml says under which key") -}}
{{- end -}}{{- end -}}
{{- if and (eq $v.cache.mode "external") (not $v.cache.external.host) -}}{{ fail "cache.external.host is required: address of your Valkey or Redis server" }}{{- end -}}
{{- $many := has $v.persistence.media.accessMode (list "ReadWriteMany") -}}
{{- if and $v.ha.enabled (not $many) -}}{{ fail "ha.enabled needs persistence.media.accessMode=ReadWriteMany: pods on several nodes use the same files" }}{{- end -}}
{{- if and $v.ha.enabled (or (eq $v.database.mode "bundled") (eq $v.mongodb.mode "bundled")) -}}{{ fail "ha.enabled needs database.mode=external and mongodb.mode=external: the bundled databases are single pods" }}{{- end -}}
{{- if and (or $v.monitoring.serviceMonitor.enabled $v.monitoring.dashboards.enabled) (not $v.monitoring.exporter.enabled) -}}{{ fail "monitoring.serviceMonitor and monitoring.dashboards need monitoring.exporter.enabled=true" }}{{- end -}}
{{- if ne $v.exposure.type "none" -}}
{{- $hosts := list -}}
{{- range $site := list "lms" "studio" "pages" -}}{{- $hosts = append $hosts (include "openedx.host" (dict "context" $ "site" $site)) -}}{{- end -}}
{{- $a := splitList "." (index $hosts 0) | reverse -}}{{- $b := splitList "." (index $hosts 1) | reverse -}}{{- $c := splitList "." (index $hosts 2) | reverse -}}
{{- $same := 0 -}}
{{- range $i := until (min (len $a) (len $b) (len $c) | int) -}}
{{- if and (eq $same $i) (eq (index $a $i) (index $b $i)) (eq (index $a $i) (index $c $i)) -}}{{- $same = add1 $same | int -}}{{- end -}}
{{- end -}}
{{- if lt $same 2 -}}{{ fail (printf "%s need a common parent, such as learn.example.com: they share their sign-in with cookies for it" (join ", " $hosts)) }}{{- end -}}
{{- end -}}
{{- end -}}

{{/* What the pods know about the site, without passwords. */}}
{{- define "openedx.outsideHosts" -}}
{{- $hosts := .Values.openedx.outsideHosts -}}
{{- if .Values.openedx.youtube -}}
{{- $hosts = concat $hosts (list "https://www.youtube.com" "https://www.youtube-nocookie.com" "https://i.ytimg.com" "https://img.youtube.com" "https://www.googleapis.com") -}}
{{- end -}}
{{- $hosts | uniq | toJson -}}
{{- end -}}

{{- define "openedx.env" -}}
{{- $v := .Values -}}{{- $o := $v.openedx -}}{{- $full := include "common.names.fullname" . -}}{{- $ns := .Release.Namespace -}}
OPENEDX_LMS_URL: {{ include "openedx.url" (dict "context" $ "site" "lms") | quote }}
OPENEDX_STUDIO_URL: {{ include "openedx.url" (dict "context" $ "site" "studio") | quote }}
OPENEDX_APPS_URL: {{ include "openedx.url" (dict "context" $ "site" "pages") | quote }}
OPENEDX_LMS_INTERNAL_URL: "http://{{ $full }}-lms:8000"
OPENEDX_INTERNAL_HOSTS: "localhost,{{ $full }}-lms,{{ $full }}-lms.{{ $ns }}.svc,{{ $full }}-studio,{{ $full }}-studio.{{ $ns }}.svc"
{{- with $v.exposure.cookieDomain }}
OPENEDX_COOKIE_DOMAIN: {{ . | quote }}
{{- end }}
OPENEDX_PLATFORM_NAME: {{ default .Release.Name $o.name | quote }}
OPENEDX_LANGUAGE: {{ $o.language | quote }}
OPENEDX_CONTACT_EMAIL: {{ $o.contactEmail | quote }}
OPENEDX_CONTACT_ADDRESS: {{ $o.contactAddress | quote }}
OPENEDX_FROM_EMAIL: {{ $o.smtp.from | quote }}
OPENEDX_REGISTRATION: {{ $o.registration | quote }}
OPENEDX_SKIP_EMAIL_VERIFICATION: {{ $o.skipEmailVerification | quote }}
OPENEDX_MAX_UPLOAD_MB: {{ int $o.maxUploadMB | quote }}
OPENEDX_OUTSIDE_HOSTS: {{ include "openedx.outsideHosts" . | fromJsonArray | join "," | quote }}
OPENEDX_TRACKING_LOG: {{ $o.trackingLog | quote }}
OPENEDX_ACCESS_LOG: {{ $o.accessLog | quote }}
OPENEDX_LOG_LEVEL: {{ $o.logLevel | quote }}
OPENEDX_METRICS: {{ $v.monitoring.exporter.enabled | quote }}
OPENEDX_SECRET_KEY_FILE: /secrets/secret-key
OPENEDX_JWT_PRIVATE_KEY_FILE: /secrets/jwt-private-key
OPENEDX_EXTRA_SETTINGS_FILE: /settings/settings.yaml,/settings-secret/settings.yaml
OPENEDX_EXTRA_SETTINGS_LMS_FILE: /settings/lms.yaml,/settings-secret/lms.yaml
OPENEDX_EXTRA_SETTINGS_STUDIO_FILE: /settings/studio.yaml,/settings-secret/studio.yaml
OPENEDX_DB_NAME: {{ $v.database.name | quote }}
OPENEDX_DB_USER: {{ $v.database.user | quote }}
OPENEDX_DB_PASSWORD_FILE: /secrets/db-password
{{- if eq $v.database.mode "external" }}
OPENEDX_DB_HOST: {{ $v.database.external.host | quote }}
OPENEDX_DB_PORT: {{ int $v.database.external.port | quote }}
OPENEDX_DB_TLS: {{ ternary "verify" "off" $v.database.external.tls | quote }}
{{- else }}
OPENEDX_DB_HOST: {{ $full }}-db
{{- end }}
OPENEDX_MONGODB_NAME: {{ $v.mongodb.name | quote }}
OPENEDX_MONGODB_USER: {{ $v.mongodb.user | quote }}
OPENEDX_MONGODB_PASSWORD_FILE: /secrets/mongodb-password
{{- if eq $v.mongodb.mode "external" }}
{{- $m := $v.mongodb.external }}
OPENEDX_MONGODB_HOST: {{ $m.host | quote }}
OPENEDX_MONGODB_PORT: {{ int $m.port | quote }}
OPENEDX_MONGODB_REPLICA_SET: {{ $m.replicaSet | quote }}
OPENEDX_MONGODB_AUTH_DB: {{ $m.authDatabase | quote }}
OPENEDX_MONGODB_TLS: {{ $m.tls | quote }}
{{- else }}
OPENEDX_MONGODB_HOST: {{ $full }}-mongodb
{{- end }}
{{- if eq $v.cache.mode "external" }}
{{- $c := $v.cache.external }}
OPENEDX_REDIS_HOST: {{ $c.host | quote }}
OPENEDX_REDIS_PORT: {{ int $c.port | quote }}
OPENEDX_REDIS_USER: {{ $c.username | quote }}
OPENEDX_REDIS_QUEUE_DB: {{ int $c.queueDatabase | quote }}
OPENEDX_REDIS_CACHE_DB: {{ int $c.cacheDatabase | quote }}
{{- else }}
OPENEDX_REDIS_HOST: {{ $full }}-cache
{{- end }}
{{- if include "openedx.cacheSecret" . }}
OPENEDX_REDIS_PASSWORD_FILE: /secrets/cache-password
{{- end }}
OPENEDX_MEILISEARCH_URL: "http://{{ include "openedx.search" . }}"
OPENEDX_MEILISEARCH_PREFIX: {{ $v.search.indexPrefix | quote }}
{{ ternary "OPENEDX_MEILISEARCH_KEY_FILE: /secrets/search-key" "OPENEDX_MEILISEARCH_MASTER_KEY_FILE: /secrets/search-master-key" (eq $v.search.mode "external") }}
{{- if and (eq $v.search.mode "external") $v.search.external.keyUid }}
OPENEDX_MEILISEARCH_KEY_UID: {{ $v.search.external.keyUid | quote }}
{{- end }}
{{- if $o.smtp.enabled }}
OPENEDX_SMTP_HOST: {{ $o.smtp.host | quote }}
OPENEDX_SMTP_PORT: {{ int $o.smtp.port | quote }}
OPENEDX_SMTP_SECURITY: {{ $o.smtp.security | quote }}
{{- if $o.smtp.username }}
OPENEDX_SMTP_USER: {{ $o.smtp.username | quote }}
OPENEDX_SMTP_PASSWORD_FILE: /secrets/smtp-password
{{- end }}
{{- end }}
{{- if $v.trustedCA.existingConfigMap }}
OPENEDX_DB_TLS_CA: /ca/all.pem
OPENEDX_MONGODB_TLS_CA: /ca/all.pem
SSL_CERT_FILE: /ca/all.pem
REQUESTS_CA_BUNDLE: /ca/all.pem
{{- end }}
{{- end -}}

{{/* The administrator's settings, by Open edX's own names. */}}
{{- define "openedx.settings" -}}
settings.yaml: |
  {{- toYaml .Values.openedx.settings | nindent 2 }}
lms.yaml: |
  {{- toYaml .Values.openedx.lmsSettings | nindent 2 }}
studio.yaml: |
  {{- toYaml .Values.openedx.studioSettings | nindent 2 }}
{{- end -}}

{{/* Changes with everything the setup job works with. The other pods wait for the job with the same value. */}}
{{- define "openedx.setupId" -}}
{{- $o := .Values.openedx -}}
{{- list (include "common.images.image" (dict "image" .Values.image "context" $)) (include "openedx.env" .) (include "openedx.settings" .) $o.settingsSecret (toJson $o.admin) .Values.demo.enabled (toJson .Values.setup) (toJson $o.envFrom) .Values.trustedCA.existingConfigMap | toString | sha256sum | trunc 10 -}}
{{- end -}}
{{- define "openedx.setupName" -}}{{ include "common.names.fullname" . | trunc 45 | trimSuffix "-" }}-setup-{{ include "openedx.setupId" . }}{{- end -}}

{{- define "openedx.container" -}}
image: {{ include "common.images.image" (dict "image" .Values.image "context" $) }}
imagePullPolicy: {{ .Values.image.pullPolicy }}
{{ include "common.security.container" . }}
{{- end -}}

{{- define "openedx.envFrom" -}}
- configMapRef: {name: {{ include "common.names.fullname" . }}}
{{- with .Values.openedx.envFrom }}
{{ toYaml . }}
{{- end }}
{{- end -}}

{{- define "openedx.mounts" -}}
- {name: tmp, mountPath: /tmp}
- {name: media, mountPath: /var/lib/openedx}
- {name: secrets, mountPath: /secrets, readOnly: true}
- {name: settings, mountPath: /settings, readOnly: true}
{{- if .Values.openedx.settingsSecret }}
- {name: settings-secret, mountPath: /settings-secret, readOnly: true}
{{- end }}
{{- if .Values.trustedCA.existingConfigMap }}
- {name: ca, mountPath: /ca, readOnly: true}
{{- end }}
{{- end -}}

{{/* Usage: include "openedx.volumes" (dict "context" $ "setup" true) */}}
{{- define "openedx.volumes" -}}
{{- $c := .context -}}{{- $v := $c.Values -}}{{- $full := include "common.names.fullname" $c -}}
- {name: tmp, emptyDir: {}}
- {name: media, persistentVolumeClaim: {claimName: {{ include "openedx.mediaClaim" $c }}}}
- {name: settings, configMap: {name: {{ $full }}-settings}}
{{- with $v.openedx.settingsSecret }}
- {name: settings-secret, secret: {secretName: {{ . }}, defaultMode: 0440}}
{{- end }}
- name: secrets
  projected:
    defaultMode: 0440
    sources:
      - secret: {name: {{ include "openedx.secret" $c }}, items: [{key: secret-key, path: secret-key}, {key: jwt-private-key, path: jwt-private-key}]}
      - secret: {name: {{ include "openedx.dbSecret" $c }}, items: [{key: db-password, path: db-password}]}
      - secret: {name: {{ include "openedx.mongodbSecret" $c }}, items: [{key: mongodb-password, path: mongodb-password}]}
      {{- with include "openedx.cacheSecret" $c }}
      - secret: {name: {{ . }}, items: [{key: cache-password, path: cache-password}]}
      {{- end }}
      {{- $k := ternary "search-key" "search-master-key" (eq $v.search.mode "external") }}
      - secret: {name: {{ include "openedx.searchSecret" $c }}, items: [{key: {{ $k }}, path: {{ $k }}}]}
      {{- if and $v.openedx.smtp.enabled $v.openedx.smtp.username }}
      - secret: {name: {{ $v.openedx.smtp.existingSecret }}, items: [{key: smtp-password, path: smtp-password}]}
      {{- end }}
      {{- if .setup }}
      - secret: {name: {{ include "openedx.adminSecret" $c }}, items: [{key: admin-password, path: admin-password}]}
      {{- if $v.demo.enabled }}
      - secret: {name: {{ $full }}-learner, items: [{key: learner-password, path: learner-password}]}
      {{- end }}
      {{- end }}
{{- with $v.trustedCA.existingConfigMap }}
- {name: ca, emptyDir: {}}
- {name: ca-own, configMap: {name: {{ . }}}}
- {name: scripts, configMap: {name: {{ $full }}-scripts}}
{{- end }}
{{- end -}}

{{/* Your authorities and the public ones, joined in one file. */}}
{{- define "openedx.caStep" -}}
{{- if .Values.trustedCA.existingConfigMap }}
- name: authorities
  {{- include "openedx.container" . | nindent 2 }}
  command: [python, /scripts/authorities.py]
  resources: {requests: {cpu: 10m, memory: 32Mi}, limits: {memory: 128Mi}}
  volumeMounts: [{name: ca, mountPath: /ca}, {name: ca-own, mountPath: /ca-own, readOnly: true}, {name: scripts, mountPath: /scripts, readOnly: true}]
{{- end }}
{{- end -}}

{{/* Settings of every pod of this chart. */}}
{{- define "openedx.pod" -}}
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
{{- end -}}

{{/* The application's pods. With a volume that only one node can use, they stay together on that node. */}}
{{- define "openedx.affinity" -}}
{{- $aff := deepCopy .Values.affinity -}}
{{- if ne .Values.persistence.media.accessMode "ReadWriteMany" -}}
{{- $term := dict "topologyKey" "kubernetes.io/hostname" "labelSelector" (dict "matchLabels" (dict "app.kubernetes.io/instance" .Release.Name "app.kubernetes.io/name" (include "common.names.name" .) "openedx-app" "true")) -}}
{{- $aff = merge $aff (dict "podAffinity" (dict "requiredDuringSchedulingIgnoredDuringExecution" (list $term))) -}}
{{- end -}}
{{- with $aff }}
affinity: {{- toYaml . | nindent 2 }}
{{- end }}
{{- end -}}

{{/* Processes, processor, memory asked for and the limit. Usage: include "openedx.size" (dict "context" $ "part" "lms") | fromYamlArray */}}
{{- define "openedx.size" -}}
{{- $all := dict
  "small"  (dict "lms" (list 2 "200m" "1Gi" "3Gi") "studio" (list 2 "100m" "1Gi" "3Gi") "lms-worker" (list 1 "50m" "512Mi" "2Gi") "studio-worker" (list 1 "50m" "512Mi" "2Gi") "setup" (list 1 "250m" "768Mi" "3Gi") "db" (list "256M" "100m" "512Mi" "1Gi") "mongodb" (list "0.25" "100m" "384Mi" "1Gi"))
  "medium" (dict "lms" (list 4 "1" "2Gi" "6Gi") "studio" (list 2 "250m" "1Gi" "4Gi") "lms-worker" (list 2 "250m" "1Gi" "3Gi") "studio-worker" (list 2 "250m" "1Gi" "3Gi") "setup" (list 1 "500m" "1Gi" "4Gi") "db" (list "1G" "500m" "1536Mi" "3Gi") "mongodb" (list "1" "250m" "1536Mi" "3Gi"))
  "large"  (dict "lms" (list 8 "4" "5Gi" "12Gi") "studio" (list 4 "1" "3Gi" "8Gi") "lms-worker" (list 4 "1" "2Gi" "6Gi") "studio-worker" (list 2 "500m" "1Gi" "4Gi") "setup" (list 1 "1" "1Gi" "6Gi") "db" (list "4G" "2" "6Gi" "9Gi") "mongodb" (list "3" "1" "4Gi" "8Gi")) -}}
{{- index $all .context.Values.size .part | toYaml -}}
{{- end -}}
{{/* Usage: include "openedx.resources" (dict "context" $ "part" "lms" "own" .Values.lms.resources) */}}
{{- define "openedx.resources" -}}
{{- if .own }}{{ toYaml .own }}{{ else -}}
{{- $p := include "openedx.size" . | fromYamlArray -}}
requests: {cpu: {{ index $p 1 | quote }}, memory: {{ index $p 2 }}}
limits: {memory: {{ index $p 3 }}}
{{- end }}
{{- end -}}

{{/* A volume of a StatefulSet. Usage: include "openedx.claim" (dict "context" $ "name" "data" "component" "database" "p" .Values.persistence.database) */}}
{{- define "openedx.claim" -}}
- metadata:
    name: {{ .name }}
    labels: {{- include "common.labels.selector" (dict "context" .context "component" .component) | nindent 6 }}
  spec:
    accessModes: [{{ .p.accessMode }}]
    {{- with .p.storageClass }}
    storageClassName: {{ . }}
    {{- end }}
    resources: {requests: {storage: {{ .p.size }}}}
{{- end -}}

{{/* The account of the database exporter. It can sign in from inside the database's own pod only. */}}
{{- define "openedx.metricsSql" -}}
CREATE USER IF NOT EXISTS 'exporter'@'127.0.0.1' IDENTIFIED BY '%[1]s' WITH MAX_USER_CONNECTIONS 3;
ALTER USER 'exporter'@'127.0.0.1' IDENTIFIED BY '%[1]s';
GRANT PROCESS, BINLOG MONITOR, SLAVE MONITOR, SELECT ON *.* TO 'exporter'@'127.0.0.1';
{{ end -}}
