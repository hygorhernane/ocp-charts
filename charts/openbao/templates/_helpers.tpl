{{- define "bao.name" -}}{{ include "common.names.fullname" . | trunc 44 | trimSuffix "-" }}{{- end -}}
{{- define "bao.headless" -}}{{ include "bao.name" . }}-servers{{- end -}}
{{- define "bao.replicas" -}}{{ ternary (int .Values.ha.replicas) 1 .Values.ha.enabled }}{{- end -}}
{{- define "bao.keys" -}}{{ include "bao.name" . }}-keys{{- end -}}
{{- define "bao.tls" -}}{{ default (printf "%s-tls" (include "bao.name" .)) .Values.tls.existingSecret }}{{- end -}}
{{- define "bao.url" -}}https://{{ include "bao.name" . }}.{{ .Release.Namespace }}.svc:8200{{- end -}}
{{- define "bao.setup" -}}{{ ternary "" "true" (eq .Values.unseal.mode "manual") }}{{- end -}}

{{- define "bao.resources" -}}
{{- if .Values.resources -}}
{{- toYaml .Values.resources -}}
{{- else -}}
{{- $p := index (dict "small" (list "100m" "1" "192Mi" "512Mi") "medium" (list "500m" "2" "512Mi" "1Gi") "large" (list "2" "4" "2Gi" "4Gi")) .Values.size -}}
requests: {cpu: {{ index $p 0 | quote }}, memory: {{ index $p 2 }}}
limits: {cpu: {{ index $p 1 | quote }}, memory: {{ index $p 3 }}}
{{- end -}}
{{- end -}}

{{- define "bao.validate" -}}
{{- $v := .Values -}}{{- $type := include "common.exposure.type" . -}}
{{- if and $v.ha.enabled (not (has (int $v.ha.replicas) (list 3 5))) -}}{{ fail "ha.replicas must be 3 or 5: the servers vote, and more than half must be there" }}{{- end -}}
{{- if eq $v.unseal.mode "external" -}}
{{- include "common.validate.required" (dict "value" $v.unseal.external.type "name" "unseal.external.type" "hint" "the kind of key service, for example transit or awskms") -}}
{{- end -}}
{{- if and $v.demo.enabled (eq $v.unseal.mode "manual") -}}{{ fail "demo.enabled needs unseal.mode auto or external: with manual, nothing can be set up before people unlock OpenBao" }}{{- end -}}
{{- if and $v.backup.enabled (not $v.persistence.backup.enabled) (not $v.objectStorage.enabled) -}}{{ fail "backup.enabled needs a place that stays: persistence.backup.enabled or objectStorage.enabled" }}{{- end -}}
{{- if $v.objectStorage.enabled -}}
{{- if not $v.backup.enabled -}}{{ fail "objectStorage is for the backups: set backup.enabled too" }}{{- end -}}
{{- include "common.validate.required" (dict "value" $v.objectStorage.bucket "name" "objectStorage.bucket" "hint" "the bucket for the backups") -}}
{{- include "common.validate.required" (dict "value" $v.objectStorage.existingSecret "name" "objectStorage.existingSecret" "hint" "a Secret with the two keys of the bucket") -}}
{{- end -}}
{{- if ne $type "none" -}}
{{- include "common.validate.required" (dict "value" $v.exposure.host "name" "exposure.host" "hint" "the public name, or set exposure.type=none") -}}
{{- if and (eq $type "ingress") (not $v.exposure.annotations) -}}{{ fail "OpenBao speaks only HTTPS: set the annotation of your ingress controller for HTTPS to the pods in exposure.annotations" }}{{- end -}}
{{- end -}}
{{- if and $v.monitoring.rules.enabled (not $v.monitoring.serviceMonitor.enabled) -}}{{ fail "monitoring.rules.enabled needs monitoring.serviceMonitor.enabled" }}{{- end -}}
{{- range $k, $_ := $v.openbao.config -}}
{{- if has $k (list "storage" "listener" "seal" "initialize" "audit" "api_addr" "cluster_addr" "telemetry") -}}{{ fail (printf "openbao.config.%s is set by the chart: use its own option if there is one" $k) }}{{- end -}}
{{- end -}}
{{- end -}}

{{/* What every server has in common. Storage, unlocking and the first setup are added in the pod by start.py. */}}
{{- define "bao.config" -}}
{{- $v := .Values -}}
{{- $api := dict "address" "[::]:8200" "cluster_address" "[::]:8201" "tls_cert_file" "/tls/tls.crt" "tls_key_file" "/tls/tls.key" "tls_auto_reload" true -}}
{{- with $v.openbao.trustedProxies -}}
{{- $_ := set $api "x_forwarded_for_authorized_addrs" . -}}{{- $_ := set $api "x_forwarded_for_reject_not_present" false -}}{{- $_ := set $api "x_forwarded_for_reject_not_authorized" false -}}
{{- end -}}
{{- $listeners := list (dict "tcp" $api) -}}
{{- $j := dict "ui" true "log_format" "json" "disable_standby_reads" (not $v.ha.readFromFollowers) -}}
{{- if $v.monitoring.serviceMonitor.enabled -}}
{{- $listeners = append $listeners (dict "tcp" (dict "address" "[::]:9090" "cluster_address" "127.0.0.1:9091" "tls_disable" true "telemetry" (dict "unauthenticated_metrics_access" true "metrics_only" true))) -}}
{{- $_ := set $j "telemetry" (dict "prometheus_retention_time" "2m" "disable_hostname" true) -}}
{{- end -}}
{{- $_ := set $j "listener" $listeners -}}
{{- if $v.audit.enabled -}}{{- $_ := set $j "audit" (list (dict "file" (dict "stdout" (dict "description" "the log of the pod" "options" (dict "file_path" "stdout"))))) -}}{{- end -}}
{{- mergeOverwrite $j (deepCopy $v.openbao.config) | toPrettyJson -}}
{{- end -}}

{{- define "bao.policy.admin" -}}
path "*" { capabilities = ["create", "read", "update", "patch", "delete", "list", "sudo"] }
{{- end -}}
{{- define "bao.policy.backup" -}}
path "sys/storage/raft/snapshot" { capabilities = ["read"] }
{{- end -}}
{{- define "bao.policy.demo" -}}
path "secret/data/demo" { capabilities = ["read"] }
path "secret/metadata/" { capabilities = ["list"] }
path "secret/metadata/demo" { capabilities = ["read"] }
{{- end -}}

{{/* The requests of the first start. OpenBao makes them itself, once, and gives its first all-powerful token to nobody. */}}
{{- define "bao.initialize" -}}
{{- $v := .Values -}}
{{- $file := dict "eval_type" "string" "eval_source" "file" -}}
{{- $r := list
  (dict "admin-policy" (dict "operation" "update" "path" "sys/policies/acl/admin" "data" (dict "policy" (include "bao.policy.admin" .))))
  (dict "userpass" (dict "operation" "update" "path" "sys/auth/userpass" "data" (dict "type" "userpass" "description" "People, with a password")))
  (dict "admin" (dict "operation" "update" "path" (printf "auth/userpass/users/%s" $v.setup.adminUser) "data" (dict "token_policies" (list "admin") "token_ttl" "1h" "token_max_ttl" "12h" "password" (merge (dict "path" "/keys/admin-password") $file))))
  (dict "kv" (dict "operation" "update" "path" "sys/mounts/secret" "data" (dict "type" "kv" "options" (dict "version" "2") "description" "Passwords and other secrets, with their older versions")))
  (dict "backup-policy" (dict "operation" "update" "path" "sys/policies/acl/backup" "data" (dict "policy" (include "bao.policy.backup" .))))
  (dict "approle" (dict "operation" "update" "path" "sys/auth/approle" "data" (dict "type" "approle" "description" "Programs")))
  (dict "backup" (dict "operation" "update" "path" "auth/approle/role/backup" "data" (dict "token_policies" (list "backup") "token_ttl" "15m" "token_max_ttl" "15m")))
  (dict "backup-id" (dict "operation" "update" "path" "auth/approle/role/backup/role-id" "data" (dict "role_id" "backup")))
  (dict "backup-secret" (dict "operation" "update" "path" "auth/approle/role/backup/custom-secret-id" "data" (dict "secret_id" (merge (dict "path" "/keys/backup-secret-id") $file))))
-}}
{{- if $v.kubernetesAuth.enabled -}}
{{- $r = concat $r (list
  (dict "kubernetes" (dict "operation" "update" "path" "sys/auth/kubernetes" "data" (dict "type" "kubernetes" "description" "Pods, with their service account")))
  (dict "kubernetes-config" (dict "operation" "update" "path" "auth/kubernetes/config" "data" (dict "kubernetes_host" "https://kubernetes.default.svc")))) -}}
{{- end -}}
{{- if $v.demo.enabled -}}
{{- $r = concat $r (list
  (dict "demo-policy" (dict "operation" "update" "path" "sys/policies/acl/demo" "data" (dict "policy" (include "bao.policy.demo" .))))
  (dict "demo-user" (dict "operation" "update" "path" "auth/userpass/users/demo" "data" (dict "token_policies" (list "demo") "token_ttl" "1h" "password" (merge (dict "path" "/keys/demo-password") $file))))
  (dict "demo-secret" (dict "operation" "update" "path" "secret/data/demo" "data" (dict "data" (dict "username" "shop" "password" "an-example-not-a-real-password" "note" "Written by the chart's demo"))))) -}}
{{- end -}}
{{- list (dict "chart" (dict "request" $r)) | toPrettyJson -}}
{{- end -}}

{{- define "bao.pod" -}}
serviceAccountName: {{ include "common.names.serviceAccount" . }}
automountServiceAccountToken: false
enableServiceLinks: false
{{- include "common.images.pullSecrets" . | nindent 0 }}
{{- include "common.security.pod" . | nindent 0 }}
{{- end -}}

{{- define "bao.python" -}}
image: {{ include "common.images.image" (dict "image" .Values.tools.image "context" $) }}
imagePullPolicy: {{ .Values.tools.image.pullPolicy }}
{{ include "common.security.container" . }}
resources:
  requests: {cpu: 20m, memory: 32Mi}
  limits: {memory: 256Mi}
{{- end -}}
