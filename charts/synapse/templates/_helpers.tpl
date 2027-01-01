{{- define "syn.secret" -}}{{ default (include "common.names.fullname" .) .Values.synapse.existingSecret }}{{- end -}}
{{- define "syn.dbSecret" -}}{{ ternary .Values.database.external.existingSecret (printf "%s-db" (include "common.names.fullname" .)) (eq .Values.database.mode "external") }}{{- end -}}
{{- define "syn.service" -}}http://{{ include "common.names.fullname" . }}:8008{{- end -}}
{{- define "syn.url" -}}https://{{ .Values.exposure.host }}{{- end -}}
{{- define "syn.serverName" -}}{{ default .Values.exposure.host .Values.synapse.serverName }}{{- end -}}
{{- define "syn.cronName" -}}{{ include "common.names.fullname" . | trunc 43 | trimSuffix "-" }}{{- end -}}
{{- define "syn.image" -}}{{ include "common.images.image" (dict "image" .Values.image "context" $) }}{{- end -}}
{{/* The mail server has a password; everything else about mail is no secret. */}}
{{- define "syn.smtpSecret" -}}{{ if and .Values.synapse.smtp.enabled .Values.synapse.smtp.username }}{{ .Values.synapse.smtp.existingSecret }}{{ end }}{{- end -}}

{{- define "syn.validate" -}}
{{- $v := .Values -}}{{- $a := $v.synapse -}}{{- $full := include "common.names.fullname" . -}}{{- $db := printf "%s-db" $full -}}{{- $ns := .Release.Namespace -}}
{{- include "common.validate.required" (dict "value" $v.exposure.host "name" "exposure.host" "hint" "the public name of the server, also with exposure.type=none: the apps connect to it") -}}
{{- $old := lookup "v1" "ConfigMap" $ns $full -}}
{{- if and $old (ne (index ($old.metadata.annotations | default dict) "server-name" | default (include "syn.serverName" .)) (include "syn.serverName" .)) -}}
{{- fail (printf "this server is called %s, and that can never change: every address and every message carries it. Nothing was changed. Set synapse.serverName=%s (its public address, exposure.host, may change)" (index $old.metadata.annotations "server-name") (index $old.metadata.annotations "server-name")) -}}
{{- end -}}
{{- if $v.element.enabled -}}
{{- include "common.validate.required" (dict "value" $v.element.exposure.host "name" "element.exposure.host" "hint" "Element Web needs a public name of its own") -}}
{{- if eq $v.element.exposure.host $v.exposure.host -}}{{ fail "element.exposure.host must not be the name of the server: a file that somebody uploads there could then act as the web page" }}{{- end -}}
{{- end -}}
{{- if $a.smtp.enabled -}}
{{- include "common.validate.required" (dict "value" $a.smtp.host "name" "synapse.smtp.host" "hint" "address of your mail server") -}}
{{- include "common.validate.required" (dict "value" $a.smtp.from "name" "synapse.smtp.from" "hint" "the sender's address") -}}
{{- if and $a.smtp.username (not $a.smtp.existingSecret) -}}{{ fail "synapse.smtp.existingSecret is required with a username: a Secret with the key smtp-password" }}{{- end -}}
{{- if and $a.smtp.username (not $a.smtp.tls) -}}{{ fail "synapse.smtp.tls=false would send the mail password readable through the network" }}{{- end -}}
{{- else if eq $a.registration "all" -}}{{ fail "synapse.registration=all needs synapse.smtp: without a confirmation by mail, programs would make accounts by the thousand" }}
{{- end -}}
{{- if and (not $a.federation.enabled) (or $a.federation.allowedDomains $a.federation.allowedNetworks $a.federation.trustedKeyServers) -}}{{ fail "synapse.federation.allowedDomains, allowedNetworks and trustedKeyServers need synapse.federation.enabled" }}{{- end -}}
{{- if and $a.turn.uris (not $a.turn.existingSecret) -}}{{ fail "synapse.turn.existingSecret is required: a Secret with the key turn-secret, the shared secret of your TURN server" }}{{- end -}}
{{- if $v.auth.oidc.enabled -}}
{{- include "common.validate.required" (dict "value" $v.auth.oidc.issuer "name" "auth.oidc.issuer" "hint" "address of your sign-in service") -}}
{{- include "common.validate.required" (dict "value" $v.auth.oidc.existingSecret "name" "auth.oidc.existingSecret" "hint" "a Secret with the key oidc-client-secret") -}}
{{- if and $v.auth.oidc.only $v.demo.enabled -}}{{ fail "demo.enabled and auth.oidc.only do not go together: the example people are not in your company" }}{{- end -}}
{{- else if $v.auth.oidc.only -}}{{ fail "auth.oidc.only needs auth.oidc.enabled" }}
{{- end -}}
{{- if and $v.auth.oidc.only (ne $a.registration "none") -}}{{ fail "auth.oidc.only and synapse.registration do not go together: without passwords nobody can make an account here" }}{{- end -}}
{{- if and $v.demo.enabled (has $a.admin.username (list "demo" "ana" "bruno")) -}}{{ fail "synapse.admin.username is the name of one of the demo's people: choose another one" }}{{- end -}}
{{- if and $a.adoptDatabase (not $a.existingSecret) (eq $v.database.mode "external") -}}{{ fail "synapse.adoptDatabase is for a database that another Synapse used: put that one's keys into a Secret and name it in synapse.existingSecret" }}{{- end -}}
{{- /* The signing key is made only once. If its Secret is gone while the data is still there, a new one would make this another server. */ -}}
{{- if and (not $a.existingSecret) (not (lookup "v1" "Secret" $ns $full)) (or (lookup "v1" "PersistentVolumeClaim" $ns (printf "data-%s-0" $db)) (lookup "v1" "PersistentVolumeClaim" $ns (printf "data-%s-0" $full)) (lookup "v1" "PersistentVolumeClaim" $ns (printf "%s-backup" $full))) -}}
{{- fail (printf "the Secret %s with the signing key of this server is gone, but its data is still here. Nothing was changed. Bring the Secret back from your safe copy: under another name, with synapse.existingSecret. Only if the data may be lost: delete the volume claims data-%s-0, data-%s-0 and %s-backup first" $full $full $db $full) -}}
{{- end -}}
{{- if eq $v.database.mode "external" -}}
{{- include "common.validate.required" (dict "value" $v.database.external.host "name" "database.external.host" "hint" "address of your PostgreSQL server") -}}
{{- include "common.validate.required" (dict "value" $v.database.external.existingSecret "name" "database.external.existingSecret" "hint" "a Secret with the key db-password") -}}
{{- if lookup "apps/v1" "StatefulSet" $ns $db -}}{{ fail (printf "your people and messages are in the chart's own database, and database.mode=external would leave them behind. Copy them first (README, Move to another database), then: kubectl delete statefulset %s" $db) }}{{- end -}}
{{- end -}}
{{- if and $v.backup.enabled (not $v.persistence.backup.enabled) (not $v.objectStorage.enabled) -}}{{ fail "backup.enabled needs a place that stays: persistence.backup.enabled or objectStorage.enabled" }}{{- end -}}
{{- if $v.objectStorage.enabled -}}
{{- if not $v.backup.enabled -}}{{ fail "objectStorage is for the backups: set backup.enabled too. Synapse itself keeps its media on the volume" }}{{- end -}}
{{- include "common.validate.required" (dict "value" $v.objectStorage.bucket "name" "objectStorage.bucket" "hint" "the bucket for the backups") -}}
{{- include "common.validate.required" (dict "value" $v.objectStorage.existingSecret "name" "objectStorage.existingSecret" "hint" "a Secret with the two keys of the bucket") -}}
{{- end -}}
{{- if and $v.monitoring.serviceMonitor.enabled (not $v.monitoring.metrics.enabled) -}}{{ fail "monitoring.serviceMonitor needs monitoring.metrics.enabled" }}{{- end -}}
{{- $own := dict "server_name" "synapse.serverName" "public_baseurl" "exposure.host" "listeners" "" "pid_file" "" "log_config" "synapse.logLevel" "database" "database" "databases" "database" "media_store_path" "" "signing_key" "synapse.existingSecret" "signing_key_path" "synapse.existingSecret"
  "registration_shared_secret" "synapse.existingSecret" "registration_shared_secret_path" "synapse.existingSecret" "macaroon_secret_key" "synapse.existingSecret" "macaroon_secret_key_path" "synapse.existingSecret" "form_secret" "synapse.existingSecret" "form_secret_path" "synapse.existingSecret"
  "enable_registration" "synapse.registration" "registration_requires_token" "synapse.registration" "enable_registration_without_verification" "synapse.registration" "trusted_key_servers" "synapse.federation.trustedKeyServers" "federation_domain_whitelist" "synapse.federation.allowedDomains"
  "url_preview_enabled" "synapse.urlPreviews.enabled" "url_preview_ip_range_blacklist" "synapse.urlPreviews.blockedNetworks" "max_upload_size" "uploadMaxSize" "enable_metrics" "monitoring.metrics.enabled" "oidc_providers" "auth.oidc" "oidc_config" "auth.oidc"
  "turn_uris" "synapse.turn" "turn_shared_secret" "synapse.turn" "turn_shared_secret_path" "synapse.turn" "media_storage_providers" "" "worker_app" "" "instance_map" "" "stream_writers" "" "redis" "" -}}
{{- range $k, $_ := $a.config -}}
{{- if hasKey $own $k -}}{{ fail (printf "synapse.config.%s is set by the chart%s" $k (ternary (printf ": use %s" (index $own $k)) "" (ne (index $own $k) ""))) }}{{- end -}}
{{- end -}}
{{- if kindIs "map" (index $a.config "email") -}}{{- range $k, $_ := index $a.config "email" -}}{{- if regexMatch "^(smtp_|force_tls|enable_tls|require_transport_security|notif_from)" $k -}}{{ fail (printf "synapse.config.email.%s is set by the chart: use synapse.smtp" $k) }}{{- end -}}{{- end -}}{{- end -}}
{{- end -}}

{{/* homeserver.yaml, without anything secret. prepare.py adds the keys and passwords in the pod.
     rc_login: a whole company often comes from one address. With Synapse's own limit, the sixth person of the first morning would wait for minutes.
     The limits per account, which stop guessing, are Synapse's own. */}}
{{- define "syn.homeserver" -}}
{{- $v := .Values -}}{{- $a := $v.synapse -}}{{- $d := $v.database -}}{{- $ext := eq $d.mode "external" -}}{{- $o := $v.auth.oidc -}}{{- $nowhere := list "0.0.0.0/0" "::/0" -}}
{{- $inside := list "127.0.0.0/8" "10.0.0.0/8" "172.16.0.0/12" "192.168.0.0/16" "100.64.0.0/10" "192.0.0.0/24" "169.254.0.0/16" "192.88.99.0/24" "198.18.0.0/15" "192.0.2.0/24" "198.51.100.0/24" "203.0.113.0/24" "224.0.0.0/4" "240.0.0.0/4" "::1/128" "fe80::/10" "fc00::/7" "64:ff9b::/96" "2001:db8::/32" "ff00::/8" "fec0::/10" -}}
{{- $p := index (dict "small" (list 0.5 10) "medium" (list 1.0 15) "large" (list 2.0 30)) $v.size -}}
{{- $listeners := list (dict "port" 8008 "type" "http" "tls" false "x_forwarded" true "resources" (list (dict "names" (ternary (list "client" "federation") (list "client") $a.federation.enabled) "compress" false))) -}}
{{- if $v.monitoring.metrics.enabled }}{{ $listeners = append $listeners (dict "port" 9000 "type" "metrics") }}{{ end -}}
{{- $args := dict "user" $d.user "dbname" $d.name "host" (ternary $d.external.host (printf "%s-db" (include "common.names.fullname" .)) $ext) "port" (ternary (int $d.external.port) 5432 $ext) "sslmode" (ternary $d.external.sslMode "disable" $ext)
  "application_name" "synapse" "connect_timeout" 10 "keepalives_idle" 10 "keepalives_interval" 5 "keepalives_count" 3 "cp_min" 2 "cp_max" (index $p 1)
  "options" "-c tcp_keepalives_idle=60 -c tcp_keepalives_interval=10 -c tcp_keepalives_count=3" -}}      {{- /* so that the database, too, notices a pod that is gone */ -}}
{{- if and $ext (eq $d.external.sslMode "verify-full") }}{{ $_ := set $args "sslrootcert" (ternary "/prepared/ca.pem" "/etc/pki/ca-trust/extracted/pem/tls-ca-bundle.pem" (ne $v.trustedCA.existingConfigMap "")) }}{{ end -}}
{{- $c := dict "server_name" (include "syn.serverName" .) "public_baseurl" (printf "%s/" (include "syn.url" .)) "pid_file" "/tmp/homeserver.pid" "log_config" "/config/log.json" "listeners" $listeners
  "database" (dict "name" "psycopg2" "args" $args) "media_store_path" "/data/media_store" "max_upload_size" $v.uploadMaxSize "caches" (dict "global_factor" (index $p 0))
  "report_stats" false "enable_metrics" $v.monitoring.metrics.enabled
  "enable_registration" (ne $a.registration "none") "registration_requires_token" (eq $a.registration "invite") "allow_guest_access" false "enable_3pid_lookup" false
  "allow_public_rooms_without_auth" false "allow_public_rooms_over_federation" false "require_auth_for_profile_requests" true "allow_device_name_lookup_over_federation" false
  "password_config" (dict "enabled" (not $o.only) "policy" (dict "enabled" true "minimum_length" 10)) "turn_allow_guests" false
  "rc_login" (dict "address" (dict "per_second" 0.05 "burst_count" 30))
  "push" (dict "enabled" true "include_content" $a.push.content)
  "url_preview_enabled" $a.urlPreviews.enabled "url_preview_ip_range_blacklist" (concat $inside $a.urlPreviews.blockedNetworks) -}}
{{- if eq $a.registration "all" }}{{ $_ := set $c "registrations_require_3pid" (list "email") }}{{ end -}}
{{- /* Nothing leaves the cluster. Synapse knows two lists of addresses that it never connects to: the first for phones' push servers, the second for other Matrix servers and identity servers. */ -}}
{{- $_ := set $c "ip_range_blacklist" (ternary $inside $nowhere $a.push.enabled) -}}
{{- $_ := set $c "federation_ip_range_blacklist" (ternary $inside $nowhere $a.federation.enabled) -}}
{{- if $a.federation.allowedNetworks }}{{ $_ := set $c "chart" (dict "federation-networks" $a.federation.allowedNetworks) }}{{ end -}}      {{- /* prepare.py takes them out of the list above */ -}}
{{- $servers := list }}{{ range $a.federation.trustedKeyServers }}{{ $servers = append $servers (dict "server_name" .) }}{{ end -}}
{{- $_ := set $c "trusted_key_servers" $servers }}{{ $_ := set $c "suppress_key_server_warning" true -}}
{{- if $a.federation.enabled -}}
{{- if $a.federation.allowedDomains }}{{ $_ := set $c "federation_domain_whitelist" $a.federation.allowedDomains }}{{ end -}}
{{- $_ := set $c "serve_server_wellknown" (eq (include "syn.serverName" .) $v.exposure.host) -}}
{{- else -}}
{{- $_ := set $c "federation_domain_whitelist" list }}{{ $_ := set $c "allow_profile_lookup_over_federation" false -}}
{{- end -}}
{{- if $v.element.enabled }}{{ $_ := set $c "sso" (dict "client_whitelist" (list (printf "https://%s/" $v.element.exposure.host))) }}{{ end -}}
{{- if $a.turn.uris }}{{ $_ := set $c "turn_uris" $a.turn.uris }}{{ end -}}
{{- if $a.smtp.enabled -}}
{{- $m := dict "smtp_host" $a.smtp.host "smtp_port" (int $a.smtp.port) "force_tls" (and $a.smtp.tls (eq (int $a.smtp.port) 465)) "require_transport_security" $a.smtp.tls "enable_tls" $a.smtp.tls "notif_from" (printf "%s <%s>" (replace "%" "%%" $a.smtp.fromName) $a.smtp.from) "app_name" $a.smtp.fromName "enable_notifs" false -}}
{{- if $a.smtp.username }}{{ $_ := set $m "smtp_user" $a.smtp.username }}{{ end -}}
{{- if $v.element.enabled }}{{ $_ := set $m "client_base_url" (printf "https://%s" $v.element.exposure.host) }}{{ $_ := set $m "invite_client_location" (printf "https://%s" $v.element.exposure.host) }}{{ end -}}
{{- $_ := set $c "email" $m -}}
{{- end -}}
{{- if $o.enabled -}}
{{- $i := dict "idp_id" "company" "idp_name" $o.displayName "issuer" $o.issuer "client_id" $o.clientId "scopes" $o.scopes "enable_registration" $o.registration "allow_existing_users" $o.linkAccounts
  "user_mapping_provider" (dict "config" (dict "localpart_template" (printf "{{ user.%s }}" $o.usernameClaim) "display_name_template" "{{ user.name }}" "email_template" "{{ user.email }}")) -}}
{{- if $o.allowedGroups }}{{ $_ := set $i "attribute_requirements" (list (dict "attribute" $o.groupsClaim "one_of" $o.allowedGroups)) }}{{ end -}}
{{- $_ := set $c "oidc_providers" (list $i) -}}
{{- end -}}
{{- mergeOverwrite $c (deepCopy $a.config) | toJson -}}
{{- end -}}

{{- define "syn.log" -}}
{{- $a := .Values.synapse -}}{{- $level := index (dict "error" "ERROR" "warn" "WARNING" "info" "INFO" "debug" "DEBUG") $a.logLevel -}}
{{- $form := ternary (dict "class" "synapse.logging.TerseJsonFormatter") (dict "format" "%(asctime)s %(levelname)s %(name)s %(request)s %(message)s") $a.jsonLogs -}}
{{- dict "version" 1 "disable_existing_loggers" false "formatters" (dict "line" $form) "handlers" (dict "console" (dict "class" "logging.StreamHandler" "formatter" "line")) "root" (dict "level" $level "handlers" (list "console")) "loggers" (dict "synapse.storage.SQL" (dict "level" "INFO")) | toJson -}}
{{- end -}}

{{/* config.json of Element Web. */}}
{{- define "syn.element" -}}
{{- $v := .Values -}}{{- $a := $v.synapse -}}{{- $e := $v.element -}}{{- $here := printf "https://%s" $e.exposure.host -}}{{- $calls := gt (len $a.turn.uris) 0 -}}
{{- $c := dict "default_server_config" (dict "m.homeserver" (dict "base_url" (include "syn.url" .) "server_name" (include "syn.serverName" .))) "brand" $e.brand "disable_custom_urls" true "disable_guests" true "disable_3pid_login" (not $a.smtp.enabled)
  "enable_client_well_known_lookups" false "integrations_ui_url" nil "integrations_rest_url" nil "integrations_widgets_urls" list "jitsi" (dict "preferred_domain" $e.exposure.host) "element_call" (dict "disable" true)
  "show_labs_settings" false "room_directory" (dict "servers" (list (include "syn.serverName" .))) "permalink_prefix" $here "mobile_guide_toast" false "desktop_builds" (dict "available" false) "mobile_builds" (dict "ios" nil "android" nil "fdroid" nil)
  "branding" (dict "auth_footer_links" list "logo_link_url" $here) "sso_redirect_options" (dict "immediate" $v.auth.oidc.only)
  "setting_defaults" (dict "fallbackICEServerAllowed" false "UIFeature.voip" $calls "UIFeature.identityServer" false "UIFeature.thirdPartyId" $a.smtp.enabled "UIFeature.feedback" false "UIFeature.widgets" false "UIFeature.locationSharing" false "UIFeature.shareSocial" false
    "UIFeature.registration" (ne $a.registration "none") "UIFeature.passwordReset" (and $a.smtp.enabled (not $v.auth.oidc.only)) "UIFeature.urlPreviews" $a.urlPreviews.enabled) -}}
{{- mergeOverwrite $c (deepCopy $e.config) | toPrettyJson -}}
{{- end -}}

{{/* What a browser may load, and from where. */}}
{{- define "syn.csp" -}}
{{- $more := join " " (prepend .Values.element.allowedOrigins (include "syn.url" .)) -}}
default-src 'none'; script-src 'self' 'wasm-unsafe-eval'; style-src 'self' 'unsafe-inline'; font-src 'self' data:; img-src 'self' blob: data: {{ $more }}; media-src 'self' blob: data: {{ $more }}; connect-src 'self' blob: {{ $more }}; frame-src 'self' blob: {{ $more }}; worker-src 'self' blob:; manifest-src 'self'; form-action 'self'; base-uri 'self'; frame-ancestors 'self'
{{- end -}}

{{/* Settings of every pod of this chart, except the database and Element Web. */}}
{{- define "syn.pod" -}}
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

{{/* A small step in Python, with Synapse's own image. */}}
{{- define "syn.step" -}}
image: {{ include "syn.image" . }}
imagePullPolicy: {{ .Values.image.pullPolicy }}
{{ include "common.security.container" . }}
{{- end -}}
{{- define "syn.small" -}}
resources:
  requests: {cpu: 10m, memory: 48Mi}
  limits: {memory: 256Mi}
{{- end -}}

{{- define "syn.stepEnv" -}}
- {name: PYTHONDONTWRITEBYTECODE, value: "1"}
- {name: PYTHONUNBUFFERED, value: "1"}
- {name: SERVER, value: {{ include "syn.service" . | quote }}}
- {name: ADMIN, value: {{ .Values.synapse.admin.username | quote }}}
- {name: ADOPT, value: {{ .Values.synapse.adoptDatabase | quote }}}
- {name: SECRET, value: {{ include "syn.secret" . }}}
{{- end -}}

{{/* First step of every pod that needs Synapse's settings. .data: with the media volume. */}}
{{- define "syn.prepareStep" -}}
{{- $ := .context -}}
- name: prepare
  {{- include "syn.step" $ | nindent 2 }}
  {{- include "syn.small" $ | nindent 2 }}
  command: [python, /scripts/prepare.py{{ if .data }}, server{{ end }}]
  env: {{- include "syn.stepEnv" $ | nindent 4 }}
  volumeMounts:
    - {name: scripts, mountPath: /scripts, readOnly: true}
    - {name: config, mountPath: /config, readOnly: true}
    - {name: secrets, mountPath: /secrets, readOnly: true}
    - {name: prepared, mountPath: /prepared}
    {{- if .data }}
    - {name: data, mountPath: /data}
    {{- end }}
    {{- if $.Values.synapse.variables.existingSecret }}
    - {name: variables, mountPath: /variables, readOnly: true}
    {{- end }}
    {{- if $.Values.trustedCA.existingConfigMap }}
    - {name: company-ca, mountPath: /company-ca, readOnly: true}
    {{- end }}
{{- end -}}

{{- define "syn.volumes" -}}
{{- $v := .Values -}}{{- $full := include "common.names.fullname" . -}}
- {name: scripts, configMap: {name: {{ $full }}-scripts}}
- {name: config, configMap: {name: {{ $full }}}}
- {name: prepared, emptyDir: {medium: Memory, sizeLimit: 8Mi}}
- {name: tmp, emptyDir: {}}
- name: secrets
  projected:
    sources:
      - secret: {name: {{ include "syn.secret" . }}}
      - secret: {name: {{ include "syn.dbSecret" . }}, items: [{key: db-password, path: db-password}]}
      {{- with include "syn.smtpSecret" . }}
      - secret: {name: {{ . }}, items: [{key: smtp-password, path: smtp-password}]}
      {{- end }}
      {{- if $v.synapse.turn.uris }}
      - secret: {name: {{ $v.synapse.turn.existingSecret }}, items: [{key: turn-secret, path: turn-secret}]}
      {{- end }}
      {{- if $v.auth.oidc.enabled }}
      - secret: {name: {{ $v.auth.oidc.existingSecret }}, items: [{key: oidc-client-secret, path: oidc-client-secret}]}
      {{- end }}
      {{- if $v.demo.enabled }}
      - secret: {name: {{ $full }}-demo}
      {{- end }}
{{- with $v.synapse.variables.existingSecret }}
- {name: variables, secret: {secretName: {{ . }}}}
{{- end }}
{{- with $v.trustedCA.existingConfigMap }}
- {name: company-ca, configMap: {name: {{ . }}}}
{{- end }}
{{- end -}}

{{/* How PostgreSQL is reached, for pg_dump and psql. */}}
{{- define "syn.dbEnv" -}}
{{- $d := .Values.database -}}{{- $ext := eq $d.mode "external" -}}{{- $e := $d.external -}}
- {name: PGHOST, value: {{ ternary $e.host (printf "%s-db" (include "common.names.fullname" .)) $ext | quote }}}
- {name: PGPORT, value: {{ ternary (int $e.port) 5432 $ext | quote }}}
- {name: PGDATABASE, value: {{ $d.name | quote }}}
- {name: PGUSER, value: {{ $d.user | quote }}}
- {name: PGPASSWORD, valueFrom: {secretKeyRef: {name: {{ include "syn.dbSecret" . }}, key: db-password}}}
- {name: PGSSLMODE, value: {{ ternary $e.sslMode "disable" $ext }}}
{{- if and $ext (eq $e.sslMode "verify-full") }}
- {name: PGSSLROOTCERT, value: {{ ternary "/prepared/ca.pem" "/etc/pki/ca-trust/extracted/pem/tls-ca-bundle.pem" (ne .Values.trustedCA.existingConfigMap "") }}}
{{- end }}
{{- end -}}

{{- define "syn.resources" -}}
{{- if .Values.resources -}}
{{- toYaml .Values.resources -}}
{{- else -}}
{{- $p := index (dict "small" (list "100m" "256Mi" "1Gi") "medium" (list "500m" "1Gi" "3Gi") "large" (list "1" "3Gi" "8Gi")) .Values.size -}}
requests: {cpu: {{ index $p 0 | quote }}, memory: {{ index $p 1 }}}
limits: {memory: {{ index $p 2 }}}
{{- end -}}
{{- end -}}

{{- define "syn.backupEnv" -}}
{{- $o := .Values.objectStorage -}}
{{ include "syn.stepEnv" . }}
- {name: NAME, value: {{ include "common.names.fullname" . }}}
- {name: APP, value: "Synapse {{ .Chart.AppVersion }}"}
- {name: KEEP, value: {{ .Values.backup.keep | quote }}}
- {name: VOLUME, value: {{ .Values.persistence.backup.enabled | quote }}}
- {name: RESTORE, value: {{ .Values.backup.restore | quote }}}
- {name: INCOMPLETE, value: {{ .Values.backup.restoreIncomplete | quote }}}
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
