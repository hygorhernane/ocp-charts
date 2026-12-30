{{- define "airflow.url" -}}
{{- if .Values.airflow.url -}}{{ trimSuffix "/" .Values.airflow.url }}
{{- else if .Values.exposure.host -}}{{ ternary "https" "http" .Values.exposure.tls.enabled }}://{{ .Values.exposure.host }}
{{- else -}}http://{{ include "common.names.fullname" . }}:{{ .Values.service.port }}
{{- end -}}
{{- end -}}
{{- define "airflow.secret" -}}{{ default (include "common.names.fullname" .) .Values.airflow.existingSecret }}{{- end -}}
{{- define "airflow.adminSecret" -}}{{ default (include "common.names.fullname" .) .Values.airflow.admin.existingSecret }}{{- end -}}
{{- define "airflow.dbSecret" -}}{{ ternary .Values.database.external.existingSecret (include "common.names.fullname" .) (eq .Values.database.mode "external") }}{{- end -}}
{{- define "airflow.cacheSecret" -}}{{ ternary .Values.cache.external.existingSecret (include "common.names.fullname" .) (eq .Values.cache.mode "external") }}{{- end -}}
{{/* true when a part keeps its task logs on a volume of its own */}}
{{- define "airflow.logVolume" -}}
{{- if not .context.Values.objectStorage.enabled -}}
{{- if or (eq .part "triggerer") (eq .part "worker") (and (eq .part "scheduler") (eq .context.Values.executor "local")) -}}true{{- end -}}
{{- end -}}
{{- end -}}

{{- define "airflow.validate" -}}
{{- $v := .Values -}}
{{- if and (ne $v.exposure.type "none") (not $v.exposure.host) (not $v.airflow.url) -}}
{{- fail "exposure.host is required: Airflow must know its public address (or set exposure.type=none)" -}}
{{- end -}}
{{- if and (eq $v.executor "kubernetes") (not $v.objectStorage.enabled) -}}
{{- fail "executor=kubernetes needs objectStorage.enabled: a finished pod takes the log of its task with it" -}}
{{- end -}}
{{- if $v.objectStorage.enabled -}}
{{- include "common.validate.required" (dict "value" $v.objectStorage.bucket "name" "objectStorage.bucket" "hint" "the bucket for the task logs") -}}
{{- include "common.validate.required" (dict "value" $v.objectStorage.existingSecret "name" "objectStorage.existingSecret" "hint" "a Secret with the access key and the secret key") -}}
{{- end -}}
{{- if eq $v.auth.type "oidc" -}}
{{- include "common.validate.required" (dict "value" $v.auth.oidc.issuer "name" "auth.oidc.issuer" "hint" "the address of the sign-in service") -}}
{{- include "common.validate.required" (dict "value" $v.auth.oidc.existingSecret "name" "auth.oidc.existingSecret" "hint" "a Secret with the key oidc-client-secret") -}}
{{- if not $v.auth.oidc.adminGroups -}}{{ fail "auth.oidc.adminGroups is required: without it nobody can administer Airflow" }}{{- end -}}
{{- end -}}
{{- if eq $v.database.mode "external" -}}
{{- include "common.validate.required" (dict "value" $v.database.external.host "name" "database.external.host" "hint" "address of your PostgreSQL server") -}}
{{- include "common.validate.required" (dict "value" $v.database.external.existingSecret "name" "database.external.existingSecret" "hint" "Secret with the key db-password") -}}
{{- end -}}
{{- if and (eq $v.executor "celery") (eq $v.cache.mode "external") -}}
{{- include "common.validate.required" (dict "value" $v.cache.external.host "name" "cache.external.host" "hint" "address of your Valkey or Redis server") -}}
{{- include "common.validate.required" (dict "value" $v.cache.external.existingSecret "name" "cache.external.existingSecret" "hint" "Secret with the key cache-password") -}}
{{- end -}}
{{- if $v.dags.git.enabled -}}{{- include "common.validate.required" (dict "value" $v.dags.git.url "name" "dags.git.url" "hint" "the repository with your workflows") -}}{{- end -}}
{{- if and $v.monitoring.serviceMonitor.enabled (not $v.monitoring.exporter.enabled) -}}{{ fail "monitoring.serviceMonitor.enabled needs monitoring.exporter.enabled" }}{{- end -}}
{{- if and $v.monitoring.rules.enabled (not $v.monitoring.serviceMonitor.enabled) -}}{{ fail "monitoring.rules.enabled needs monitoring.serviceMonitor.enabled" }}{{- end -}}
{{- end -}}

{{/* Settings that all parts share, as AIRFLOW__SECTION__NAME. Passwords are not here: they come from files. */}}
{{- define "airflow.settings" -}}
{{- $v := .Values -}}{{- $full := include "common.names.fullname" . -}}
{{- $bundles := list (dict "name" "dags" "classpath" "airflow.dag_processing.bundles.local.LocalDagBundle" "kwargs" (dict "path" "/opt/airflow/dags")) -}}
{{- if $v.dags.git.enabled -}}
{{- $kw := dict "repo_url" $v.dags.git.url "tracking_ref" $v.dags.git.ref "refresh_interval" (int $v.dags.git.refreshSeconds) -}}
{{- with $v.dags.git.subdir }}{{ $_ := set $kw "subdir" . }}{{ end -}}
{{- $bundles = append $bundles (dict "name" "git" "classpath" "airflow.providers.git.bundles.git.GitDagBundle" "kwargs" $kw) -}}
{{- end -}}
{{- if $v.demo.enabled }}{{ $bundles = append $bundles (dict "name" "demo" "classpath" "airflow.dag_processing.bundles.local.LocalDagBundle" "kwargs" (dict "path" "/opt/airflow/demo")) }}{{ end -}}
{{- $s := dict
  "core" (dict "executor" (get (dict "local" "LocalExecutor" "celery" "CeleryExecutor" "kubernetes" "KubernetesExecutor") $v.executor)
     "auth_manager" "airflow.providers.fab.auth_manager.fab_auth_manager.FabAuthManager" "execution_api_server_url" (printf "http://%s:%v/execution/" $full $v.service.port)
     "default_timezone" $v.airflow.timezone "load_examples" "False" "parallelism" (default (get (dict "small" 6 "medium" 16 "large" 32) $v.size) $v.airflow.parallelism))
  "api" (dict "base_url" (include "airflow.url" .) "instance_name" $v.airflow.instanceName "expose_config" "False" "workers" (get (dict "small" 1 "medium" 2 "large" 4) $v.size))
  "fab" (dict "config_file" "/config/webserver_config.py" "enable_proxy_fix" "True" "cookie_secure" (ternary "True" "False" (hasPrefix "https://" (include "airflow.url" .))))
  "logging" (dict "colored_console_log" "False" "json_logs" (ternary "True" "False" $v.airflow.jsonLogs))
  "scheduler" (dict "enable_health_check" "True")
  "dag_processor" (dict "dag_bundle_config_list" (toJson $bundles) "dag_bundle_storage_path" "/opt/airflow/bundles")
-}}
{{- if $v.objectStorage.enabled }}{{ $_ := set $s "logging" (merge $s.logging (dict "remote_logging" "True" "remote_log_conn_id" "chart_logs" "delete_local_logs" "True" "remote_base_log_folder" (printf "s3://%s/%s" $v.objectStorage.bucket (trimAll "/" $v.objectStorage.prefix)))) }}{{ end -}}
{{- if eq $v.executor "celery" }}{{ $_ := set $s "celery" (dict "worker_concurrency" $v.worker.concurrency) }}{{ end -}}
{{- if eq $v.executor "kubernetes" }}{{ $_ := set $s "kubernetes_executor" (dict "namespace" .Release.Namespace "pod_template_file" "/config/task-pod.yaml" "delete_worker_pods" "True" "delete_worker_pods_on_failure" "True") }}{{ end -}}
{{- if $v.monitoring.exporter.enabled }}{{ $_ := set $s "metrics" (dict "statsd_on" "True" "statsd_host" (printf "%s-metrics" $full) "statsd_port" 9125 "statsd_prefix" "airflow") }}{{ end -}}
{{- if $v.tracing.otlp.endpoint }}{{ $_ := set $s "traces" (dict "otel_on" "True") }}{{ end -}}
{{- $s = mergeOverwrite $s (deepCopy $v.airflow.config) -}}
{{- range $sec, $o := $s }}{{ range $k, $x := $o }}
AIRFLOW__{{ $sec | upper }}__{{ $k | upper }}: {{ $x | toString | quote }}
{{- end }}{{ end }}
{{- with $v.tracing.otlp.endpoint }}
OTEL_EXPORTER_OTLP_ENDPOINT: {{ . | quote }}
OTEL_EXPORTER_OTLP_PROTOCOL: http/protobuf
OTEL_SERVICE_NAME: {{ $full }}
{{- end }}
HOME: /tmp
TZ: {{ $v.airflow.timezone | quote }}
{{- if include "airflow.ca" . }}
SSL_CERT_FILE: /ca/bundle.pem
REQUESTS_CA_BUNDLE: /ca/bundle.pem
AWS_CA_BUNDLE: /ca/bundle.pem
GIT_SSL_CAINFO: /ca/bundle.pem
{{- end }}
{{- if and $v.dags.git.enabled $v.dags.git.existingSecret }}
{{- if hasPrefix "http" $v.dags.git.url }}
GIT_CONFIG_COUNT: "1"
GIT_CONFIG_KEY_0: credential.{{ regexFind "^https?://[^/]+" $v.dags.git.url }}.helper
GIT_CONFIG_VALUE_0: '!f() { [ "$1" = get ] || return 0; echo "username=$(cat /git/username 2>/dev/null || echo git)"; echo "password=$(cat /git/password)"; }; f'
{{- else }}
GIT_SSH_COMMAND: ssh -i /git/ssh-key -o IdentitiesOnly=yes -o StrictHostKeyChecking=yes -o UserKnownHostsFile=/git/known-hosts
{{- end }}
{{- end }}
{{- end -}}

{{/* How users sign in. */}}
{{- define "airflow.webserverConfig" -}}
{{- $o := .Values.auth.oidc -}}
{{- $role := get (dict "none" "Public" "viewer" "Viewer" "user" "User") .Values.auth.authenticated -}}
# Written by the chart. How users sign in to Airflow.
from flask_appbuilder.const import AUTH_DB, AUTH_OAUTH

WTF_CSRF_ENABLED = True
{{- if eq .Values.auth.type "local" }}
AUTH_TYPE = AUTH_DB
{{- else }}
from airflow.providers.fab.auth_manager.security_manager.override import FabAirflowSecurityManagerOverride

AUTH_TYPE = AUTH_OAUTH
AUTH_USER_REGISTRATION = True
AUTH_USER_REGISTRATION_ROLE = {{ $role | quote }}
AUTH_ROLES_SYNC_AT_LOGIN = True  # the groups decide at every sign-in, also when somebody left a group
AUTH_ROLES_MAPPING = {}
for role, groups in {{ dict "User" $o.userGroups "Op" $o.operatorGroups "Admin" $o.adminGroups | toJson }}.items():
    for group in groups:
        AUTH_ROLES_MAPPING.setdefault(group, []).append(role)
OAUTH_PROVIDERS = [{
    "name": "oidc", "icon": "fa-key", "token_key": "access_token",
    "remote_app": {
        "client_id": {{ $o.clientId | toJson }},
        "client_secret": open("/secrets/oidc-client-secret").read().strip(),
        "server_metadata_url": {{ printf "%s/.well-known/openid-configuration" (trimSuffix "/" $o.issuer) | toJson }},
        "client_kwargs": {"scope": {{ $o.scopes | toJson }}, "code_challenge_method": "S256"},
    },
}]


class SecurityManager(FabAirflowSecurityManagerOverride):
    def get_oauth_user_info(self, provider, resp):
        # Authlib has checked the signature of the ID token; "userinfo" is what it says.
        c = dict(resp.get("userinfo") or {})
        if {{ $o.groupsClaim | toJson }} not in c or {{ $o.usernameClaim | toJson }} not in c:
            c = {**self.oauth_remotes[provider].userinfo(token=resp), **c}
        name = c.get({{ $o.usernameClaim | toJson }}) or c["sub"]
        first, _, last = (c.get("name") or name).partition(" ")
        return {"username": name, "email": c.get("email") or f"{name}@invalid", "first_name": c.get("given_name") or first,
                "last_name": c.get("family_name") or last, "role_keys": c.get({{ $o.groupsClaim | toJson }}) or []}


SECURITY_MANAGER_CLASS = SecurityManager
{{- end }}
{{- end -}}

{{- define "airflow.ca" -}}{{- if or .Values.trustedCA.existingConfigMap .Values.trustedCA.openshift -}}true{{- end -}}{{- end -}}

{{/* ---- Parts of the pods. Argument: dict "context" $ "part" "scheduler" ---- */}}
{{- define "airflow.container" -}}
image: {{ include "common.images.image" (dict "image" .Values.image "context" $) }}
imagePullPolicy: {{ .Values.image.pullPolicy }}
{{ include "common.security.container" . }}
{{- end -}}

{{/* Passwords come from files at the moment they are needed, so they show neither in the pod nor in the environment. */}}
{{- define "airflow.env" -}}
{{- $v := .context.Values -}}{{- $py := "/opt/airflow-venv/bin/python -I -S /scripts/address.py" -}}
{{- if ne .part "worker" }}
- {name: AIRFLOW__DATABASE__SQL_ALCHEMY_CONN_CMD, value: {{ $py }} database}
- {name: DB_HOST, value: {{ ternary $v.database.external.host (printf "%s-db" (include "common.names.fullname" .context)) (eq $v.database.mode "external") | quote }}}
- {name: DB_PORT, value: {{ ternary $v.database.external.port 5432 (eq $v.database.mode "external") | int | quote }}}
- {name: DB_NAME, value: {{ $v.database.name | quote }}}
- {name: DB_USER, value: {{ $v.database.user | quote }}}
- {name: DB_SSLMODE, value: {{ ternary $v.database.external.sslMode "prefer" (eq $v.database.mode "external") }}}
- {name: AIRFLOW__CORE__FERNET_KEY_CMD, value: cat /secrets/fernet-key}
{{- end }}
{{- if has .part (list "api-server" "scheduler") }}
- {name: AIRFLOW__API_AUTH__JWT_SECRET_CMD, value: cat /secrets/jwt-secret}
{{- end }}
- {name: AIRFLOW__API__SECRET_KEY_CMD, value: cat /secrets/api-secret-key}
{{- if and (eq $v.executor "celery") (has .part (list "scheduler" "worker")) }}
- {name: AIRFLOW__CELERY__BROKER_URL_CMD, value: {{ $py }} queue}
- {name: AIRFLOW__CELERY__RESULT_BACKEND_CMD, value: {{ $py }} queue}
- {name: QUEUE_HOST, value: {{ ternary $v.cache.external.host (printf "%s-cache" (include "common.names.fullname" .context)) (eq $v.cache.mode "external") | quote }}}
- {name: QUEUE_PORT, value: {{ ternary $v.cache.external.port 6379 (eq $v.cache.mode "external") | int | quote }}}
- {name: QUEUE_TLS, value: {{ and (eq $v.cache.mode "external") $v.cache.external.tls | quote }}}
{{- end }}
{{- include "airflow.env.logs" .context }}
{{- if not (include "airflow.logVolume" .) }}
- {name: AIRFLOW__CORE__HOSTNAME_CALLABLE, value: airflow.utils.net.get_host_ip_address}
{{- end }}
{{- end -}}

{{- define "airflow.env.logs" -}}
{{- $o := .Values.objectStorage }}
{{- if $o.enabled }}
- {name: S3_ACCESS_KEY, valueFrom: {secretKeyRef: {name: {{ $o.existingSecret }}, key: {{ $o.accessKeyKey }}}}}
- {name: S3_SECRET_KEY, valueFrom: {secretKeyRef: {name: {{ $o.existingSecret }}, key: {{ $o.secretKeyKey }}}}}
- name: AIRFLOW_CONN_CHART_LOGS
  value: {{ dict "conn_type" "aws" "login" "$(S3_ACCESS_KEY)" "password" "$(S3_SECRET_KEY)" "extra" (merge (dict "region_name" $o.region) (ternary (dict "endpoint_url" $o.endpoint) (dict) (ne $o.endpoint ""))) | toJson | quote }}
{{- end }}
{{- end -}}

{{- define "airflow.envFrom" -}}
- configMapRef: {name: {{ include "common.names.fullname" . }}}
{{- with .Values.airflow.envFrom }}
{{ toYaml . }}
{{- end }}
{{- end -}}

{{/* "code": this part reads the workflow files. */}}
{{- define "airflow.mounts" -}}
{{- $v := .context.Values -}}
- {name: tmp, mountPath: /tmp}
- {name: config, mountPath: /config, readOnly: true}
{{- if ne .part "task" }}
- {name: scripts, mountPath: /scripts, readOnly: true}
- {name: secrets, mountPath: /secrets, readOnly: true}
{{- end }}
- {name: logs, mountPath: /opt/airflow/logs}
{{- if include "airflow.ca" .context }}
- {name: ca, mountPath: /ca}
{{- end }}
{{- if .code }}
- {name: bundles, mountPath: /opt/airflow/bundles}
{{- if $v.dags.existingClaim }}
- {name: dags, mountPath: /opt/airflow/dags, readOnly: true}
{{- end }}
{{- if $v.demo.enabled }}
- {name: demo, mountPath: /opt/airflow/demo, readOnly: true}
{{- end }}
{{- if and $v.dags.git.enabled $v.dags.git.existingSecret }}
- {name: git, mountPath: /git, readOnly: true}
{{- end }}
{{- end }}
{{- end -}}

{{- define "airflow.volumes" -}}
{{- $v := .context.Values -}}{{- $full := include "common.names.fullname" .context -}}
- {name: tmp, emptyDir: {}}
- {name: config, configMap: {name: {{ $full }}-config}}
{{- if ne .part "task" }}
- {name: scripts, configMap: {name: {{ $full }}-scripts}}
- name: secrets
  projected:
    sources:
      {{- /* Every part gets only the keys it needs. A worker, where workflows run, can read neither the database nor stored passwords. */}}
      - secret:
          name: {{ include "airflow.secret" .context }}
          items:
            - {key: api-secret-key, path: api-secret-key}
            {{- if ne .part "worker" }}
            - {key: fernet-key, path: fernet-key}
            {{- end }}
            {{- if has .part (list "api-server" "scheduler") }}
            - {key: jwt-secret, path: jwt-secret}
            {{- end }}
      {{- if ne .part "worker" }}
      - secret: {name: {{ include "airflow.dbSecret" .context }}, items: [{key: db-password, path: db-password}]}
      {{- end }}
      {{- if and (eq $v.executor "celery") (has .part (list "scheduler" "worker")) }}
      - secret: {name: {{ include "airflow.cacheSecret" .context }}, items: [{key: cache-password, path: cache-password}]}
      {{- end }}
      {{- if and (eq .part "api-server") (eq $v.auth.type "oidc") }}
      - secret: {name: {{ $v.auth.oidc.existingSecret }}, items: [{key: oidc-client-secret, path: oidc-client-secret}]}
      {{- end }}
      {{- if and (eq .part "setup") (eq $v.auth.type "local") }}
      - secret: {name: {{ include "airflow.adminSecret" .context }}, items: [{key: admin-password, path: admin-password}]}
      {{- end }}
{{- end }}
{{- if not (include "airflow.logVolume" .) }}
- {name: logs, emptyDir: {}}
{{- end }}
{{- if include "airflow.ca" .context }}
- {name: ca, emptyDir: {}}
- name: ca-sources
  projected:
    sources:
      {{- with $v.trustedCA.existingConfigMap }}
      - configMap: {name: {{ . }}}
      {{- end }}
      {{- if $v.trustedCA.openshift }}
      - configMap: {name: {{ $full }}-trusted-ca, items: [{key: ca-bundle.crt, path: openshift-cluster.crt}]}
      {{- end }}
{{- end }}
{{- if .code }}
- {name: bundles, emptyDir: {}}
{{- with $v.dags.existingClaim }}
- {name: dags, persistentVolumeClaim: {claimName: {{ . }}, readOnly: true}}
{{- end }}
{{- if $v.demo.enabled }}
- {name: demo, configMap: {name: {{ $full }}-demo}}
{{- end }}
{{- if and $v.dags.git.enabled $v.dags.git.existingSecret }}
- {name: git, secret: {secretName: {{ $v.dags.git.existingSecret }}}}
{{- end }}
{{- end }}
{{- end -}}

{{/* Public authorities and yours in one file, because Python programs read only one. */}}
{{- define "airflow.initCa" -}}
{{- if include "airflow.ca" . }}
- name: trusted-ca
  {{- include "airflow.container" . | nindent 2 }}
  command: [bash, -ec, 'cat /etc/pki/ca-trust/extracted/pem/tls-ca-bundle.pem > /ca/bundle.pem; for f in /ca-sources/*.crt /ca-sources/*.pem; do [ ! -e "$f" ] || { echo; cat "$f"; } >> /ca/bundle.pem; done']
  resources: {requests: {cpu: 10m, memory: 16Mi}, limits: {memory: 64Mi}}
  volumeMounts: [{name: ca, mountPath: /ca}, {name: ca-sources, mountPath: /ca-sources, readOnly: true}]
{{- end }}
{{- end -}}

{{- define "airflow.resources" -}}
{{- $p := dict
  "api-server"    (dict "small" (list "200m" "768Mi" "2Gi") "medium" (list "500m" "1536Mi" "3Gi") "large" (list "1" "3Gi" "6Gi"))
  "scheduler"     (dict "small" (list "300m" "768Mi" "2Gi") "medium" (list "1" "1536Mi" "4Gi") "large" (list "2" "3Gi" "8Gi"))
  "dag-processor" (dict "small" (list "100m" "384Mi" "1Gi") "medium" (list "250m" "768Mi" "2Gi") "large" (list "1" "1Gi" "4Gi"))
  "triggerer"     (dict "small" (list "50m" "384Mi" "1Gi") "medium" (list "200m" "512Mi" "2Gi") "large" (list "500m" "1Gi" "2Gi"))
  "worker"        (dict "small" (list "250m" "768Mi" "2Gi") "medium" (list "1" "2Gi" "4Gi") "large" (list "2" "4Gi" "8Gi"))
  "task"          (dict "small" (list "100m" "384Mi" "1Gi") "medium" (list "250m" "512Mi" "2Gi") "large" (list "500m" "1Gi" "4Gi"))
  "setup"         (dict "small" (list "100m" "384Mi" "1Gi") "medium" (list "100m" "384Mi" "1Gi") "large" (list "100m" "384Mi" "1Gi")) -}}
{{- if .resources }}
resources: {{- toYaml .resources | nindent 2 }}
{{- else }}
{{- $r := index $p .part .context.Values.size }}
resources:
  requests: {cpu: {{ index $r 0 | quote }}, memory: {{ index $r 1 }}}
  limits: {memory: {{ index $r 2 }}}
{{- end }}
{{- end -}}

{{/* What every pod with Airflow's code has in common. "account": the ServiceAccount; "token": may it use the cluster's API. */}}
{{- define "airflow.pod" -}}
serviceAccountName: {{ .account }}
automountServiceAccountToken: {{ .token }}
enableServiceLinks: false
{{- with include "common.images.pullSecrets" .context }}
{{ trim . }}
{{- end }}
{{ include "common.security.pod" .context }}
{{- with .context.Values.nodeSelector }}
nodeSelector: {{- toYaml . | nindent 2 }}
{{- end }}
{{- with .context.Values.tolerations }}
tolerations: {{- toYaml . | nindent 2 }}
{{- end }}
{{- with .context.Values.affinity }}
affinity: {{- toYaml . | nindent 2 }}
{{- end }}
{{- end -}}

{{/* The account that may start pods, or the plain one. */}}
{{- define "airflow.account" -}}
{{- $v := .context.Values -}}
{{- if or (and (eq .part "scheduler") (eq $v.executor "kubernetes")) (and $v.worker.startPods (has .part (list "scheduler" "triggerer" "worker" "task"))) -}}
{{ include "common.names.fullname" .context }}-pods
{{- end -}}
{{- end -}}

{{/* executor=kubernetes: the pod in which a task runs. It has no database password and no other key of Airflow. */}}
{{- define "airflow.taskPod" -}}
{{- $d := dict "context" . "part" "task" "code" true -}}
{{- $acc := include "airflow.account" $d -}}
apiVersion: v1
kind: Pod
metadata:
  name: task
  labels: {{- include "common.labels.selector" (dict "context" $ "component" "task") | nindent 4 }}
spec:
  restartPolicy: Never
  {{- include "airflow.pod" (merge (dict "account" (default (include "common.names.serviceAccount" .) $acc) "token" (ne $acc "")) $d) | nindent 2 }}
  {{- with include "airflow.initCa" . }}
  initContainers: {{- . | nindent 4 }}
  {{- end }}
  containers:
    - name: base
      {{- include "airflow.container" . | nindent 6 }}
      command: [/usr/bin/env]        # Airflow adds the program and its arguments
      envFrom: {{- include "airflow.envFrom" . | nindent 8 }}
      env:
        - {name: AIRFLOW__CORE__EXECUTOR, value: LocalExecutor}
        {{- include "airflow.env.logs" . | nindent 8 }}
      {{- include "airflow.resources" (merge (dict "resources" .Values.worker.resources) $d) | nindent 6 }}
      volumeMounts: {{- include "airflow.mounts" $d | nindent 8 }}
  volumes: {{- include "airflow.volumes" $d | nindent 4 }}
{{- end -}}
