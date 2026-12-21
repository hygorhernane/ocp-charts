{{/* Fails the render with a clear message when a value is missing. */}}
{{- define "common.validate.required" -}}
{{- if not .value -}}
{{- fail (printf "%s is required: %s" .name (default "" .hint)) -}}
{{- end -}}
{{- end -}}
