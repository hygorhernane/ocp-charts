{{/*
Resources from a size preset (small, medium, large) unless explicit resources are set.
Usage: include "common.resources" (dict "resources" .Values.resources "size" .Values.size)
*/}}
{{- define "common.resources.preset" -}}
{{- $presets := dict
  "small"  (dict "requests" (dict "cpu" "100m" "memory" "128Mi") "limits" (dict "memory" "256Mi"))
  "medium" (dict "requests" (dict "cpu" "250m" "memory" "512Mi") "limits" (dict "memory" "1Gi"))
  "large"  (dict "requests" (dict "cpu" "1"    "memory" "2Gi")   "limits" (dict "memory" "4Gi"))
-}}
{{- if not (hasKey $presets .size) -}}
{{- fail (printf "size must be small, medium or large (got %q)" .size) -}}
{{- end -}}
{{- toYaml (index $presets .size) -}}
{{- end -}}

{{- define "common.resources" -}}
resources:
{{- if .resources }}
  {{- toYaml .resources | nindent 2 }}
{{- else }}
  {{- include "common.resources.preset" (dict "size" (default "small" .size)) | nindent 2 }}
{{- end }}
{{- end -}}
