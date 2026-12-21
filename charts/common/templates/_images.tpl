{{/*
Image reference. Digest wins over tag; tag defaults to the chart appVersion.
Usage: include "common.images.image" (dict "image" .Values.image "context" $)
*/}}
{{- define "common.images.image" -}}
{{- $g := default dict .context.Values.global -}}
{{- $registry := default .image.registry $g.imageRegistry -}}
{{- $ref := printf "%s/%s" $registry .image.repository -}}
{{- if .image.digest -}}
{{- printf "%s@%s" $ref .image.digest -}}
{{- else -}}
{{- printf "%s:%s" $ref (default .context.Chart.AppVersion .image.tag | toString) -}}
{{- end -}}
{{- end -}}

{{/* imagePullSecrets from global and chart values. */}}
{{- define "common.images.pullSecrets" -}}
{{- $g := default dict .Values.global -}}
{{- $s := concat (default list $g.imagePullSecrets) (default list .Values.imagePullSecrets) | uniq -}}
{{- if $s }}
imagePullSecrets:
{{- range $s }}
  - name: {{ . }}
{{- end }}
{{- end }}
{{- end -}}
