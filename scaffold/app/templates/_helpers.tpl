{{- define "app.replicas" -}}
{{- if .Values.ha.enabled -}}{{ max 2 (int .Values.replicaCount) }}{{- else -}}{{ .Values.replicaCount }}{{- end -}}
{{- end -}}
