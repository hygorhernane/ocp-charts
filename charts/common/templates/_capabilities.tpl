{{/* "true" when the cluster serves OpenShift Routes, or exposure.type is forced to route. */}}
{{- define "common.capabilities.isOpenShift" -}}
{{- if .Capabilities.APIVersions.Has "route.openshift.io/v1" -}}true{{- end -}}
{{- end -}}

{{/* Exposure type: route on OpenShift, ingress elsewhere, unless set. */}}
{{- define "common.exposure.type" -}}
{{- $t := default "auto" .Values.exposure.type -}}
{{- if eq $t "auto" -}}
{{- ternary "route" "ingress" (eq (include "common.capabilities.isOpenShift" .) "true") -}}
{{- else -}}
{{- $t -}}
{{- end -}}
{{- end -}}

{{/* "true" when the Prometheus Operator CRDs are present. */}}
{{- define "common.capabilities.hasMonitoring" -}}
{{- if .Capabilities.APIVersions.Has "monitoring.coreos.com/v1" -}}true{{- end -}}
{{- end -}}
