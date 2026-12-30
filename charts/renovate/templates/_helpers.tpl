{{- define "renovate.hasCa" -}}{{ if or .Values.trustedCA.existingConfigMap .Values.trustedCA.openshift }}true{{ end }}{{- end -}}
{{/* Without a token there is only the demo. */}}
{{- define "renovate.runs" -}}{{ if .Values.renovate.existingSecret }}true{{ end }}{{- end -}}

{{- define "renovate.validate" -}}
{{- $v := .Values -}}{{- $r := $v.renovate -}}
{{- if and (not $r.existingSecret) (not $v.demo.enabled) -}}{{ fail "renovate.existingSecret is required: a Secret with the key renovate-token, the access key of Renovate's account at your Git server (or demo.enabled=true for a first look without one)" }}{{- end -}}
{{- if $r.existingSecret -}}
{{- if and (not $r.repositories) (not $r.autodiscover) -}}{{ fail "renovate.repositories is empty: name the projects, or set renovate.autodiscover=true for every project in which Renovate's account may write" }}{{- end -}}
{{- if and $r.repositories $r.autodiscover -}}{{ fail "renovate.repositories and renovate.autodiscover exclude each other; to narrow the search use renovate.autodiscoverFilter" }}{{- end -}}
{{- if and (not $r.endpoint) (not (has $r.platform (list "github" "gitlab" "bitbucket" "codecommit"))) -}}{{ fail (printf "renovate.endpoint is required with renovate.platform=%s: the address of its API" $r.platform) }}{{- end -}}
{{- if hasKey $r.config "token" -}}{{ fail "renovate.config must not hold the token: put it into the Secret renovate.existingSecret, key renovate-token" }}{{- end -}}
{{- end -}}
{{- if eq $v.cache.mode "external" -}}
{{- include "common.validate.required" (dict "value" $v.cache.external.host "name" "cache.external.host" "hint" "address of your Valkey or Redis server") -}}
{{- if $v.persistence.cache.enabled -}}{{ fail "cache.mode=external and persistence.cache.enabled exclude each other: choose one place for the cache" }}{{- end -}}
{{- end -}}
{{- end -}}

{{/* The settings as Renovate reads them, without any password. */}}
{{- define "renovate.settings" -}}
{{- $v := .Values -}}{{- $r := $v.renovate -}}
{{- $s := dict "platform" $r.platform "onboarding" $r.onboarding "requireConfig" $r.requireConfig "autodiscover" $r.autodiscover -}}
{{- with $r.endpoint }}{{ $_ := set $s "endpoint" . }}{{ end -}}
{{- with $r.repositories }}{{ $_ := set $s "repositories" . }}{{ end -}}
{{- with $r.autodiscoverFilter }}{{ $_ := set $s "autodiscoverFilter" . }}{{ end -}}
{{- with $r.dryRun }}{{ $_ := set $s "dryRun" . }}{{ end -}}
{{- with $r.gitAuthor }}{{ $_ := set $s "gitAuthor" . }}{{ end -}}
{{- if ne $v.cache.mode "none" }}{{ $_ := set $s "redisUrl" (printf "%s://%s:%v" (ternary "rediss" "redis" $v.cache.external.tls) $v.cache.external.host (int $v.cache.external.port)) }}{{ $_ := set $s "repositoryCache" "enabled" }}{{ end -}}
{{- if $v.persistence.cache.enabled }}{{ $_ := set $s "cacheDir" "/cache" }}{{ $_ := set $s "repositoryCache" "enabled" }}{{ end -}}
{{- merge (deepCopy $r.config) $s | toRawJson -}}
{{- end -}}

{{- define "renovate.container" -}}
image: {{ include "common.images.image" (dict "image" .Values.image "context" $) }}
imagePullPolicy: {{ .Values.image.pullPolicy }}
{{ include "common.security.container" . }}
{{- end -}}

{{- define "renovate.pod" -}}
serviceAccountName: {{ include "common.names.serviceAccount" . }}
automountServiceAccountToken: false
enableServiceLinks: false
restartPolicy: Never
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

{{- define "renovate.env" -}}
- {name: LOG_FORMAT, value: json}
- {name: LOG_LEVEL, value: {{ .Values.renovate.logLevel }}}
- {name: TZ, value: {{ .Values.timezone | quote }}}
{{- end -}}

{{- define "renovate.mounts" -}}
{{- $v := .Values -}}
- {name: tmp, mountPath: /tmp}
- {name: scripts, mountPath: /scripts, readOnly: true}
{{- if include "renovate.hasCa" . }}
- {name: ca-sources, mountPath: /ca-sources, readOnly: true}
{{- end }}
{{- if include "renovate.runs" . }}
- {name: settings, mountPath: /settings, readOnly: true}
- {name: secrets, mountPath: /secrets, readOnly: true}
{{- if $v.renovate.variables.existingSecret }}
- {name: variables, mountPath: /variables, readOnly: true}
{{- end }}
{{- if and (ne $v.cache.mode "none") $v.cache.external.existingSecret }}
- {name: cache-secret, mountPath: /cache-secret, readOnly: true}
{{- end }}
{{- end }}
{{- end -}}

{{- define "renovate.volumes" -}}
{{- $v := .Values -}}{{- $full := include "common.names.fullname" . -}}
- {name: tmp, emptyDir: {sizeLimit: {{ $v.persistence.workspace.size }}}}
- {name: scripts, configMap: {name: {{ $full }}-scripts}}
{{- if include "renovate.hasCa" . }}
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
{{- if include "renovate.runs" . }}
- {name: settings, configMap: {name: {{ $full }}}}
- {name: secrets, secret: {secretName: {{ $v.renovate.existingSecret }}, defaultMode: 0440}}
{{- with $v.renovate.variables.existingSecret }}
- {name: variables, secret: {secretName: {{ . }}, defaultMode: 0440}}
{{- end }}
{{- if and (ne $v.cache.mode "none") $v.cache.external.existingSecret }}
- {name: cache-secret, secret: {secretName: {{ $v.cache.external.existingSecret }}, defaultMode: 0440, items: [{key: cache-password, path: cache-password}]}}
{{- end }}
{{- end }}
{{- end -}}
