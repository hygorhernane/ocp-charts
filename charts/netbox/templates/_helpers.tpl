{{- define "netbox.secret" -}}{{ default (include "common.names.fullname" .) .Values.netbox.existingSecret }}{{- end -}}
{{- define "netbox.dbSecret" -}}{{ ternary .Values.database.external.existingSecret (printf "%s-db" (include "common.names.fullname" .)) (eq .Values.database.mode "external") }}{{- end -}}
{{- define "netbox.cacheSecret" -}}{{ ternary .Values.cache.external.existingSecret (printf "%s-cache" (include "common.names.fullname" .)) (eq .Values.cache.mode "external") }}{{- end -}}
{{- define "netbox.cronName" -}}{{ include "common.names.fullname" . | trunc 43 | trimSuffix "-" }}{{- end -}}
{{- define "netbox.jobName" -}}{{ include "common.names.fullname" . | trunc 46 | trimSuffix "-" }}{{- end -}}
{{- define "netbox.image" -}}{{ include "common.images.image" (dict "image" .Values.image "context" $) }}{{- end -}}
{{- define "netbox.dbImage" -}}{{ include "common.images.image" (dict "image" .Values.database.image "context" $) }}{{- end -}}
{{- define "netbox.replicas" -}}{{ ternary (int .Values.ha.replicas) 1 .Values.ha.enabled }}{{- end -}}
{{- define "netbox.workerReplicas" -}}{{ default (ternary 2 1 .Values.ha.enabled) (int .Values.worker.replicas) }}{{- end -}}
{{- define "netbox.workers" -}}{{ default (index (dict "small" 1 "medium" 2 "large" 4) .Values.size) (int .Values.workers) }}{{- end -}}
{{/* What the tables must fit: the image and its plugins. */}}
{{- define "netbox.code" -}}{{ list (include "netbox.image" .) .Values.netbox.plugins | toJson | sha256sum | trunc 16 }}{{- end -}}
{{- define "netbox.oneNode" -}}{{ and (eq .Values.media.storage "volume") (ne .Values.persistence.media.accessMode "ReadWriteMany") }}{{- end -}}

{{- define "netbox.validate" -}}
{{- $v := .Values -}}{{- $a := $v.netbox -}}{{- $full := include "common.names.fullname" . -}}{{- $ns := .Release.Namespace -}}
{{- include "common.validate.required" (dict "value" $v.exposure.host "name" "exposure.host" "hint" "the public name, also with exposure.type=none: NetBox answers only to this name") -}}
{{- if eq $v.media.storage "bucket" -}}
{{- if not $v.objectStorage.enabled -}}{{ fail "media.storage=bucket needs objectStorage.enabled, with the bucket" }}{{- end -}}
{{- if lookup "v1" "PersistentVolumeClaim" $ns (printf "%s-media" $full) -}}{{ fail (printf "pictures and scripts are on the volume %s-media, and media.storage=bucket would leave them behind. Take them along with a backup and a restore (README, From a volume to a bucket), then: kubectl delete pvc %s-media" $full $full) }}{{- end -}}
{{- else if and $v.ha.enabled (ne $v.persistence.media.accessMode "ReadWriteMany") -}}
{{ fail "ha.enabled: several web pods must see the same pictures and scripts. Set persistence.media.accessMode=ReadWriteMany with a storage class that can do it, or media.storage=bucket" }}
{{- end -}}
{{- if and $a.adoptDatabase (eq $v.database.mode "bundled") -}}{{ fail "netbox.adoptDatabase is for a database that another NetBox used: it needs database.mode=external" }}{{- end -}}
{{- if $a.smtp.enabled -}}
{{- include "common.validate.required" (dict "value" $a.smtp.host "name" "netbox.smtp.host" "hint" "address of your mail server") -}}
{{- include "common.validate.required" (dict "value" $a.smtp.from "name" "netbox.smtp.from" "hint" "the sender's address") -}}
{{- if and $a.smtp.username (not $a.smtp.existingSecret) -}}{{ fail "netbox.smtp.existingSecret is required with a username: a Secret with the key smtp-password" }}{{- end -}}
{{- if and $a.smtp.username (not $a.smtp.tls) -}}{{ fail "netbox.smtp.tls=false would send the mail password readable through the network" }}{{- end -}}
{{- end -}}
{{- if eq $v.auth.type "oidc" -}}
{{- range $k, $hint := dict "issuer" "the address of the sign-in service, for example https://keycloak.example.com/realms/main" "clientId" "the name under which the sign-in service knows NetBox" "existingSecret" "a Secret with the key oidc-client-secret" -}}
{{- include "common.validate.required" (dict "value" (index $v.auth.oidc $k) "name" (printf "auth.oidc.%s" $k) "hint" $hint) -}}
{{- end -}}
{{- if and $v.auth.oidc.only (not $v.auth.oidc.adminGroups) -}}{{ fail "auth.oidc.only locks out every account with a password, also the administrator's: name at least one group in auth.oidc.adminGroups" }}{{- end -}}
{{- else if eq $v.auth.type "ldap" -}}
{{- range $k, $hint := dict "host" "the address of the directory" "userBase" "where the people are, for example ou=people,dc=example,dc=com" -}}
{{- include "common.validate.required" (dict "value" (index $v.auth.ldap $k) "name" (printf "auth.ldap.%s" $k) "hint" $hint) -}}
{{- end -}}
{{- if and $v.auth.ldap.bindDn (not $v.auth.ldap.existingSecret) -}}{{ fail "auth.ldap.existingSecret is required with bindDn: a Secret with the key ldap-password" }}{{- end -}}
{{- if and (not $v.auth.ldap.groupBase) (or $v.auth.ldap.allowedGroups $v.auth.ldap.adminGroups $v.auth.ldap.editGroups $v.auth.ldap.readGroups) -}}{{ fail "auth.ldap: groups need groupBase, the place of the groups in the directory" }}{{- end -}}
{{- end -}}
{{- /* Secrets of the chart are made only once. If one is gone while its data is still there, a new one would not fit. */ -}}
{{- if and (not $a.existingSecret) (not (lookup "v1" "Secret" $ns $full)) (lookup "v1" "PersistentVolumeClaim" $ns (printf "data-%s-db-0" $full)) -}}
{{- fail (printf "the Secret %s with NetBox's keys is gone, but the data is still here. With new keys no API token would work any more. Nothing was changed. Bring the Secret back from your copy, or make one with the keys secret-key, api-token-pepper and admin-password and name it in netbox.existingSecret" $full) -}}
{{- end -}}
{{- if and (eq $v.database.mode "bundled") (not (lookup "v1" "Secret" $ns (printf "%s-db" $full))) (lookup "v1" "PersistentVolumeClaim" $ns (printf "data-%s-db-0" $full)) -}}
{{- fail (printf "the Secret %s-db with the password of the database is gone, but the volume data-%s-db-0 is still here and knows only the old one. Nothing was changed. Bring the Secret back" $full $full) -}}
{{- end -}}
{{- if eq $v.database.mode "external" -}}
{{- include "common.validate.required" (dict "value" $v.database.external.host "name" "database.external.host" "hint" "address of your PostgreSQL server") -}}
{{- include "common.validate.required" (dict "value" $v.database.external.existingSecret "name" "database.external.existingSecret" "hint" "a Secret with the key db-password") -}}
{{- if lookup "apps/v1" "StatefulSet" $ns (printf "%s-db" $full) -}}{{ fail (printf "your inventory is in the chart's own database, and database.mode=external would leave it behind. Copy it first (README, Move to another database), then: kubectl delete statefulset %s-db" $full) }}{{- end -}}
{{- end -}}
{{- if eq $v.cache.mode "external" -}}
{{- include "common.validate.required" (dict "value" $v.cache.external.host "name" "cache.external.host" "hint" "address of your Valkey or Redis server") -}}
{{- include "common.validate.required" (dict "value" $v.cache.external.existingSecret "name" "cache.external.existingSecret" "hint" "a Secret with the key cache-password: whoever reaches the queue without a password can run programs in the workers") -}}
{{- end -}}
{{- if and $v.backup.enabled (not $v.persistence.backup.enabled) (not $v.objectStorage.enabled) -}}{{ fail "backup.enabled needs a place that stays: persistence.backup.enabled or objectStorage.enabled" }}{{- end -}}
{{- if $v.objectStorage.enabled -}}
{{- if and (not $v.backup.enabled) (ne $v.media.storage "bucket") -}}{{ fail "objectStorage has nothing to do: set backup.enabled, media.storage=bucket, or both" }}{{- end -}}
{{- include "common.validate.required" (dict "value" $v.objectStorage.bucket "name" "objectStorage.bucket" "hint" "the name of the bucket") -}}
{{- include "common.validate.required" (dict "value" $v.objectStorage.existingSecret "name" "objectStorage.existingSecret" "hint" "a Secret with the two keys of the bucket") -}}
{{- end -}}
{{- if and $v.backup.restorePrefix (not $v.objectStorage.enabled) -}}{{ fail "backup.restorePrefix is a folder in the bucket: it needs objectStorage.enabled" }}{{- end -}}
{{- if and $v.monitoring.serviceMonitor.enabled (not $v.monitoring.metrics.enabled) -}}{{ fail "monitoring.serviceMonitor needs monitoring.metrics.enabled" }}{{- end -}}
{{- $own := dict "ALLOWED_HOSTS" "exposure.host and netbox.extraHosts" "SECRET_KEY" "netbox.existingSecret" "API_TOKEN_PEPPERS" "netbox.existingSecret" "DATABASE" "database.*" "DATABASES" "database.*" "REDIS" "cache.*" "STORAGES" "media.storage"
  "PLUGINS" "netbox.plugins" "PLUGINS_CONFIG" "netbox.pluginsConfig" "EMAIL" "netbox.smtp" "ADMINS" "netbox.smtp.errorsTo" "METRICS_ENABLED" "monitoring.metrics" "TIME_ZONE" "netbox.timezone" "DEFAULT_LANGUAGE" "netbox.language" "ISOLATED_DEPLOYMENT" "netbox.updateCheck" "RELEASE_CHECK_URL" "netbox.updateCheck"
  "CENSUS_REPORTING_ENABLED" "" "MEDIA_ROOT" "" "SCRIPTS_ROOT" "" "REPORTS_ROOT" "" "BASE_PATH" "" "DEBUG" "" "DEVELOPER" "" "SESSION_COOKIE_SECURE" "" "CSRF_COOKIE_SECURE" "" "CSRF_TRUSTED_ORIGINS" "" "SESSION_FILE_PATH" "" "HTTP_CLIENT_IP_HEADERS" "" "LOGGING" "netbox.jsonLogs" "LOGIN_FORM_HIDDEN" "auth.oidc.only" "LOGIN_REQUIRED" "" -}}
{{- range $k, $_ := $a.config -}}
{{- if hasKey $own $k -}}{{ fail (printf "netbox.config.%s is set by the chart%s" $k (ternary (printf ": use %s" (index $own $k)) "" (ne (index $own $k) ""))) }}{{- end -}}
{{- if regexMatch "^(REMOTE_AUTH_|SOCIAL_AUTH_|AUTH_LDAP_)" $k -}}{{ fail (printf "netbox.config.%s: use auth.*, or netbox.pythonConfig for what auth.* does not have" $k) }}{{- end -}}
{{- if not (regexMatch "^[A-Z][A-Z0-9_]*$" $k) -}}{{ fail (printf "netbox.config.%s: NetBox's settings have names in capital letters" $k) }}{{- end -}}
{{- end -}}
{{- end -}}

{{/* Everything that files/config/configuration.py and the scripts need, without passwords. */}}
{{- define "netbox.settings" -}}
{{- $v := .Values -}}{{- $a := $v.netbox -}}{{- $full := include "common.names.fullname" . -}}{{- $d := $v.database -}}{{- $c := $v.cache -}}{{- $o := $v.objectStorage -}}
{{- $db := dict "name" $d.name "user" $d.user "host" (printf "%s-db" $full) "port" 5432 "sslMode" "disable" -}}
{{- if eq $d.mode "external" }}{{ $db = merge (dict "host" $d.external.host "port" (int $d.external.port) "sslMode" $d.external.sslMode) $db }}{{ end -}}
{{- $cache := dict "host" (printf "%s-cache" $full) "port" 6379 "tls" false "username" "" "database" 0 -}}
{{- if eq $c.mode "external" }}{{ $cache = dict "host" $c.external.host "port" (int $c.external.port) "tls" $c.external.tls "username" $c.external.username "database" (int $c.external.database) }}{{ end -}}
{{- $auth := dict "allowedGroups" list "adminGroups" list "editGroups" list "readGroups" list -}}
{{- if ne $v.auth.type "local" }}{{ $auth = omit (deepCopy (index $v.auth $v.auth.type)) "existingSecret" }}{{ end -}}
{{- if hasKey $auth "port" }}{{ $_ := set $auth "port" (int $auth.port) }}{{ end -}}
{{- $_ := set $auth "type" $v.auth.type -}}
{{- $smtp := dict -}}
{{- if $a.smtp.enabled }}{{ $smtp = dict "host" $a.smtp.host "port" (int $a.smtp.port) "username" $a.smtp.username "from" $a.smtp.from "errorsTo" $a.smtp.errorsTo "security" (ternary (ternary "ssl" "starttls" (eq (int $a.smtp.port) 465)) "none" $a.smtp.tls) }}{{ end -}}
{{- $bucket := dict -}}
{{- if $o.enabled }}{{ $bucket = dict "name" $o.bucket "endpoint" $o.endpoint "region" $o.region "prefix" (default (printf "%s/%s" .Release.Namespace $full) $o.prefix | trimAll "/") }}{{ end -}}
{{- dict "hosts" (prepend $a.extraHosts $v.exposure.host) "timezone" $a.timezone "language" $a.language "updateCheck" $a.updateCheck "jsonLogs" $a.jsonLogs "metrics" $v.monitoring.metrics.enabled "adopt" $a.adoptDatabase "demo" $v.demo.enabled
  "admin" $a.admin "database" $db "cache" $cache "auth" $auth "smtp" $smtp "bucket" $bucket "filesIn" $v.media.storage "pageSeconds" (int $v.requestTimeoutSeconds)
  "plugins" $a.plugins "pluginsConfig" $a.pluginsConfig "config" $a.config "python" $a.pythonConfig | mustToPrettyJson -}}
{{- end -}}

{{/* Changes when the pods must start again. */}}
{{- define "netbox.checksum" -}}
{{ printf "%s%s%s" (include "netbox.settings" .) ((.Files.Glob "files/scripts/*").AsConfig) ((.Files.Glob "files/config/*").AsConfig) | sha256sum }}
{{- end -}}

{{/* Settings of every pod of this chart. */}}
{{- define "netbox.pod" -}}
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

{{/* Labels of the pods. "code": runs NetBox, may reach database and queue. "files": uses the volume with pictures and scripts. */}}
{{- define "netbox.labels" -}}
{{ include "common.labels.selector" (dict "context" .context "component" .component) }}
netbox-code: "true"
{{- if .files }}
netbox-files: "true"
{{- end }}
{{- with .context.Values.commonLabels }}
{{ toYaml . }}
{{- end }}
{{- end -}}

{{/* A volume with ReadWriteOnce is on one node: all pods that use it must go there. */}}
{{- define "netbox.affinity" -}}
{{- $a := deepCopy .Values.affinity -}}
{{- if eq (include "netbox.oneNode" .) "true" -}}
{{- $term := dict "topologyKey" "kubernetes.io/hostname" "labelSelector" (dict "matchLabels" (merge (dict "netbox-files" "true") (include "common.labels.selector" (dict "context" .) | fromYaml))) -}}
{{- $pa := default dict $a.podAffinity -}}
{{- $_ := set $pa "requiredDuringSchedulingIgnoredDuringExecution" (append (default list $pa.requiredDuringSchedulingIgnoredDuringExecution) $term) -}}
{{- $_ := set $a "podAffinity" $pa -}}
{{- end -}}
{{- with $a }}
affinity: {{- toYaml . | nindent 2 }}
{{- end }}
{{- end -}}

{{- define "netbox.container" -}}
image: {{ include "netbox.image" . }}
imagePullPolicy: {{ .Values.image.pullPolicy }}
{{ include "common.security.container" . }}
{{- with .Values.netbox.envFrom }}
envFrom: {{- toYaml . | nindent 2 }}
{{- end }}
{{- end -}}

{{/* How PostgreSQL is reached, for the scripts, pg_dump and psql. NetBox itself has it from settings.json. */}}
{{- define "netbox.dbEnv" -}}
{{- $d := .Values.database -}}{{- $ext := eq $d.mode "external" -}}{{- $e := $d.external -}}
- {name: PGHOST, value: {{ ternary $e.host (printf "%s-db" (include "common.names.fullname" .)) $ext | quote }}}
- {name: PGPORT, value: {{ ternary (int $e.port) 5432 $ext | quote }}}
- {name: PGDATABASE, value: {{ $d.name | quote }}}
- {name: PGUSER, value: {{ $d.user | quote }}}
- {name: PGPASSWORD, valueFrom: {secretKeyRef: {name: {{ include "netbox.dbSecret" . }}, key: db-password}}}
- {name: PGSSLMODE, value: {{ ternary $e.sslMode "disable" $ext }}}
{{- if and $ext (eq $e.sslMode "verify-full") }}
- {name: PGSSLROOTCERT, value: /tmp/ca.pem}
{{- end }}
{{- end -}}

{{- define "netbox.env" -}}
{{ include "netbox.dbEnv" . }}
- {name: PYTHONPATH, value: "/scripts:/etc/netbox"}
- {name: NETBOX_CONFIGURATION, value: configuration}      # by this way NetBox also finds ldap_config.py beside it
- {name: PYTHONDONTWRITEBYTECODE, value: "1"}
- {name: PYTHONUNBUFFERED, value: "1"}
- {name: CHART_CODE, value: {{ include "netbox.code" . | quote }}}
{{- end -}}

{{- define "netbox.mounts" -}}
{{- $v := .Values -}}
- {name: scripts, mountPath: /scripts, readOnly: true}
- {name: settings, mountPath: /config, readOnly: true}
- {name: configuration, mountPath: /etc/netbox, readOnly: true}
- {name: tmp, mountPath: /tmp}
- {name: files, mountPath: /var/lib/netbox}
- {name: keys, mountPath: /secrets/keys, readOnly: true}
- {name: db-password, mountPath: /secrets/database, readOnly: true}
- {name: cache-password, mountPath: /secrets/cache, readOnly: true}
{{- if and $v.netbox.smtp.enabled $v.netbox.smtp.username }}
- {name: smtp-password, mountPath: /secrets/smtp, readOnly: true}
{{- end }}
{{- if or (eq $v.auth.type "oidc") (and (eq $v.auth.type "ldap") $v.auth.ldap.bindDn) }}
- {name: sign-in, mountPath: /secrets/sign-in, readOnly: true}
{{- end }}
{{- if $v.objectStorage.enabled }}
- {name: bucket, mountPath: /secrets/bucket, readOnly: true}
{{- end }}
{{- if $v.trustedCA.existingConfigMap }}
- {name: company-ca, mountPath: /company-ca, readOnly: true}
{{- end }}
{{- end -}}

{{/* Usage: include "netbox.volumes" (dict "context" $ "files" true "demo" false) */}}
{{- define "netbox.volumes" -}}
{{- $ := .context -}}{{- $v := $.Values -}}{{- $full := include "common.names.fullname" $ -}}
- {name: scripts, configMap: {name: {{ $full }}-scripts}}
- {name: settings, configMap: {name: {{ $full }}-config, items: [{key: settings.json, path: settings.json}]}}
- {name: configuration, configMap: {name: {{ $full }}-config, items: [{key: configuration.py, path: configuration.py}, {key: ldap_config.py, path: ldap_config.py}]}}
- {name: tmp, emptyDir: {}}
{{- if and .files (eq $v.media.storage "volume") }}
- {name: files, persistentVolumeClaim: {claimName: {{ $full }}-media}}
{{- else }}
- {name: files, emptyDir: {}}
{{- end }}
- {name: keys, secret: {secretName: {{ include "netbox.secret" $ }}}}
- {name: db-password, secret: {secretName: {{ include "netbox.dbSecret" $ }}, items: [{key: db-password, path: db-password}]}}
- {name: cache-password, secret: {secretName: {{ include "netbox.cacheSecret" $ }}, items: [{key: cache-password, path: cache-password}]}}
{{- if and $v.netbox.smtp.enabled $v.netbox.smtp.username }}
- {name: smtp-password, secret: {secretName: {{ $v.netbox.smtp.existingSecret }}, items: [{key: smtp-password, path: smtp-password}]}}
{{- end }}
{{- if eq $v.auth.type "oidc" }}
- {name: sign-in, secret: {secretName: {{ $v.auth.oidc.existingSecret }}, items: [{key: oidc-client-secret, path: oidc-client-secret}]}}
{{- else if and (eq $v.auth.type "ldap") $v.auth.ldap.bindDn }}
- {name: sign-in, secret: {secretName: {{ $v.auth.ldap.existingSecret }}, items: [{key: ldap-password, path: ldap-password}]}}
{{- end }}
{{- if $v.objectStorage.enabled }}
- {name: bucket, secret: {secretName: {{ $v.objectStorage.existingSecret }}, items: [{key: {{ $v.objectStorage.accessKeyKey }}, path: access-key}, {key: {{ $v.objectStorage.secretKeyKey }}, path: secret-key}]}}
{{- end }}
{{- with $v.trustedCA.existingConfigMap }}
- {name: company-ca, configMap: {name: {{ . }}}}
{{- end }}
{{- if and .demo $v.demo.enabled }}
- {name: demo, secret: {secretName: {{ $full }}-demo}}
{{- end }}
{{- end -}}

{{/* Memory by size: one web process needs about 450 MB, a worker 480 MB. Usage: dict "context" $ "part" "web" */}}
{{- define "netbox.resources" -}}
{{- $v := .context.Values -}}{{- $own := ternary $v.resources $v.worker.resources (eq .part "web") -}}
{{- if $own -}}
{{- toYaml $own -}}
{{- else -}}
{{- $p := index (dict "web" (dict "small" (list "100m" "640Mi" "1536Mi") "medium" (list "500m" "1280Mi" "3Gi") "large" (list "2" "2560Mi" "6Gi"))
  "worker" (dict "small" (list "50m" "512Mi" "1536Mi") "medium" (list "250m" "640Mi" "2Gi") "large" (list "1" "1Gi" "4Gi"))) .part $v.size -}}
requests: {cpu: {{ index $p 0 | quote }}, memory: {{ index $p 1 }}}
limits: {memory: {{ index $p 2 }}}
{{- end -}}
{{- end -}}

{{/* The setup: a Job of its own, and the last step of a restore. */}}
{{- define "netbox.setupStep" -}}
{{- $ := .context -}}
- name: setup
  {{- include "netbox.container" $ | nindent 2 }}
  command: [python, /scripts/setup.py]
  env:
    {{- include "netbox.env" $ | nindent 4 }}
    - {name: WORKER_SECONDS, value: {{ $.Values.worker.terminationGracePeriodSeconds | quote }}}
    {{- if .restore }}
    - {name: AFTER_RESTORE, value: {{ include "netbox.scale" (dict "context" $ "up" true) | quote }}}
    {{- end }}
  resources: {{- toYaml $.Values.setup.resources | nindent 4 }}
  volumeMounts:
    {{- include "netbox.mounts" $ | nindent 4 }}
    {{- if $.Values.demo.enabled }}
    - {name: demo, mountPath: /secrets/demo, readOnly: true}
    {{- end }}
{{- end -}}

{{/* The command that stops or starts NetBox, for messages. */}}
{{- define "netbox.scale" -}}
{{- $ := .context -}}{{- $full := include "common.names.fullname" $ -}}
kubectl scale deployment {{ $full }} --replicas={{ ternary (include "netbox.replicas" $) "0" .up }}; kubectl scale deployment {{ $full }}-worker --replicas={{ ternary (include "netbox.workerReplicas" $) "0" .up }}
{{- end -}}
