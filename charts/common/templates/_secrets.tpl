{{/*
Stable generated password: reuses the value already in the Secret, so upgrades never rotate it by accident.
Optional "prefix" for apps that ask for special characters.
Usage: include "common.secrets.password" (dict "secret" "my-secret" "key" "password" "length" 24 "prefix" "" "context" $)
*/}}
{{- define "common.secrets.password" -}}
{{- $existing := lookup "v1" "Secret" .context.Release.Namespace .secret -}}
{{- if and $existing $existing.data (hasKey $existing.data .key) -}}
{{- index $existing.data .key -}}
{{- else -}}
{{- printf "%s%s" (default "" .prefix) (randAlphaNum (default 24 .length | int)) | b64enc -}}
{{- end -}}
{{- end -}}

{{/* Name of the Secret to read credentials from: existingSecret, or the chart's own. */}}
{{- define "common.secrets.name" -}}
{{- default (printf "%s%s" (include "common.names.fullname" .context) (default "" .suffix)) .existingSecret -}}
{{- end -}}
