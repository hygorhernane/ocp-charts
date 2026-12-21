{{/*
Pod security context that passes OpenShift restricted-v2 and Kubernetes "restricted" Pod Security.
No runAsUser / fsGroup by default: OpenShift assigns them from the namespace range.
Set podSecurityContext.runAsUser/fsGroup only on plain Kubernetes if the image needs it.
*/}}
{{- define "common.security.pod" -}}
{{- $p := default dict .Values.podSecurityContext -}}
securityContext:
  runAsNonRoot: true
  seccompProfile:
    type: RuntimeDefault
  {{- with $p.runAsUser }}
  runAsUser: {{ . }}
  {{- end }}
  {{- with $p.runAsGroup }}
  runAsGroup: {{ . }}
  {{- end }}
  {{- with $p.fsGroup }}
  fsGroup: {{ . }}
  {{- end }}
{{- end -}}

{{/* Container security context. readOnlyRootFilesystem defaults to true. */}}
{{- define "common.security.container" -}}
{{- $c := default dict .Values.containerSecurityContext -}}
securityContext:
  allowPrivilegeEscalation: false
  readOnlyRootFilesystem: {{ ternary $c.readOnlyRootFilesystem true (hasKey $c "readOnlyRootFilesystem") }}
  runAsNonRoot: true
  capabilities:
    drop: ["ALL"]
  seccompProfile:
    type: RuntimeDefault
{{- end -}}
