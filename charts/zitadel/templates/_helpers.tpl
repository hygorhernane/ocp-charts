{{- define "zit.secret" -}}{{ default (include "common.names.fullname" .) .Values.zitadel.existingSecret }}{{- end -}}
{{- define "zit.dbSecret" -}}{{ ternary .Values.database.external.existingSecret (printf "%s-db" (include "common.names.fullname" .)) (eq .Values.database.mode "external") }}{{- end -}}
{{- define "zit.service" -}}http://{{ include "common.names.fullname" . }}:8080{{- end -}}
{{- define "zit.cronName" -}}{{ include "common.names.fullname" . | trunc 43 | trimSuffix "-" }}{{- end -}}
{{- define "zit.dbImage" -}}{{ include "common.images.image" (dict "image" .Values.database.image "context" $) }}{{- end -}}

{{/* What the database was set up for. The pods wait until the setup has written this name into the database. */}}
{{- define "zit.setupFor" -}}
{{- $d := .Values.database -}}
{{- list (include "common.images.image" (dict "image" .Values.image "context" $)) .Values.exposure.host $d.mode $d.name (ternary $d.external.host "" (eq $d.mode "external")) | toJson | sha256sum | trunc 16 -}}
{{- end -}}

{{- define "zit.validate" -}}
{{- $v := .Values -}}{{- $a := $v.zitadel -}}{{- $full := include "common.names.fullname" . -}}{{- $db := printf "%s-db" $full -}}{{- $ns := .Release.Namespace -}}
{{- include "common.validate.required" (dict "value" $v.exposure.host "name" "exposure.host" "hint" "the public name, also with exposure.type=none: ZITADEL answers only to this name") -}}
{{- include "common.validate.required" (dict "value" $a.admin.email "name" "zitadel.admin.email" "hint" "the first administrator signs in with it") -}}
{{- if and $a.adoptDatabase (or (eq $v.database.mode "bundled") (not $a.existingSecret)) -}}{{ fail "zitadel.adoptDatabase is for a database that another ZITADEL used: it needs database.mode=external, and zitadel.existingSecret with that ZITADEL's master key" }}{{- end -}}
{{- if $a.smtp.enabled -}}
{{- include "common.validate.required" (dict "value" $a.smtp.host "name" "zitadel.smtp.host" "hint" "address of your mail server") -}}
{{- include "common.validate.required" (dict "value" $a.smtp.from "name" "zitadel.smtp.from" "hint" "the sender's address") -}}
{{- if and $a.smtp.username (not $a.smtp.existingSecret) -}}{{ fail "zitadel.smtp.existingSecret is required with a username: a Secret with the key smtp-password" }}{{- end -}}
{{- if and $a.smtp.username (not $a.smtp.tls) -}}{{ fail "zitadel.smtp.tls=false would send the mail password readable through the network" }}{{- end -}}
{{- else if $a.registration -}}{{ fail "zitadel.registration needs zitadel.smtp: without a confirmation by mail everybody could claim any address" }}
{{- end -}}
{{- if and $v.demo.enabled $a.requireMfa -}}{{ fail "demo.enabled and zitadel.requireMfa do not go together: the example people have only a password" }}{{- end -}}
{{- /* The Secret with the master key is made only once. If it is gone while the data is still there, a new one would be the end of the data. */ -}}
{{- if and (not $a.existingSecret) (not (lookup "v1" "Secret" $ns $full)) (or (lookup "v1" "PersistentVolumeClaim" $ns (printf "data-%s-0" $db)) (lookup "v1" "PersistentVolumeClaim" $ns (printf "%s-backup" $full))) -}}
{{- fail (printf "the Secret %s with the master key is gone, but the data that it opens is still here. Nothing was changed. Bring the Secret back from your safe copy. Only if that data may be lost: delete the volume claims data-%s-0 and %s-backup first" $full $db $full) -}}
{{- end -}}
{{- if eq $v.database.mode "external" -}}
{{- include "common.validate.required" (dict "value" $v.database.external.host "name" "database.external.host" "hint" "address of your PostgreSQL server") -}}
{{- include "common.validate.required" (dict "value" $v.database.external.existingSecret "name" "database.external.existingSecret" "hint" "a Secret with the key db-password") -}}
{{- if lookup "apps/v1" "StatefulSet" $ns $db -}}{{ fail (printf "your people and applications are in the chart's own database, and database.mode=external would leave them behind. Copy them first (README, Move to another database), then: kubectl delete statefulset %s" $db) }}{{- end -}}
{{- end -}}
{{- if and $v.backup.enabled (not $v.persistence.backup.enabled) (not $v.objectStorage.enabled) -}}{{ fail "backup.enabled needs a place that stays: persistence.backup.enabled or objectStorage.enabled" }}{{- end -}}
{{- if $v.objectStorage.enabled -}}
{{- if not $v.backup.enabled -}}{{ fail "objectStorage is for the backups: set backup.enabled too" }}{{- end -}}
{{- include "common.validate.required" (dict "value" $v.objectStorage.bucket "name" "objectStorage.bucket" "hint" "the bucket for the backups") -}}
{{- include "common.validate.required" (dict "value" $v.objectStorage.existingSecret "name" "objectStorage.existingSecret" "hint" "a Secret with the two keys of the bucket") -}}
{{- end -}}
{{- if and $v.monitoring.serviceMonitor.enabled (not $v.monitoring.metrics.enabled) -}}{{ fail "monitoring.serviceMonitor needs monitoring.metrics.enabled" }}{{- end -}}
{{- $own := dict "ZITADEL_MASTERKEY" "zitadel.existingSecret" "ZITADEL_PORT" "" "ZITADEL_SYSTEMAPIUSERS" "" "ZITADEL_METRICS_TYPE" "monitoring.metrics" "ZITADEL_DEFAULTINSTANCE_FEATURES_LOGINV2_REQUIRED" "" "ZITADEL_LOG_LEVEL" "zitadel.logLevel" "ZITADEL_LOG_FORMATTER_FORMAT" "zitadel.jsonLogs" "ZITADEL_INSTRUMENTATION_LOG_FORMAT" "zitadel.jsonLogs" "ZITADEL_DEFAULTINSTANCE_LOGINPOLICY_ALLOWREGISTER" "zitadel.registration" "ZITADEL_DEFAULTINSTANCE_LOGINPOLICY_FORCEMFA" "zitadel.requireMfa" "ZITADEL_DEFAULTINSTANCE_LOGINPOLICY_IGNOREUNKNOWNUSERNAMES" "zitadel.hideUnknownUsers" "ZITADEL_DEFAULTINSTANCE_LOCKOUTPOLICY_MAXPASSWORDATTEMPTS" "zitadel.lockAfter" -}}
{{- range $k, $_ := $a.config -}}
{{- if hasKey $own $k -}}{{ fail (printf "zitadel.config.%s is set by the chart%s" $k (ternary (printf ": use the option %s" (index $own $k)) "" (ne (index $own $k) ""))) }}{{- end -}}
{{- if regexMatch "^ZITADEL_(EXTERNAL|TLS_|DATABASE_POSTGRES_(HOST|PORT|DATABASE|USER|ADMIN|DSN)|FIRSTINSTANCE_ORG_HUMAN|DEFAULTINSTANCE_SMTP|INSTRUMENTATION_TRACE)" $k -}}{{ fail (printf "zitadel.config.%s is set by the chart: use its own option" $k) }}{{- end -}}
{{- end -}}
{{- end -}}

{{/* Settings of every pod of this chart, except the database. */}}
{{- define "zit.pod" -}}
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

{{- define "zit.tools" -}}
image: {{ include "common.images.image" (dict "image" .Values.tools.image "context" $) }}
imagePullPolicy: {{ .Values.tools.image.pullPolicy }}
{{ include "common.security.container" . }}
resources:
  requests: {cpu: 10m, memory: 48Mi}
  limits: {memory: 256Mi}
{{- end -}}

{{- define "zit.toolsEnv" -}}
- {name: PYTHONDONTWRITEBYTECODE, value: "1"}
- {name: PYTHONUNBUFFERED, value: "1"}
- {name: SERVER, value: {{ include "zit.service" . | quote }}}
- {name: HOST, value: {{ .Values.exposure.host | quote }}}
{{- end -}}

{{/* How PostgreSQL is reached, for pg_dump, psql and guard.sh. */}}
{{- define "zit.dbEnv" -}}
{{- $d := .Values.database -}}{{- $ext := eq $d.mode "external" -}}{{- $e := $d.external -}}
- {name: PGHOST, value: {{ ternary $e.host (printf "%s-db" (include "common.names.fullname" .)) $ext | quote }}}
- {name: PGPORT, value: {{ ternary (int $e.port) 5432 $ext | quote }}}
- {name: PGDATABASE, value: {{ $d.name | quote }}}
- {name: PGUSER, value: {{ $d.user | quote }}}
- {name: PGPASSWORD, valueFrom: {secretKeyRef: {name: {{ include "zit.dbSecret" . }}, key: db-password}}}
- {name: PGSSLMODE, value: {{ ternary $e.sslMode "disable" $ext }}}
{{- if and $ext (eq $e.sslMode "verify-full") }}
- {name: PGSSLROOTCERT, value: {{ ternary "/prepared/ca.pem" "/etc/pki/ca-trust/extracted/pem/tls-ca-bundle.pem" (ne .Values.trustedCA.existingConfigMap "") }}}
{{- end }}
{{- end -}}

{{/* First step of every pod: checks the keys of the Secret and lays out what the others need. */}}
{{- define "zit.prepareStep" -}}
- name: prepare
  {{- include "zit.tools" . | nindent 2 }}
  command: [python3, /scripts/prepare.py]
  env: {{- include "zit.toolsEnv" . | nindent 4 }}
  volumeMounts:
    - {name: scripts, mountPath: /scripts, readOnly: true}
    - {name: prepared, mountPath: /prepared}
    - {name: keys, mountPath: /secrets, readOnly: true}
    {{- if .Values.trustedCA.existingConfigMap }}
    - {name: company-ca, mountPath: /company-ca, readOnly: true}
    {{- end }}
{{- end -}}

{{/* A step with the database's own tools: guard.sh begin | done | wait. */}}
{{- define "zit.guardStep" -}}
{{- $ := .context -}}
- name: {{ .name }}
  image: {{ include "zit.dbImage" $ }}
  imagePullPolicy: {{ $.Values.database.image.pullPolicy }}
  {{- include "common.security.container" $ | nindent 2 }}
  command: [bash, /scripts/guard.sh, {{ .do }}]
  env:
    {{- include "zit.dbEnv" $ | nindent 4 }}
    - {name: SETUP_FOR, value: {{ include "zit.setupFor" $ | quote }}}
    - {name: ADOPT, value: {{ $.Values.zitadel.adoptDatabase | quote }}}
    - {name: SECRET, value: {{ include "zit.secret" $ }}}
  resources:
    requests: {cpu: 10m, memory: 32Mi}
    limits: {memory: 128Mi}
  volumeMounts:
    - {name: scripts, mountPath: /scripts, readOnly: true}
    - {name: prepared, mountPath: /prepared, readOnly: true}
    - {name: tmp, mountPath: /tmp}
{{- end -}}

{{/* A step with ZITADEL itself. */}}
{{- define "zit.zitadelStep" -}}
{{- $ := .context -}}
- name: {{ .name }}
  image: {{ include "common.images.image" (dict "image" $.Values.image "context" $) }}
  imagePullPolicy: {{ $.Values.image.pullPolicy }}
  {{- include "common.security.container" $ | nindent 2 }}
  args: {{ .args | toJson }}
  env:
    {{- include "zit.env" $ | nindent 4 }}
    {{- if .first }}
    {{- include "zit.firstEnv" $ | nindent 4 }}
    {{- end }}
  {{- with $.Values.zitadel.envFrom }}
  envFrom: {{- toYaml . | nindent 4 }}
  {{- end }}
  resources:
    requests: {cpu: 50m, memory: 128Mi}
    limits: {memory: 1Gi}
  volumeMounts:
    - {name: prepared, mountPath: /prepared, readOnly: true}
    - {name: tmp, mountPath: /tmp}
{{- end -}}

{{/* From an empty or older database to one that this version can use. The same steps run after an installation, an update and a restore. */}}
{{- define "zit.setupSteps" -}}
{{ include "zit.guardStep" (dict "context" . "name" "check-master-key" "do" "begin") }}
{{ include "zit.zitadelStep" (dict "context" . "name" "tables" "args" (list "init" "zitadel")) }}
# Frees a setup that was killed half-way; without one it does nothing.
{{ include "zit.zitadelStep" (dict "context" . "name" "unlock" "args" (list "setup" "cleanup")) }}
{{ include "zit.zitadelStep" (dict "context" . "name" "setup" "first" true "args" (list "setup" "--masterkeyFile" "/prepared/masterkey" "--tlsMode" "external" "--init-projections=true")) }}
{{- end -}}

{{- define "zit.setupVolumes" -}}
- {name: scripts, configMap: {name: {{ include "common.names.fullname" . }}-scripts}}
- {name: prepared, emptyDir: {medium: Memory, sizeLimit: 8Mi}}
- {name: tmp, emptyDir: {}}
- {name: keys, secret: {secretName: {{ include "zit.secret" . }}, items: [{key: masterkey, path: masterkey}, {key: system-key, path: system-key}]}}
{{- with .Values.trustedCA.existingConfigMap }}
- {name: company-ca, configMap: {name: {{ . }}}}
{{- end }}
{{- end -}}

{{/* ZITADEL's settings by their own names. */}}
{{- define "zit.env" -}}
{{- $v := .Values -}}{{- $a := $v.zitadel -}}{{- $d := $v.database -}}{{- $ext := eq $d.mode "external" -}}
- {name: ZITADEL_DATABASE_POSTGRES_USER_PASSWORD, valueFrom: {secretKeyRef: {name: {{ include "zit.dbSecret" . }}, key: db-password}}}
{{- $e := dict "ZITADEL_PORT" 8080 "ZITADEL_EXTERNALDOMAIN" $v.exposure.host "ZITADEL_EXTERNALPORT" 443 "ZITADEL_EXTERNALSECURE" true "ZITADEL_TLS_ENABLED" false
  "ZITADEL_DATABASE_POSTGRES_HOST" (ternary $d.external.host (printf "%s-db" (include "common.names.fullname" .)) $ext) "ZITADEL_DATABASE_POSTGRES_PORT" (ternary (int $d.external.port) 5432 $ext)
  "ZITADEL_DATABASE_POSTGRES_DATABASE" $d.name "ZITADEL_DATABASE_POSTGRES_USER_USERNAME" $d.user "ZITADEL_DATABASE_POSTGRES_USER_SSL_MODE" (ternary $d.external.sslMode "disable" $ext)
  "ZITADEL_SYSTEMAPIUSERS" (dict "chart" (dict "Path" "/prepared/system.pem" "Memberships" (list (dict "MemberType" "System" "Roles" (list "SYSTEM_OWNER" "IAM_OWNER" "ORG_OWNER")))) | toJson)
  "ZITADEL_METRICS_TYPE" (ternary "otel" "none" $v.monitoring.metrics.enabled) "ZITADEL_TELEMETRY_ENABLED" false "ZITADEL_MACHINE_IDENTIFICATION_WEBHOOK_ENABLED" false
  "ZITADEL_LOG_LEVEL" $a.logLevel "ZITADEL_LOG_FORMATTER_FORMAT" (ternary "json" "text" $a.jsonLogs) "ZITADEL_INSTRUMENTATION_LOG_FORMAT" (ternary "json" "text" $a.jsonLogs) "ZITADEL_SERVICEPING_ENABLED" false
  "ZITADEL_DEFAULTINSTANCE_FEATURES_LOGINV2_REQUIRED" false "ZITADEL_DEFAULTINSTANCE_LOGINPOLICY_ALLOWREGISTER" $a.registration "ZITADEL_DEFAULTINSTANCE_LOGINPOLICY_FORCEMFA" $a.requireMfa
  "ZITADEL_DEFAULTINSTANCE_LOGINPOLICY_IGNOREUNKNOWNUSERNAMES" $a.hideUnknownUsers "ZITADEL_DEFAULTINSTANCE_LOCKOUTPOLICY_MAXPASSWORDATTEMPTS" (int $a.lockAfter) -}}
{{- if $v.trustedCA.existingConfigMap }}{{ $_ := set $e "SSL_CERT_FILE" "/prepared/ca.pem" }}{{ if $ext }}{{ $_ := set $e "ZITADEL_DATABASE_POSTGRES_USER_SSL_ROOTCERT" "/prepared/ca.pem" }}{{ end }}{{ end -}}
{{- with $v.tracing.otlp.endpoint }}{{ $e = merge $e (dict "ZITADEL_INSTRUMENTATION_TRACE_EXPORTER_TYPE" "grpc" "ZITADEL_INSTRUMENTATION_TRACE_EXPORTER_ENDPOINT" (regexReplaceAll "^https?://" . "") "ZITADEL_INSTRUMENTATION_TRACE_EXPORTER_INSECURE" (hasPrefix "http://" .) "ZITADEL_INSTRUMENTATION_TRACE_FRACTION" $v.tracing.otlp.fraction "ZITADEL_INSTRUMENTATION_SERVICENAME" (include "common.names.fullname" $)) }}{{ end -}}
{{- $e = mergeOverwrite $e (deepCopy $a.config) -}}
{{- range $k := keys $e | sortAlpha }}{{ $x := index $e $k }}{{ if not (kindIs "string" $x) }}{{ $x = toJson $x }}{{ end }}{{ if ne $x "" }}
- {name: {{ $k }}, value: {{ $x | quote }}}
{{- end }}{{ end }}
{{- end -}}

{{/* Only for the setup: the first organisation and its administrator. */}}
{{- define "zit.firstEnv" -}}
{{- $a := .Values.zitadel -}}
- {name: ZITADEL_FIRSTINSTANCE_ORG_HUMAN_PASSWORD, valueFrom: {secretKeyRef: {name: {{ include "zit.secret" . }}, key: admin-password}}}
{{- $e := dict "INSTANCENAME" $a.organization "DEFAULTLANGUAGE" $a.language "ORG_NAME" $a.organization "ORG_HUMAN_USERNAME" $a.admin.email "ORG_HUMAN_EMAIL_ADDRESS" $a.admin.email "ORG_HUMAN_EMAIL_VERIFIED" "true"
  "ORG_HUMAN_FIRSTNAME" $a.admin.firstName "ORG_HUMAN_LASTNAME" $a.admin.lastName "ORG_HUMAN_PREFERREDLANGUAGE" $a.language "ORG_HUMAN_PASSWORDCHANGEREQUIRED" "true" -}}
{{- range $k := keys $e | sortAlpha }}
- {name: ZITADEL_FIRSTINSTANCE_{{ $k }}, value: {{ index $e $k | quote }}}
{{- end }}
{{- end -}}

{{- define "zit.resources" -}}
{{- if .Values.resources -}}
{{- toYaml .Values.resources -}}
{{- else -}}
{{- $p := index (dict "small" (list "100m" "192Mi" "1Gi") "medium" (list "500m" "512Mi" "2Gi") "large" (list "2" "1Gi" "4Gi")) .Values.size -}}
requests: {cpu: {{ index $p 0 | quote }}, memory: {{ index $p 1 }}}
limits: {memory: {{ index $p 2 }}}
{{- end -}}
{{- end -}}

{{- define "zit.backupEnv" -}}
{{- $o := .Values.objectStorage -}}
{{ include "zit.toolsEnv" . }}
- {name: NAME, value: {{ include "common.names.fullname" . }}}
- {name: REPLICAS, value: {{ ternary (int .Values.ha.replicas) 1 .Values.ha.enabled | quote }}}
- {name: APP, value: "ZITADEL {{ .Chart.AppVersion }}"}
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

{{/* A pod that talks to the running ZITADEL with the chart's own key: rules, demo, rescue, helm test. */}}
{{- define "zit.talk" -}}
{{- $ := .context -}}{{- $a := $.Values.zitadel -}}{{- $full := include "common.names.fullname" $ -}}
{{ include "zit.pod" $ }}
containers:
  - name: {{ .name }}
    {{- include "zit.tools" $ | nindent 4 }}
    command: [python3, /scripts/{{ .run }}]
    env:
      {{- include "zit.toolsEnv" $ | nindent 6 }}
      - {name: DEMO, value: {{ $.Values.demo.enabled | quote }}}
      - {name: ADMIN, value: {{ $a.admin.email | quote }}}
      - {name: METRICS, value: {{ $.Values.monitoring.metrics.enabled | quote }}}
      - {name: RULES, value: {{ dict "registration" $a.registration "requireMfa" $a.requireMfa "hideUnknownUsers" $a.hideUnknownUsers "lockAfter" (int $a.lockAfter) | toJson | quote }}}
      - {name: SMTP, value: {{ omit $a.smtp "existingSecret" | toJson | quote }}}
    volumeMounts:
      - {name: scripts, mountPath: /scripts, readOnly: true}
      - {name: secrets, mountPath: /secrets, readOnly: true}
volumes:
  - {name: scripts, configMap: {name: {{ $full }}-scripts}}
  - name: secrets
    projected:
      sources:
        - secret: {name: {{ include "zit.secret" $ }}, items: [{key: system-key, path: system-key}{{ if .password }}, {key: admin-password, path: admin-password}{{ end }}]}
        {{- if $.Values.demo.enabled }}
        - secret: {name: {{ $full }}-demo}
        {{- end }}
        {{- if and $a.smtp.enabled $a.smtp.username }}
        - secret: {name: {{ $a.smtp.existingSecret }}, items: [{key: smtp-password, path: smtp-password}]}
        {{- end }}
{{- end -}}

{{- define "zit.setupPod" -}}
restartPolicy: OnFailure
{{ include "zit.pod" . }}
initContainers:
  {{- include "zit.prepareStep" . | nindent 2 }}
  {{- include "zit.setupSteps" . | nindent 2 }}
containers:
  {{- include "zit.guardStep" (dict "context" . "name" "ready" "do" "done") | nindent 2 }}
volumes: {{- include "zit.setupVolumes" . | nindent 2 }}
{{- end -}}
