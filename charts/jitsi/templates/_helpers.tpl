{{- define "jitsi.url" -}}
{{- if .Values.jitsi.url -}}{{ trimSuffix "/" .Values.jitsi.url }}
{{- else if .Values.exposure.host -}}{{ ternary "https" "http" .Values.exposure.tls.enabled }}://{{ .Values.exposure.host }}
{{- else -}}http://{{ include "common.names.fullname" . }}:{{ .Values.service.port }}
{{- end -}}
{{- end -}}

{{- define "jitsi.replicas" -}}
{{- if .Values.ha.enabled -}}{{ max 2 (int .Values.replicaCount) }}{{- else -}}{{ int .Values.replicaCount }}{{- end -}}
{{- end -}}

{{- define "jitsi.bridges" -}}
{{- if .Values.ha.enabled -}}{{ max 2 (int .Values.bridge.replicas) }}{{- else -}}{{ int .Values.bridge.replicas }}{{- end -}}
{{- end -}}

{{- define "jitsi.secret" -}}{{ include "common.secrets.name" (dict "existingSecret" .Values.jitsi.existingSecret "context" $) }}{{- end -}}

{{- define "jitsi.validate" -}}
{{- $m := .Values.bridge.media -}}
{{- if and (ne (include "common.exposure.type" .) "none") (not .Values.jitsi.url) -}}
{{- include "common.validate.required" (dict "value" .Values.exposure.host "name" "exposure.host" "hint" "the host name of the meeting pages, for example meet.example.com") -}}
{{- end -}}
{{- include "common.validate.required" (dict "value" $m.publicIPs "name" "bridge.media.publicIPs" "hint" "the IP addresses to which browsers send sound and pictures: of the load balancer, or of the nodes with type nodePort") -}}
{{- $last := add (int $m.port) (int (include "jitsi.bridges" .)) -1 | int -}}
{{- if and (eq $m.type "nodePort") (or (lt (int $m.port) 30000) (gt $last 32767)) -}}
{{- fail "bridge.media.port must be between 30000 and 32767 with type nodePort, one port per bridge" -}}
{{- end -}}
{{- end -}}

{{/* Jitsi's config.js. The values of jitsi.config win. */}}
{{- define "jitsi.configJs" -}}
{{- $hosts := dict "domain" "meet.jitsi" "muc" "conference.meet.jitsi" "focus" "focus.meet.jitsi" -}}
{{- if .Values.jitsi.login.enabled -}}{{- $_ := set $hosts "anonymousdomain" "guest.meet.jitsi" -}}{{- end -}}
{{- $c := dict "hosts" $hosts "bosh" "/http-bind" "p2p" (dict "enabled" true) "disableThirdPartyRequests" true
  "analytics" (dict "disabled" true) "prejoinConfig" (dict "enabled" true) "defaultLanguage" .Values.jitsi.language -}}
var config = {{ merge (deepCopy .Values.jitsi.config) $c | toPrettyJson }};
config.websocket = config.websocket || 'wss://' + location.host + '/xmpp-websocket';
config.websocketKeepAliveUrl = config.websocketKeepAliveUrl || 'https://' + location.host + '/_unlock';
{{- end -}}

{{/* Usage: include "jitsi.pod" (dict "context" $ "component" "web") */}}
{{- define "jitsi.pod" -}}
{{- with .context }}
serviceAccountName: {{ include "common.names.serviceAccount" . }}
automountServiceAccountToken: false
enableServiceLinks: false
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
{{- end }}
topologySpreadConstraints:
  - maxSkew: 1
    topologyKey: kubernetes.io/hostname
    whenUnsatisfiable: ScheduleAnyway
    labelSelector:
      matchLabels: {{- include "common.labels.selector" . | nindent 8 }}
{{- end -}}

{{/* Usage: include "jitsi.container" (dict "context" $ "image" .Values.image) */}}
{{- define "jitsi.container" -}}
image: {{ include "common.images.image" . }}
imagePullPolicy: {{ .image.pullPolicy }}
{{ include "common.security.container" .context }}
{{- end -}}
