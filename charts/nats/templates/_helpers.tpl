{{- define "nats.replicas" -}}{{ ternary (int .Values.ha.replicas) 1 .Values.ha.enabled }}{{- end -}}
{{- define "nats.headless" -}}{{ include "common.names.fullname" . | trunc 54 | trimSuffix "-" }}-headless{{- end -}}
{{- define "nats.secret" -}}{{ default (include "common.names.fullname" .) .Values.nats.existingSecret }}{{- end -}}
{{- define "nats.tlsSecret" -}}{{ default (printf "%s-tls" (include "common.names.fullname" .)) .Values.tls.existingSecret }}{{- end -}}
{{- define "nats.certs" -}}{{ if or .Values.tls.enabled .Values.ha.enabled }}true{{ end }}{{- end -}}
{{- define "nats.exposed" -}}{{ if .Values.nats.websocket.enabled }}{{ include "common.exposure.type" . }}{{ end }}{{- end -}}
{{/* The first user: helm test and the demo work as this one. */}}
{{- define "nats.firstUser" -}}{{ (first (first .Values.nats.accounts).users).name }}{{- end -}}

{{- define "nats.validate" -}}
{{- $v := .Values -}}{{- $full := include "common.names.fullname" . -}}
{{- if and $v.ha.enabled (not $v.persistence.data.enabled) -}}{{ fail "ha.enabled needs persistence.data.enabled: a server that restarts empty can lose messages that were confirmed" }}{{- end -}}
{{- $old := lookup "apps/v1" "StatefulSet" .Release.Namespace $full -}}
{{- if $old -}}
{{- if ne (gt (int $old.spec.replicas) 1) $v.ha.enabled -}}
{{- if $v.persistence.data.enabled -}}{{ fail "ha.enabled cannot change on an existing release: NATS doesn't take over the streams of a single server into several servers, or back. Install a second release and copy the streams, see \"From one server to three\" in the README. Nothing was changed" }}{{- end -}}
{{- end -}}
{{- end -}}
{{- $users := dict "sys" true -}}{{- $accounts := dict "SYS" true -}}
{{- range $a := $v.nats.accounts -}}
{{- if hasKey $accounts $a.name -}}{{ fail (printf "nats.accounts: the name %q is used twice, or it is SYS, the server's own account" $a.name) }}{{- end -}}
{{- $_ := set $accounts $a.name true -}}
{{- range $u := $a.users -}}
{{- if hasKey $users $u.name -}}{{ fail (printf "nats.accounts: the user %q exists twice, or it is sys, the server's own user. A user belongs to one account" $u.name) }}{{- end -}}
{{- $_ := set $users $u.name true -}}
{{- end -}}
{{- end -}}
{{- range $s := $v.nats.streams -}}
{{- if or (not (hasKey $users $s.user)) (eq $s.user "sys") -}}{{ fail (printf "nats.streams: stream %q needs a user of nats.accounts, not %q" $s.name (toString $s.user)) }}{{- end -}}
{{- end -}}
{{- if and (or $v.nats.streams $v.demo.enabled) (not $v.nats.jetstream.enabled) -}}{{ fail "nats.streams and demo.enabled need nats.jetstream.enabled" }}{{- end -}}
{{- if and $v.tls.verifyClients (not $v.tls.enabled) -}}{{ fail "tls.verifyClients needs tls.enabled" }}{{- end -}}
{{- if include "nats.exposed" . | regexMatch "route|ingress" -}}{{- include "common.validate.required" (dict "value" $v.exposure.host "name" "exposure.host" "hint" "the public name for web sockets, or set exposure.type=none") -}}{{- end -}}
{{- if and $v.monitoring.serviceMonitor.enabled (not $v.monitoring.exporter.enabled) -}}{{ fail "monitoring.serviceMonitor.enabled needs monitoring.exporter.enabled" }}{{- end -}}
{{- if and $v.monitoring.rules.enabled (not $v.monitoring.serviceMonitor.enabled) -}}{{ fail "monitoring.rules.enabled needs monitoring.serviceMonitor.enabled" }}{{- end -}}
{{- range $k, $_ := $v.nats.config -}}
{{- if has $k (list "accounts" "authorization" "users" "cluster" "jetstream" "tls" "websocket" "port" "listen" "host" "http" "http_port" "https" "https_port" "server_name" "system_account" "pid_file" "no_auth_user" "include" "operator" "resolver") -}}
{{- fail (printf "nats.config.%s is set by the chart: use its own option (nats.accounts, nats.jetstream, nats.websocket, tls, ha)" $k) -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{/* The server's settings. @@name@@ is filled in by start.sh, in memory. NATS reads JSON, but not the way toJson writes "<>&": toRawJson. */}}
{{- define "nats.config" -}}
{{- $v := .Values -}}{{- $full := include "common.names.fullname" . -}}{{- $hl := printf "%s.%s.svc" (include "nats.headless" .) .Release.Namespace -}}
{{- $files := dict "cert_file" "/tls/tls.crt" "key_file" "/tls/tls.key" "ca_file" "/tls/ca.crt" -}}
{{- $c := dict "server_name" "@@pod@@" "port" 4222 "http" "0.0.0.0:8222" "pid_file" "/run/nats/nats.pid" "lame_duck_duration" "30s" "lame_duck_grace_period" "5s" "system_account" "SYS" -}}
{{- $accounts := dict "SYS" (dict "users" (list (dict "user" "sys" "password" "@@sys-password@@"))) -}}
{{- range $a := $v.nats.accounts -}}
{{- $users := list -}}
{{- range $u := $a.users -}}{{- $users = append $users (merge (dict "user" $u.name "password" (printf "@@%s-password@@" $u.name)) (omit $u "name")) -}}{{- end -}}
{{- $acc := merge (dict "users" $users) (omit $a "name" "users" "limits") -}}
{{- if $v.nats.jetstream.enabled -}}{{- $_ := set $acc "jetstream" (default true $a.limits) -}}{{- end -}}
{{- $_ := set $accounts $a.name $acc -}}
{{- end -}}
{{- $_ := set $c "accounts" $accounts -}}
{{- if $v.nats.jetstream.enabled -}}
{{- $js := dict "store_dir" "/data" "max_file_store" "@@storage@@" "max_memory_store" "@@memory@@" "sync_interval" $v.nats.jetstream.syncInterval -}}
{{- if $v.nats.jetstream.encryption -}}{{- $_ := set $js "cipher" "aes" -}}{{- $_ := set $js "key" "@@jetstream-key@@" -}}{{- end -}}
{{- $_ := set $c "jetstream" $js -}}
{{- end -}}
{{- if $v.tls.enabled -}}{{- $_ := set $c "tls" (merge (dict "timeout" 5 "verify" $v.tls.verifyClients) $files) -}}{{- end -}}
{{- if $v.ha.enabled -}}
{{- $routes := list -}}{{- range $i := until (int $v.ha.replicas) -}}{{- $routes = append $routes (printf "nats-route://%s-%d.%s:6222" $full $i $hl) -}}{{- end -}}
{{- $_ := set $c "cluster" (dict "name" $full "port" 6222 "no_advertise" true "routes" $routes "tls" (merge (dict "timeout" 5 "verify" true) $files)) -}}
{{- end -}}
{{- with $v.nats.websocket -}}{{- if .enabled -}}
{{- $ws := dict "port" 8080 "no_tls" true "compression" true -}}{{- if .allowedOrigins -}}{{- $_ := set $ws "allowed_origins" .allowedOrigins -}}{{- end -}}
{{- $_ := set $c "websocket" $ws -}}
{{- end -}}{{- end -}}
{{- toRawJson (merge $c (deepCopy $v.nats.config)) -}}
{{- end -}}

{{/* What the pods with the nats command have in common: test, prepared streams, demo. */}}
{{- define "nats.client.pod" -}}
serviceAccountName: {{ include "common.names.serviceAccount" . }}
automountServiceAccountToken: false
enableServiceLinks: false
{{- include "common.images.pullSecrets" . | nindent 0 }}
{{- include "common.security.pod" . | nindent 0 }}
volumes:
  - {name: scripts, configMap: {name: {{ include "common.names.fullname" . }}-scripts}}
  - {name: secrets, secret: {secretName: {{ include "nats.secret" . }}}}
  - {name: tmp, emptyDir: {}}
  {{- if .Values.tls.enabled }}
  - {name: tls, secret: {secretName: {{ include "nats.tlsSecret" . }}}}
  {{- end }}
  {{- if .Values.nats.streams }}
  - {name: streams, configMap: {name: {{ include "common.names.fullname" . }}-streams}}
  {{- end }}
{{- end -}}

{{- define "nats.client.container" -}}
image: {{ include "common.images.image" (dict "image" .Values.client.image "context" $) }}
imagePullPolicy: {{ .Values.client.image.pullPolicy }}
{{ include "common.security.container" . }}
env:
  - {name: SERVER, value: {{ include "common.names.fullname" . }}.{{ .Release.Namespace }}.svc}
  - {name: PORT, value: {{ .Values.service.port | quote }}}
  - {name: FIRST_SERVER, value: {{ include "common.names.fullname" . }}-0.{{ include "nats.headless" . }}.{{ .Release.Namespace }}.svc}
  - {name: FIRST_USER, value: {{ include "nats.firstUser" . | quote }}}
  - {name: REPLICAS, value: {{ include "nats.replicas" . | quote }}}
  - {name: TLS, value: {{ .Values.tls.enabled | quote }}}
  - {name: TLS_VERIFY, value: {{ .Values.tls.verifyClients | quote }}}
  - {name: JETSTREAM, value: {{ .Values.nats.jetstream.enabled | quote }}}
  - {name: NETWORK_POLICY, value: {{ .Values.networkPolicy.enabled | quote }}}
  - {name: WEBSOCKET, value: {{ .Values.nats.websocket.enabled | quote }}}
  - {name: RESTRICTED, value: {{ hasKey (first (first .Values.nats.accounts).users) "permissions" | quote }}}
resources:
  requests: {cpu: 20m, memory: 32Mi}
  limits: {memory: 128Mi}
volumeMounts:
  - {name: scripts, mountPath: /scripts, readOnly: true}
  - {name: secrets, mountPath: /secrets, readOnly: true}
  - {name: tmp, mountPath: /tmp}
  {{- if .Values.tls.enabled }}
  - {name: tls, mountPath: /tls, readOnly: true}
  {{- end }}
  {{- if .Values.nats.streams }}
  - {name: streams, mountPath: /streams, readOnly: true}
  {{- end }}
{{- end -}}
