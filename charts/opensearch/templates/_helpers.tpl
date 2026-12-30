{{- define "opensearch.secret" -}}{{ default (include "common.names.fullname" .) .Values.opensearch.existingSecret }}{{- end -}}
{{- define "opensearch.caSecret" -}}{{ default (printf "%s-ca" (include "common.names.fullname" .)) .Values.tls.existingSecret }}{{- end -}}
{{- define "opensearch.replicas" -}}{{ ternary (int .Values.ha.replicas) 1 .Values.ha.enabled }}{{- end -}}
{{/* The name in every certificate, by which the parts talk to the API. */}}
{{- define "opensearch.host" -}}{{ include "common.names.fullname" . }}.{{ .Release.Namespace }}.svc{{- end -}}
{{- define "opensearch.url" -}}
{{- if .Values.exposure.host -}}{{ ternary "https" "http" .Values.exposure.tls.enabled }}://{{ .Values.exposure.host }}
{{- else -}}http://{{ include "common.names.fullname" . }}-dashboards:5601{{- end -}}
{{- end -}}

{{/* The chart's own certificate authority: the one that exists, or a new one. The same for the whole release. */}}
{{- define "opensearch.ca" -}}
{{- if not (hasKey .Values "_ca") -}}
{{- $old := default dict (lookup "v1" "Secret" .Release.Namespace (include "opensearch.caSecret" .)).data -}}
{{- if index $old "ca.crt" -}}
{{- $_ := set .Values "_ca" (dict "crt" (index $old "ca.crt") "key" (index $old "ca.key")) -}}
{{- else if .Values.tls.existingSecret -}}
{{- $_ := set .Values "_ca" dict -}}
{{- else -}}
{{- $ca := genCA (printf "%s-ca" (include "common.names.fullname" .)) 3650 -}}
{{- $_ := set .Values "_ca" (dict "crt" ($ca.Cert | b64enc) "key" ($ca.Key | b64enc)) -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{- define "opensearch.validate" -}}
{{- $v := .Values -}}
{{- if and $v.dashboards.enabled (ne $v.exposure.type "none") (not $v.exposure.host) -}}
{{- fail "exposure.host is required: the public name of Dashboards (or set exposure.type=none or dashboards.enabled=false)" -}}
{{- end -}}
{{- if $v.apiExposure.enabled -}}{{- include "common.validate.required" (dict "value" $v.apiExposure.host "name" "apiExposure.host" "hint" "the public name of the API") -}}{{- end -}}
{{- if and $v.ha.enabled (lt (int $v.ha.replicas) 3) -}}{{ fail "ha.replicas must be 3 or more: two servers cannot agree on who leads when one fails" }}{{- end -}}
{{- if eq $v.auth.type "oidc" -}}
{{- include "common.validate.required" (dict "value" $v.auth.oidc.issuer "name" "auth.oidc.issuer" "hint" "the address of the sign-in service") -}}
{{- include "common.validate.required" (dict "value" $v.auth.oidc.existingSecret "name" "auth.oidc.existingSecret" "hint" "a Secret with the key oidc-client-secret") -}}
{{- if not (or $v.auth.oidc.adminGroups $v.auth.oidc.readGroups) -}}{{ fail "auth.oidc.adminGroups or readGroups is required: without a role people sign in and see nothing" }}{{- end -}}
{{- end -}}
{{- if $v.backup.enabled -}}
{{- include "common.validate.required" (dict "value" $v.objectStorage.bucket "name" "objectStorage.bucket" "hint" "the bucket for the backups") -}}
{{- include "common.validate.required" (dict "value" $v.objectStorage.existingSecret "name" "objectStorage.existingSecret" "hint" "a Secret with the access key and the secret key") -}}
{{- end -}}
{{- if and $v.demo.enabled (not $v.dashboards.enabled) -}}{{ fail "demo.enabled needs dashboards.enabled: the example data comes with dashboards" }}{{- end -}}
{{- if and $v.monitoring.rules.enabled (not $v.monitoring.serviceMonitor.enabled) -}}{{ fail "monitoring.rules.enabled needs monitoring.serviceMonitor.enabled" }}{{- end -}}
{{- end -}}

{{- define "opensearch.settings" -}}
{{- $v := .Values -}}{{- $full := include "common.names.fullname" . -}}
{{- $s := dict
  "cluster.name" (default $full $v.opensearch.clusterName) "node.name" "${HOSTNAME}" "network.host" "0.0.0.0"
  "discovery.seed_hosts" (list (printf "%s-nodes" $full))
  "plugins.security.ssl.transport.pemcert_filepath" "certs/node.crt" "plugins.security.ssl.transport.pemkey_filepath" "certs/node.key" "plugins.security.ssl.transport.pemtrustedcas_filepath" "certs/ca.crt"
  "plugins.security.ssl.transport.enforce_hostname_verification" false
  "plugins.security.ssl.http.enabled" true "plugins.security.ssl.http.clientauth_mode" "OPTIONAL"
  "plugins.security.ssl.http.pemcert_filepath" "certs/http.crt" "plugins.security.ssl.http.pemkey_filepath" "certs/http.key" "plugins.security.ssl.http.pemtrustedcas_filepath" "certs/ca.crt"
  "plugins.security.nodes_dn" (list (printf "CN=*,OU=node,O=%s" $full)) "plugins.security.authcz.admin_dn" (list (printf "CN=admin,OU=admin,O=%s" $full))
  "plugins.security.allow_default_init_securityindex" true
  "plugins.security.restapi.roles_enabled" (list "all_access" "security_rest_api_access")
  "prometheus.indices" false -}}
{{- if $v.opensearch.audit }}{{ $s = merge (dict "plugins.security.audit.type" "log4j" "plugins.security.audit.config.log4j.logger_name" "audit" "plugins.security.audit.config.log4j.level" "INFO") $s }}{{ else }}{{ $s = merge (dict "plugins.security.audit.type" "noop") $s }}{{ end -}}
{{- if $v.backup.enabled -}}
{{- $s = merge (dict "s3.client.default.region" $v.objectStorage.region) $s -}}
{{- with $v.objectStorage.endpoint }}{{ $s = merge (dict "s3.client.default.endpoint" . "s3.client.default.path_style_access" true) $s }}{{ end -}}
{{- end -}}
{{- toYaml (merge (deepCopy $v.opensearch.config) $s) -}}
{{- end -}}

{{/* Who may sign in, and how. */}}
{{- define "opensearch.securityConfig" -}}
{{- $o := .Values.auth.oidc -}}
{{- $authc := dict "basic" (dict "http_enabled" true "transport_enabled" true "order" 0 "http_authenticator" (dict "type" "basic" "challenge" (eq .Values.auth.type "local")) "authentication_backend" (dict "type" "intern")) -}}
{{- if eq .Values.auth.type "oidc" -}}
{{- $_ := set $authc "oidc" (dict "http_enabled" true "transport_enabled" true "order" 1 "authentication_backend" (dict "type" "noop") "http_authenticator" (dict "type" "openid" "challenge" false
  "config" (dict "subject_key" $o.usernameClaim "roles_key" $o.groupsClaim "openid_connect_url" (printf "%s/.well-known/openid-configuration" (trimSuffix "/" $o.issuer)) "required_audience" $o.clientId
    "openid_connect_idp" (dict "enable_ssl" true "verify_hostnames" true "pemtrustedcas_filepath" "/config/certs/company.crt")))) -}}
{{- end -}}
{{- toYaml (dict "_meta" (dict "type" "config" "config_version" 2) "config" (dict "dynamic" (dict "http" (dict "anonymous_auth_enabled" false) "authc" $authc "authz" dict))) -}}
{{- end -}}

{{- define "opensearch.roleGroups" -}}
{{- $o := .Values.auth.oidc -}}{{- $oidc := eq .Values.auth.type "oidc" -}}
{{- $r := ternary $o.readGroups (list) $oidc -}}
{{- toJson (list
  (dict "op" "add" "path" "/all_access" "value" (dict "description" "Administrators" "backend_roles" (concat (list "admin") (ternary $o.adminGroups (list) $oidc))))
  (dict "op" "add" "path" "/readall" "value" (dict "description" "Read all data" "backend_roles" (concat (list "readall") $r)))
  (dict "op" "add" "path" "/kibana_user" "value" (dict "description" "Use Dashboards" "backend_roles" (concat (list "kibanauser") $r)))) -}}
{{- end -}}

{{- define "opensearch.backupPolicy" -}}
{{- $b := .Values.backup -}}
{{- toJson (dict "description" "Made by the chart" "enabled" true
  "snapshot_config" (dict "repository" "backup" "indices" $b.indices "ignore_unavailable" true "include_global_state" false "partial" false "date_format" "yyyy-MM-dd-HH-mm" "timezone" "UTC")
  "creation" (dict "schedule" (dict "cron" (dict "expression" $b.schedule "timezone" "UTC")) "time_limit" "6h")
  "deletion" (dict "schedule" (dict "cron" (dict "expression" "30 5 * * *" "timezone" "UTC")) "condition" (dict "max_age" (printf "%dd" (int $b.keepDays)) "min_count" 3) "time_limit" "2h")) -}}
{{- end -}}

{{- define "opensearch.dashboardsSettings" -}}
{{- $v := .Values -}}{{- $o := $v.auth.oidc -}}{{- $url := include "opensearch.url" . -}}
{{- $s := dict
  "server.host" "0.0.0.0" "server.name" (include "common.names.fullname" .) "path.data" "/tmp"
  "opensearch.hosts" (list (printf "https://%s:%v" (include "opensearch.host" .) $v.service.port)) "opensearch.username" "kibanaserver" "opensearch.password" "${DASHBOARDS_PASSWORD}"
  "opensearch.ssl.verificationMode" "full" "opensearch.ssl.certificateAuthorities" (list "/ca/ca.crt")
  "opensearch.requestHeadersAllowlist" (list "authorization" "securitytenant")
  "opensearch_security.multitenancy.enabled" true "opensearch_security.multitenancy.tenants.preferred" (list "Global" "Private")
  "opensearch_security.readonly_mode.roles" (list "kibana_read_only")
  "opensearch_security.cookie.secure" (hasPrefix "https:" $url) "opensearch_security.cookie.password" "${COOKIE_PASSWORD}"
  "opensearch_security.session.keepalive" true "opensearch_security.cookie.ttl" 28800000 "opensearch_security.session.ttl" 28800000 -}}
{{- if eq $v.auth.type "oidc" -}}
{{- $s = merge (dict "opensearch_security.auth.type" (list "basicauth" "openid") "opensearch_security.auth.multiple_auth_enabled" true
  "opensearch_security.openid.connect_url" (printf "%s/.well-known/openid-configuration" (trimSuffix "/" $o.issuer)) "opensearch_security.openid.client_id" $o.clientId "opensearch_security.openid.client_secret" "${OIDC_CLIENT_SECRET}"
  "opensearch_security.openid.scope" $o.scopes "opensearch_security.openid.base_redirect_url" $url "opensearch_security.openid.root_ca" "/tmp/company.crt" "opensearch_security.ui.openid.login.buttonname" "Company sign-in") $s -}}
{{- end -}}
{{- toYaml (merge (deepCopy $v.dashboards.config) $s) -}}
{{- end -}}

{{/* ---- Parts of the pods ---- */}}
{{- define "opensearch.container" -}}
image: {{ include "common.images.image" (dict "image" .Values.image "context" $) }}
imagePullPolicy: {{ .Values.image.pullPolicy }}
{{ include "common.security.container" . }}
{{- end -}}

{{- define "opensearch.pod" -}}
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

{{- define "opensearch.env" -}}
{{- $full := include "common.names.fullname" . -}}
- {name: NAMESPACE, value: {{ .Release.Namespace }}}
- {name: CLUSTER_ID, value: {{ $full }}}
- {name: SERVICE, value: {{ $full }}}
- {name: NODES, value: {{ $full }}-nodes}
- {name: REPLICAS, value: {{ include "opensearch.replicas" . | quote }}}
- {name: HTTP_CA, value: {{ ternary "/http-cert/ca.crt" "/ca/ca.crt" (ne .Values.tls.http.existingSecret "") }}}
{{- if .Values.apiExposure.enabled }}
- {name: API_HOST, value: {{ .Values.apiExposure.host | quote }}}
{{- end }}
{{- end -}}

{{/* The certificate authority: with its key only for what makes certificates. Argument: dict "context" $ "key" true */}}
{{- define "opensearch.caVolumes" -}}
- name: ca
  secret: {secretName: {{ include "opensearch.caSecret" .context }}, defaultMode: 0440, items: [{key: ca.crt, path: ca.crt}{{ if .key }}, {key: ca.key, path: ca.key}{{ end }}]}
{{- with .context.Values.tls.http.existingSecret }}
- name: http-cert
  secret: {secretName: {{ . }}, defaultMode: 0440}
{{- end }}
{{- end -}}
{{- define "opensearch.caMounts" -}}
- {name: ca, mountPath: /ca, readOnly: true}
{{- if .Values.tls.http.existingSecret }}
- {name: http-cert, mountPath: /http-cert, readOnly: true}
{{- end }}
{{- end -}}

{{- define "opensearch.companyCa" -}}
{{- if or .Values.trustedCA.existingConfigMap .Values.trustedCA.openshift -}}
name: company-ca
projected:
  sources:
    {{- with .Values.trustedCA.existingConfigMap }}
    - configMap: {name: {{ . }}}
    {{- end }}
    {{- if .Values.trustedCA.openshift }}
    - configMap: {name: {{ include "common.names.fullname" . }}-trusted-ca, items: [{key: ca-bundle.crt, path: openshift-cluster.crt}]}
    {{- end }}
{{- end -}}
{{- end -}}
