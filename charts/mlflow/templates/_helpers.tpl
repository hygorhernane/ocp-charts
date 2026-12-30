{{- define "mlf.secret" -}}{{ default (include "common.names.fullname" .) .Values.mlflow.existingSecret }}{{- end -}}
{{- define "mlf.dbSecret" -}}{{ ternary .Values.database.external.existingSecret (printf "%s-db" (include "common.names.fullname" .)) (eq .Values.database.mode "external") }}{{- end -}}
{{- define "mlf.oidc" -}}{{ if eq .Values.auth.type "oidc" }}true{{ end }}{{- end -}}
{{- define "mlf.hasCa" -}}{{ if or .Values.trustedCA.existingConfigMap .Values.trustedCA.openshift }}true{{ end }}{{- end -}}
{{- define "mlf.caFile" -}}{{ ternary "/ca/ca.pem" "/etc/pki/ca-trust/extracted/pem/tls-ca-bundle.pem" (eq (include "mlf.hasCa" .) "true") }}{{- end -}}
{{- define "mlf.url" -}}
{{- if .Values.exposure.host -}}{{ ternary "https" "http" .Values.exposure.tls.enabled }}://{{ .Values.exposure.host }}
{{- else -}}http://{{ include "common.names.fullname" . }}:5000{{- end -}}
{{- end -}}
{{- define "mlf.dbUri" -}}
{{- $d := .Values.database -}}{{- $h := ternary (printf "%s:%d" $d.external.host (int $d.external.port)) (printf "%s-db:5432" (include "common.names.fullname" .)) (eq $d.mode "external") -}}
postgresql://{{ $d.user | urlquery }}@{{ $h }}/{{ $d.name | urlquery }}
{{- end -}}

{{- define "mlf.validate" -}}
{{- $v := .Values -}}{{- $o := $v.auth.oidc -}}{{- $s := $v.objectStorage -}}
{{- if and (ne $v.exposure.type "none") (not $v.exposure.host) -}}{{ fail "exposure.host is required: MLflow only answers to names that it knows (or set exposure.type=none)" }}{{- end -}}
{{- if eq $v.database.mode "external" -}}
{{- include "common.validate.required" (dict "value" $v.database.external.host "name" "database.external.host" "hint" "address of your PostgreSQL server") -}}
{{- include "common.validate.required" (dict "value" $v.database.external.existingSecret "name" "database.external.existingSecret" "hint" "a Secret with the key db-password") -}}
{{- end -}}
{{- if include "mlf.oidc" . -}}
{{- include "common.validate.required" (dict "value" $v.exposure.host "name" "exposure.host" "hint" "the sign-in service sends people back to this name") -}}
{{- include "common.validate.required" (dict "value" $o.issuer "name" "auth.oidc.issuer" "hint" "address of your sign-in service") -}}
{{- include "common.validate.required" (dict "value" $o.existingSecret "name" "auth.oidc.existingSecret" "hint" "a Secret with the key oidc-client-secret") -}}
{{- range concat $o.adminGroups $o.allowedGroups }}{{ if contains "," . }}{{ fail (printf "auth.oidc: the group %q has a comma in its name, which oauth2-proxy uses between groups" .) }}{{ end }}{{ end -}}
{{- end -}}
{{- $n := dict $v.auth.adminUser 1 -}}
{{- range $v.auth.accounts -}}
{{- if hasKey $n .name }}{{ fail (printf "auth.accounts: the name %q is there twice, or is the administrator's" .name) }}{{ end }}{{ $_ := set $n .name 1 -}}
{{- end -}}
{{- if $s.enabled -}}
{{- include "common.validate.required" (dict "value" $s.bucket "name" "objectStorage.bucket" "hint" "name of the bucket") -}}
{{- if and (not $s.existingSecret) (not $v.serviceAccount.annotations) -}}{{ fail "objectStorage.existingSecret is required: a Secret with the two keys of the bucket (or give the ServiceAccount a role with serviceAccount.annotations)" }}{{- end -}}
{{- end -}}
{{- if $v.ha.enabled -}}
{{- if and (not $s.enabled) (ne $v.persistence.artifacts.accessMode "ReadWriteMany") -}}{{ fail "ha.enabled: several pods need the same files. Set objectStorage.enabled=true, or persistence.artifacts.accessMode=ReadWriteMany with a storage class that can do it" }}{{- end -}}
{{- if $v.mlflow.jobs -}}{{ fail "mlflow.jobs works with one pod only: set ha.enabled=false" }}{{- end -}}
{{- end -}}
{{- if and $v.monitoring.dashboards.enabled (not $v.monitoring.serviceMonitor.enabled) -}}{{ fail "monitoring.dashboards needs monitoring.serviceMonitor.enabled=true: it shows MLflow's own numbers" }}{{- end -}}
{{- end -}}

{{/* All accounts that the chart keeps. */}}
{{- define "mlf.accounts" -}}
{{- $l := list (dict "name" .Values.auth.adminUser "admin" true) -}}
{{- range .Values.auth.accounts }}{{ $l = append $l (dict "name" .name "admin" (default false .admin)) }}{{ end -}}
{{- toJson $l -}}
{{- end -}}

{{- define "mlf.dbEnv" -}}
{{- $d := .Values.database -}}
- {name: MLFLOW_BACKEND_STORE_URI, value: {{ include "mlf.dbUri" . | quote }}}      # the password is not part of it
- {name: PGPASSWORD, valueFrom: {secretKeyRef: {name: {{ include "mlf.dbSecret" . }}, key: db-password}}}
- {name: PGAPPNAME, value: mlflow}
{{- if eq $d.mode "external" }}
- {name: PGSSLMODE, value: {{ $d.external.sslMode }}}
- {name: PGSSLROOTCERT, value: {{ include "mlf.caFile" . }}}
{{- end }}
{{- end -}}

{{- define "mlf.env" -}}
{{- $v := .Values -}}{{- $s := $v.objectStorage -}}{{- $sec := include "mlf.secret" . -}}{{- $full := include "common.names.fullname" . -}}{{- $ns := .Release.Namespace -}}
{{ include "mlf.dbEnv" . }}
- {name: POD_IP, valueFrom: {fieldRef: {fieldPath: status.podIP}}}
- {name: PYTHONPATH, value: /config}
- {name: MLFLOW_AUTH_CONFIG_PATH, value: /config/auth.ini}
- {name: MLFLOW_AUTH_ADMIN_USERNAME, value: {{ $v.auth.adminUser | quote }}}
- {name: MLFLOW_AUTH_ADMIN_PASSWORD, valueFrom: {secretKeyRef: {name: {{ $sec }}, key: admin-password}}}
- {name: MLFLOW_FLASK_SERVER_SECRET_KEY, valueFrom: {secretKeyRef: {name: {{ $sec }}, key: server-key}}}
- {name: MLFLOW_CRYPTO_KEK_PASSPHRASE, valueFrom: {secretKeyRef: {name: {{ $sec }}, key: encryption-key}}}
{{- if $v.monitoring.serviceMonitor.enabled }}
- {name: CHART_METRICS_PASSWORD, valueFrom: {secretKeyRef: {name: {{ $sec }}, key: metrics-password}}}
{{- end }}
{{- if include "mlf.oidc" . }}
- {name: CHART_PROXY_PASSWORD, valueFrom: {secretKeyRef: {name: {{ $sec }}, key: proxy-password}}}
- {name: CHART_ADMIN_GROUPS, value: {{ $v.auth.oidc.adminGroups | toJson | quote }}}
{{- end }}
{{- $h := list "localhost:5000" "127.0.0.1:5000" "$(POD_IP):5000" "[$(POD_IP)]:5000" -}}
{{- range $x := list $full (printf "%s.%s" $full $ns) (printf "%s.%s.svc" $full $ns) (printf "%s.%s.svc.cluster.local" $full $ns) }}{{ $h = concat $h (list $x (printf "%s:5000" $x)) }}{{ end -}}
{{- with $v.exposure.host }}{{ $h = append $h . }}{{ end -}}
{{- $e := dict "MLFLOW_SERVER_ALLOWED_HOSTS" (concat $h $v.mlflow.allowedHosts | join ",") "MLFLOW_SERVER_CORS_ALLOWED_ORIGINS" (include "mlf.url" .) "MLFLOW_SERVER_ENABLE_JOB_EXECUTION" $v.mlflow.jobs
  "MLFLOW_BASIC_AUTH_FAIL_CLOSED" true "MLFLOW_DISABLE_TELEMETRY" true "MPLCONFIGDIR" "/tmp/matplotlib" "GIT_PYTHON_REFRESH" "quiet" -}}
{{- if $s.enabled }}
{{- $e = merge $e (dict "MLFLOW_ARTIFACTS_DESTINATION" (printf "s3://%s/%s" $s.bucket (trimAll "/" $s.prefix) | trimSuffix "/") "AWS_DEFAULT_REGION" $s.region "MLFLOW_S3_ENDPOINT_URL" $s.endpoint) }}
{{- if include "mlf.hasCa" . }}{{ $_ := set $e "AWS_CA_BUNDLE" (include "mlf.caFile" .) }}{{ end }}
{{- if $s.existingSecret }}
- {name: AWS_ACCESS_KEY_ID, valueFrom: {secretKeyRef: {name: {{ $s.existingSecret }}, key: {{ $s.accessKeyKey }}}}}
- {name: AWS_SECRET_ACCESS_KEY, valueFrom: {secretKeyRef: {name: {{ $s.existingSecret }}, key: {{ $s.secretKeyKey }}}}}
{{- end }}
{{- else }}{{ $_ := set $e "MLFLOW_ARTIFACTS_DESTINATION" "/artifacts" }}{{ end -}}
{{- range $k, $x := $v.mlflow.config }}{{ $_ := set $e $k $x }}{{ end -}}
{{- range $k := keys $e | sortAlpha }}{{ $x := index $e $k }}{{ if not (kindIs "string" $x) }}{{ $x = toJson $x }}{{ end }}{{ if ne $x "" }}
- {name: {{ $k }}, value: {{ $x | quote }}}
{{- end }}{{ end }}
{{- end -}}

{{/* Usage: include "mlf.container" (dict "context" $ "run" "setup"); without run: the server itself. */}}
{{- define "mlf.container" -}}
image: {{ include "common.images.image" (dict "image" .context.Values.image "context" .context) }}
imagePullPolicy: {{ .context.Values.image.pullPolicy }}
{{ include "common.security.container" .context }}
{{- if .run }}
command: [/opt/venv/bin/python, /config/{{ .run }}.py]
{{- end }}
{{- end -}}

{{- define "mlf.mounts" -}}
- {name: tmp, mountPath: /tmp}
- {name: config, mountPath: /config, readOnly: true}
{{- if include "mlf.hasCa" . }}
- {name: ca, mountPath: /ca}
- {name: ca-sources, mountPath: /ca-sources, readOnly: true}
{{- end }}
{{- end -}}

{{- define "mlf.pod" -}}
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

{{/* Server processes, processors, memory asked for and at most, in Mi. The background jobs are eight more processes. */}}
{{- define "mlf.preset" -}}
{{- $p := index (dict "small" (list 2 "250m" 768 1536) "medium" (list 4 "1" 1536 3072) "large" (list 8 "2" 3072 6144)) .Values.size -}}{{- $j := .Values.mlflow.jobs -}}
{{- list (index $p 0) (index $p 1) (printf "%dMi" (add (index $p 2) (ternary 1536 0 $j))) (printf "%dMi" (add (index $p 3) (ternary 3072 0 $j))) | toJson -}}
{{- end -}}
{{- define "mlf.resources" -}}
{{- $p := include "mlf.preset" . | fromJsonArray -}}
{{- if .Values.resources }}
{{- toYaml .Values.resources }}
{{- else -}}
requests: {cpu: {{ index $p 1 | quote }}, memory: {{ index $p 2 }}}
limits: {memory: {{ index $p 3 }}}
{{- end }}
{{- end -}}
