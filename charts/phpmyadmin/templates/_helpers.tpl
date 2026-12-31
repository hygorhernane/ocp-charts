{{- define "phpmyadmin.secret" -}}{{ default (include "common.names.fullname" .) .Values.phpmyadmin.existingSecret }}{{- end -}}
{{- define "phpmyadmin.dbSecret" -}}{{ if eq .Values.database.mode "external" }}{{ .Values.database.external.existingSecret }}{{ else }}{{ include "phpmyadmin.secret" . }}{{ end }}{{- end -}}
{{/* bundled | external | none */}}
{{- define "phpmyadmin.cache" -}}{{ if ne .Values.cache.mode "auto" }}{{ .Values.cache.mode }}{{ else }}{{ ternary "bundled" "none" .Values.ha.enabled }}{{ end }}{{- end -}}
{{- define "phpmyadmin.cacheSecret" -}}{{ if eq (include "phpmyadmin.cache" .) "external" }}{{ .Values.cache.external.existingSecret }}{{ else }}{{ include "phpmyadmin.secret" . }}{{ end }}{{- end -}}
{{- define "phpmyadmin.hasCa" -}}{{ if or .Values.trustedCA.existingConfigMap .Values.trustedCA.openshift }}true{{ end }}{{- end -}}
{{- define "phpmyadmin.children" -}}{{ if .Values.php.maxChildren }}{{ int .Values.php.maxChildren }}{{ else }}{{ index (dict "small" 5 "medium" 15 "large" 30) .Values.size }}{{ end }}{{- end -}}
{{- define "phpmyadmin.url" -}}
{{- if .Values.exposure.host -}}{{ ternary "https" "http" .Values.exposure.tls.enabled }}://{{ .Values.exposure.host }}{{- end -}}
{{- end -}}

{{/* image | copy */}}
{{- define "phpmyadmin.codeVolume" -}}
{{- if ne .Values.codeVolume.type "auto" -}}{{ .Values.codeVolume.type }}
{{- else if semverCompare ">=1.35.0-0" .Capabilities.KubeVersion.Version -}}image
{{- else if and (eq (include "common.capabilities.isOpenShift" .) "true") (semverCompare ">=1.33.0-0" .Capabilities.KubeVersion.Version) -}}image
{{- else -}}copy{{- end -}}
{{- end -}}

{{- define "phpmyadmin.validate" -}}
{{- $v := .Values -}}
{{- if and (ne $v.exposure.type "none") (not $v.exposure.host) -}}{{ fail "exposure.host is required: the public name of phpMyAdmin (or set exposure.type=none)" }}{{- end -}}
{{- if not (or $v.servers $v.demo.enabled) -}}{{ fail "servers is empty: list at least one database server (name and host), or set demo.enabled=true for a first look" }}{{- end -}}
{{- $names := list -}}
{{- range $v.servers -}}{{- if has .name $names -}}{{ fail (printf "servers: the name %q is there twice" .name) }}{{- end -}}{{- $names = append $names .name -}}{{- end -}}
{{- if and $v.demo.enabled (has "Example shop" $names) -}}{{ fail "servers: \"Example shop\" is the name of the demo's server; choose another one" }}{{- end -}}
{{- if and $v.ha.enabled (eq (include "phpmyadmin.cache" .) "none") -}}{{ fail "ha.enabled needs cache.mode auto, bundled or external: the pods must share who is signed in" }}{{- end -}}
{{- if eq (include "phpmyadmin.cache" .) "external" -}}{{- include "common.validate.required" (dict "value" $v.cache.external.host "name" "cache.external.host" "hint" "address of your Valkey or Redis") -}}{{- end -}}
{{- if eq $v.database.mode "external" -}}
{{- include "common.validate.required" (dict "value" $v.database.external.host "name" "database.external.host" "hint" "address of the server for saved queries") -}}
{{- include "common.validate.required" (dict "value" $v.database.external.existingSecret "name" "database.external.existingSecret" "hint" "a Secret with the key db-password") -}}
{{- end -}}
{{- if and (or $v.monitoring.serviceMonitor.enabled $v.monitoring.dashboards.enabled) (not $v.monitoring.exporter.enabled) -}}{{ fail "monitoring.serviceMonitor and monitoring.dashboards need monitoring.exporter.enabled=true" }}{{- end -}}
{{- $own := dict "Servers" "servers" "blowfish_secret" "phpmyadmin.existingSecret" "AllowArbitraryServer" "phpmyadmin.anyServerPattern" "ArbitraryServerRegexp" "phpmyadmin.anyServerPattern" "PmaAbsoluteUri" "exposure.host" "LoginCookieValidity" "phpmyadmin.sessionMinutes" "SessionSavePath" "cache.mode" "ExecTimeLimit" "requestTimeoutSeconds" "TempDir" "nothing: it is fixed" -}}
{{- range $k, $_ := $v.phpmyadmin.config -}}{{- if hasKey $own $k -}}{{ fail (printf "phpmyadmin.config.%s: set this with %s" $k (get $own $k)) }}{{- end -}}{{- end -}}
{{- end -}}

{{/* The values that phpMyAdmin's settings and the chart's scripts read. No passwords. */}}
{{- define "phpmyadmin.settings" -}}
{{- $v := .Values -}}{{- $full := include "common.names.fullname" . -}}{{- $l := list -}}
{{- if $v.demo.enabled }}{{ $l = append $l (dict "name" "Example shop" "host" (printf "%s-demo" $full) "port" 3306 "sslMode" "disable" "databases" list) }}{{ end -}}
{{- range $v.servers }}{{ $l = append $l (dict "name" .name "host" .host "port" (int (default 3306 .port)) "sslMode" (default "disable" .sslMode) "databases" (default list .databases)) }}{{ end -}}
{{- $store := false -}}{{- $d := $v.database -}}
{{- if eq $d.mode "bundled" }}{{ $store = dict "host" (printf "%s-db" $full) "port" 3306 "name" $d.name "user" $d.user "tls" false }}{{ end -}}
{{- if eq $d.mode "external" }}{{ $store = dict "host" $d.external.host "port" (int $d.external.port) "name" $d.name "user" $d.user "tls" $d.external.tls }}{{ end -}}
{{- $cache := false -}}{{- $c := include "phpmyadmin.cache" . -}}
{{- if eq $c "bundled" }}{{ $cache = dict "host" (printf "%s-cache" $full) "port" 6379 "prefix" "phpmyadmin:" }}{{ end -}}
{{- if eq $c "external" }}{{ $cache = dict "host" $v.cache.external.host "port" (int $v.cache.external.port) "prefix" (printf "%s-%s:" .Release.Namespace $full) }}{{ end -}}
{{- $p := $v.phpmyadmin -}}
{{- dict "servers" $l "store" $store "cache" $cache "url" (include "phpmyadmin.url" .) "allowRoot" $p.allowRoot "allowedNetworks" $p.allowedNetworks "anyServerPattern" $p.anyServerPattern "sessionMinutes" (int $p.sessionMinutes)
  "language" $p.language "timeout" (int $v.requestTimeoutSeconds) "config" $p.config | toPrettyJson -}}
{{- end -}}

{{- define "phpmyadmin.container" -}}
image: {{ include "common.images.image" (dict "image" .Values.image "context" $) }}
imagePullPolicy: {{ .Values.image.pullPolicy }}
{{ include "common.security.container" . }}
{{- end -}}

{{- define "phpmyadmin.mounts" -}}
- {name: tmp, mountPath: /tmp}
- {name: settings, mountPath: /settings, readOnly: true}
- {name: scripts, mountPath: /scripts, readOnly: true}
- {name: scripts, mountPath: /etc/phpmyadmin, readOnly: true}
- {name: web, mountPath: /etc/php.d/99-chart.ini, subPath: php.ini, readOnly: true}
- {name: secrets, mountPath: /secrets, readOnly: true}
{{- if include "phpmyadmin.hasCa" . }}
- {name: ca, mountPath: /ca, readOnly: true}
{{- end }}
{{- end -}}

{{- define "phpmyadmin.volumes" -}}
{{- $full := include "common.names.fullname" . -}}
- {name: tmp, emptyDir: {}}
- {name: settings, configMap: {name: {{ $full }}}}
- {name: scripts, configMap: {name: {{ $full }}-scripts}}
- {name: web, configMap: {name: {{ $full }}-web}}
- name: secrets
  projected:
    defaultMode: 0440
    sources:
      - secret: {name: {{ include "phpmyadmin.secret" . }}, items: [{key: encryption-key, path: encryption-key}]}
      {{- if ne .Values.database.mode "none" }}
      - secret: {name: {{ include "phpmyadmin.dbSecret" . }}, items: [{key: db-password, path: db-password}]}
      {{- end }}
      {{- if and (ne (include "phpmyadmin.cache" .) "none") (include "phpmyadmin.cacheSecret" .) }}
      - secret: {name: {{ include "phpmyadmin.cacheSecret" . }}, items: [{key: cache-password, path: cache-password}]}
      {{- end }}
{{- if include "phpmyadmin.hasCa" . }}
- {name: ca, emptyDir: {}}
{{- with .Values.trustedCA.existingConfigMap }}
- {name: ca-own, configMap: {name: {{ . }}}}
{{- end }}
{{- if .Values.trustedCA.openshift }}
- {name: ca-openshift, configMap: {name: {{ $full }}-trusted-ca, optional: true}}
{{- end }}
{{- end }}
{{- end -}}

{{/* Settings of every pod of this chart. Usage: include "phpmyadmin.pod" . */}}
{{- define "phpmyadmin.pod" -}}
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

{{/* The account for these checks is made by the image at the first start. */}}
{{- define "phpmyadmin.mariadbProbes" -}}
{{- $ping := list "mariadb" "--defaults-file=/var/lib/mysql/data/.my-healthcheck.cnf" "--host=127.0.0.1" "--protocol=tcp" "-e" "SELECT 1" | toJson -}}
startupProbe: {exec: {command: {{ $ping }}}, periodSeconds: 5, timeoutSeconds: 5, failureThreshold: 120}
readinessProbe: {exec: {command: {{ $ping }}}, periodSeconds: 5, timeoutSeconds: 5}
livenessProbe: {exec: {command: {{ $ping }}}, periodSeconds: 20, timeoutSeconds: 10, failureThreshold: 6}
{{- end -}}
