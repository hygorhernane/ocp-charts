{{/* Standard labels. Usage: include "common.labels.standard" (dict "context" $ "component" "web") */}}
{{- define "common.labels.standard" -}}
{{- $ctx := .context -}}
helm.sh/chart: {{ include "common.names.chart" $ctx }}
{{ include "common.labels.selector" . }}
app.kubernetes.io/version: {{ $ctx.Chart.AppVersion | default $ctx.Chart.Version | quote }}
app.kubernetes.io/managed-by: {{ $ctx.Release.Service }}
app.kubernetes.io/part-of: {{ include "common.names.name" $ctx }}
{{- with $ctx.Values.commonLabels }}
{{ toYaml . }}
{{- end }}
{{- end -}}

{{/* Selector labels (immutable). */}}
{{- define "common.labels.selector" -}}
{{- $ctx := .context -}}
app.kubernetes.io/name: {{ include "common.names.name" $ctx }}
app.kubernetes.io/instance: {{ $ctx.Release.Name | quote }}
{{- with .component }}
app.kubernetes.io/component: {{ . }}
{{- end }}
{{- end -}}
