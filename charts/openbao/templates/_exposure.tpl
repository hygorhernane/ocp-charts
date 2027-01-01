{{/* In the same file as the certificate: the router must trust exactly the one that was just made. */}}
{{- define "bao.exposure" -}}
{{- $name := include "bao.name" . -}}{{- $x := .Values.exposure -}}{{- $type := include "common.exposure.type" . -}}
{{- $labels := include "common.labels.standard" (dict "context" $ "component" "server") -}}
{{- if eq $type "route" }}
---
apiVersion: route.openshift.io/v1
kind: Route
metadata:
  name: {{ $name }}
  labels: {{- $labels | nindent 4 }}
  annotations:
    haproxy.router.openshift.io/hsts_header: max-age=31536000
    {{- with $x.annotations }}{{ toYaml . | nindent 4 }}{{ end }}
spec:
  host: {{ $x.host }}
  to: {kind: Service, name: {{ $name }}}
  port: {targetPort: https}
  tls:
    {{- if .Values.tls.made }}
    termination: reencrypt      # browsers see the router's certificate; the way to the pod is encrypted again
    insecureEdgeTerminationPolicy: Redirect
    destinationCACertificate: | {{- .Values.tls.made | nindent 6 }}
    {{- else }}
    termination: passthrough    # browsers see your own certificate
    insecureEdgeTerminationPolicy: Redirect
    {{- end }}
{{- else if eq $type "ingress" }}
---
apiVersion: networking.k8s.io/v1
kind: Ingress
metadata:
  name: {{ $name }}
  labels: {{- $labels | nindent 4 }}
  annotations: {{- toYaml $x.annotations | nindent 4 }}
spec:
  {{- with $x.ingress.className }}
  ingressClassName: {{ . }}
  {{- end }}
  tls: [{hosts: [{{ $x.host | quote }}]{{ with $x.ingress.tlsSecret }}, secretName: {{ . }}{{ end }}}]
  rules:
    - host: {{ $x.host | quote }}
      http: {paths: [{path: /, pathType: Prefix, backend: {service: {name: {{ $name }}, port: {name: https}}}}]}
{{- end }}
{{- end -}}
