{{- define "pgadmin.secret" -}}{{ default (include "common.names.fullname" .) .Values.pgadmin.admin.existingSecret }}{{- end -}}
{{- define "pgadmin.hasCa" -}}{{ if or .Values.trustedCA.existingConfigMap .Values.trustedCA.openshift }}true{{ end }}{{- end -}}
{{- define "pgadmin.url" -}}
{{- if .Values.exposure.host -}}{{ ternary "https" "http" .Values.exposure.tls.enabled }}://{{ .Values.exposure.host }}
{{- else -}}http://{{ include "common.names.fullname" . }}:8080{{- end -}}
{{- end -}}

{{- define "pgadmin.validate" -}}
{{- $v := .Values -}}
{{- if and (ne $v.exposure.type "none") (not $v.exposure.host) -}}{{ fail "exposure.host is required: the public name of pgAdmin (or set exposure.type=none)" }}{{- end -}}
{{- if eq $v.auth.type "oidc" -}}
{{- include "common.validate.required" (dict "value" $v.auth.oidc.issuer "name" "auth.oidc.issuer" "hint" "the address of the sign-in service") -}}
{{- include "common.validate.required" (dict "value" $v.auth.oidc.existingSecret "name" "auth.oidc.existingSecret" "hint" "a Secret with the key oidc-client-secret") -}}
{{- if $v.auth.oidc.allowedGroups -}}{{- range $v.auth.oidc.adminGroups -}}{{- if not (has . $v.auth.oidc.allowedGroups) -}}{{ fail (printf "auth.oidc.allowedGroups must contain %q too, otherwise these administrators cannot get in" .) }}{{- end -}}{{- end -}}{{- end -}}
{{- end -}}
{{- end -}}

{{- define "pgadmin.settings" -}}
{{- $s := dict "https" (hasPrefix "https:" (include "pgadmin.url" .)) "config" .Values.pgadmin.config -}}
{{- if eq .Values.auth.type "oidc" }}{{ $_ := set $s "oidc" (omit .Values.auth.oidc "existingSecret") }}{{ end -}}
{{- toPrettyJson $s -}}
{{- end -}}

{{- define "pgadmin.servers" -}}
{{- $l := .Values.servers -}}
{{- if .Values.demo.enabled }}{{ $l = prepend $l (dict "name" "Example shop" "group" "Demo" "host" (printf "%s-demo" (include "common.names.fullname" .)) "database" "shop" "username" "shop") }}{{ end -}}
{{- $m := dict -}}
{{- range $i, $s := $l -}}
{{- $p := dict "sslmode" (default "prefer" $s.sslMode) "connect_timeout" 10 -}}
{{- $_ := set $m (toString (add1 $i)) (dict "Name" $s.name "Group" (default "Servers" $s.group) "Host" $s.host "Port" (int (default 5432 $s.port)) "MaintenanceDB" (default "postgres" $s.database) "Username" (default "postgres" $s.username) "Shared" true "ConnectionParameters" $p) -}}
{{- end -}}
{{- toPrettyJson (dict "Servers" $m) -}}
{{- end -}}

{{- define "pgadmin.env" -}}
- {name: HOME, value: /tmp}
- {name: PYTHONPATH, value: /scripts}
- {name: PYTHONDONTWRITEBYTECODE, value: "1"}
{{- $check := false }}{{ range .Values.servers }}{{ if hasPrefix "verify-" (default "" .sslMode) }}{{ $check = true }}{{ end }}{{ end }}
{{- if $check }}
# Not in the server's entry: pgAdmin never passes paths on to the people a server is shared with.
- {name: PGSSLROOTCERT, value: {{ ternary "/config/ca.pem" "/etc/pki/ca-trust/extracted/pem/tls-ca-bundle.pem" (eq (include "pgadmin.hasCa" .) "true") }}}
{{- end }}
{{- if include "pgadmin.hasCa" . }}
- {name: SSL_CERT_FILE, value: /config/ca.pem}
- {name: REQUESTS_CA_BUNDLE, value: /config/ca.pem}
{{- end }}
{{- end -}}

{{- define "pgadmin.mounts" -}}
- {name: tmp, mountPath: /tmp}
- {name: config, mountPath: /config}
- {name: data, mountPath: /var/lib/pgadmin}
- {name: settings, mountPath: /settings, readOnly: true}
- {name: scripts, mountPath: /scripts, readOnly: true}
{{- if eq .Values.auth.type "oidc" }}
- {name: oidc, mountPath: /oidc, readOnly: true}
{{- end }}
{{- end -}}

{{- define "pgadmin.container" -}}
image: {{ include "common.images.image" (dict "image" .Values.image "context" $) }}
imagePullPolicy: {{ .Values.image.pullPolicy }}
{{ include "common.security.container" . }}
{{- end -}}

{{- define "pgadmin.pod" -}}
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
