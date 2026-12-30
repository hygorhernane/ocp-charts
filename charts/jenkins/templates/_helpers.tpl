{{- define "jenkins.url" -}}
{{- if .Values.jenkins.url -}}{{ trimSuffix "/" .Values.jenkins.url }}
{{- else if .Values.exposure.host -}}{{ ternary "https" "http" .Values.exposure.tls.enabled }}://{{ .Values.exposure.host }}
{{- else -}}http://{{ include "common.names.fullname" . }}:{{ .Values.service.port }}
{{- end -}}
{{- end -}}
{{- define "jenkins.adminSecret" -}}{{ default (include "common.names.fullname" .) .Values.jenkins.admin.existingSecret }}{{- end -}}
{{- define "jenkins.agentNamespace" -}}{{ default .Release.Namespace .Values.agents.namespace }}{{- end -}}
{{- define "jenkins.agentAccount" -}}{{ default (printf "%s-agent" (include "common.names.fullname" .)) .Values.agents.serviceAccountName }}{{- end -}}
{{/* Certificate authorities: yours, OpenShift's, or both. Empty when none is set. */}}
{{- define "jenkins.caVolume" -}}
{{- if or .Values.trustedCA.existingConfigMap .Values.trustedCA.openshift -}}
name: ca
projected:
  sources:
    {{- with .Values.trustedCA.existingConfigMap }}
    - configMap: {name: {{ . }}}
    {{- end }}
    {{- if .Values.trustedCA.openshift }}
    - configMap: {name: {{ include "common.names.fullname" . }}-trusted-ca, items: [{key: ca-bundle.crt, path: openshift-cluster.crt}]}
    {{- end }}
{{- end -}}
{{- end -}}

{{- define "jenkins.resources" -}}
{{- if .Values.resources }}
resources: {{- toYaml .Values.resources | nindent 2 }}
{{- else }}
{{- $p := get (dict "small" (list "250m" "1Gi" "2Gi") "medium" (list "1" "2Gi" "4Gi") "large" (list "2" "4Gi" "8Gi")) .Values.size }}
resources:
  requests: {cpu: {{ index $p 0 | quote }}, memory: {{ index $p 1 }}}
  limits: {memory: {{ index $p 2 }}}
{{- end }}
{{- end -}}

{{- define "jenkins.validate" -}}
{{- if and (ne .Values.exposure.type "none") (not .Values.exposure.host) (not .Values.jenkins.url) -}}
{{- fail "exposure.host is required: Jenkins must know its public address (or set exposure.type=none)" -}}
{{- end -}}
{{- if eq .Values.auth.type "oidc" -}}
{{- include "common.validate.required" (dict "value" .Values.auth.oidc.issuer "name" "auth.oidc.issuer" "hint" "the address of the sign-in service") -}}
{{- include "common.validate.required" (dict "value" .Values.auth.oidc.existingSecret "name" "auth.oidc.existingSecret" "hint" "a Secret with the key oidc-client-secret") -}}
{{- if not .Values.auth.oidc.adminGroups -}}{{ fail "auth.oidc.adminGroups is required: without it nobody can administer Jenkins" }}{{- end -}}
{{- end -}}
{{- if and .Values.monitoring.serviceMonitor.enabled (not .Values.monitoring.metrics.enabled) -}}{{ fail "monitoring.serviceMonitor.enabled needs monitoring.metrics.enabled" }}{{- end -}}
{{- if and .Values.monitoring.rules.enabled (not .Values.monitoring.serviceMonitor.enabled) -}}{{ fail "monitoring.rules.enabled needs monitoring.serviceMonitor.enabled" }}{{- end -}}
{{- if and .Values.demo.enabled (not .Values.agents.enabled) -}}{{ fail "demo.enabled needs agents.enabled: the example pipeline runs in an agent" }}{{- end -}}
{{- end -}}

{{/* The pod in which builds run: no rights in the cluster, no capabilities, read-only root, a work folder with a limit. */}}
{{- define "jenkins.agentPod" -}}
{{- $a := .Values.agents -}}
apiVersion: v1
kind: Pod
metadata:
  labels: {{- include "common.labels.selector" (dict "context" $ "component" "agent") | nindent 4 }}
spec:
  serviceAccountName: {{ include "jenkins.agentAccount" . }}
  automountServiceAccountToken: false
  enableServiceLinks: false
  {{- include "common.images.pullSecrets" . | nindent 2 }}
  {{- include "common.security.pod" . | nindent 2 }}
  containers:
    - name: jnlp
      image: {{ include "common.images.image" (dict "image" $a.image "context" $) }}
      imagePullPolicy: {{ $a.image.pullPolicy }}
      {{- include "common.security.container" . | nindent 6 }}
      resources: {{- toYaml $a.resources | nindent 8 }}
      volumeMounts:
        - {name: tmp, mountPath: /tmp}
        {{- if include "jenkins.caVolume" . }}
        - {name: ca, mountPath: /etc/pki/ca-trust/source/anchors, readOnly: true}
        {{- end }}
  volumes:
    - {name: tmp, emptyDir: {}}
    - {name: workspace-volume, emptyDir: {sizeLimit: {{ $a.workspaceSize }}}}
    {{- with include "jenkins.caVolume" . }}
    - {{- . | nindent 6 }}
    {{- end }}
  {{- with $a.nodeSelector }}
  nodeSelector: {{- toYaml . | nindent 4 }}
  {{- end }}
  {{- with $a.tolerations }}
  tolerations: {{- toYaml . | nindent 4 }}
  {{- end }}
{{- end -}}

{{/* Settings as code: the chart's, with yours over them. */}}
{{- define "jenkins.casc" -}}
{{- $v := .Values -}}
{{- $full := include "common.names.fullname" . -}}
{{- $entries := list -}}
{{- if eq $v.auth.type "local" -}}
{{- $entries = append $entries (dict "user" (dict "name" $v.jenkins.admin.username "permissions" (list "Overall/Administer"))) -}}
{{- else -}}
{{- range $v.auth.oidc.adminGroups }}{{ $entries = append $entries (dict "group" (dict "name" . "permissions" (list "Overall/Administer"))) }}{{ end -}}
{{- range $v.auth.oidc.buildGroups }}{{ $entries = append $entries (dict "group" (dict "name" . "permissions" (list "Overall/Read" "Job/Read" "Job/Build" "Job/Cancel" "Job/Workspace" "View/Read"))) }}{{ end -}}
{{- end -}}
{{- $all := get (dict "none" (list) "read" (list "Overall/Read" "Job/Read" "View/Read") "build" (list "Overall/Read" "Job/Read" "Job/Build" "Job/Cancel" "View/Read")) $v.auth.authenticated -}}
{{- if $all }}{{ $entries = append $entries (dict "group" (dict "name" "authenticated" "permissions" $all)) }}{{ end -}}
{{- if $v.monitoring.metrics.enabled }}{{ $entries = append $entries (dict "user" (dict "name" "metrics" "permissions" (list "Metrics/View"))) }}{{ end -}}
{{- $realm := dict -}}
{{- if eq $v.auth.type "local" -}}
{{- $users := list (dict "id" $v.jenkins.admin.username "name" $v.jenkins.admin.username "password" "${admin-password}") -}}
{{- if $v.monitoring.metrics.enabled }}{{ $users = append $users (dict "id" "metrics" "name" "Prometheus" "password" "${metrics-password}") }}{{ end -}}
{{- $realm = dict "local" (dict "allowsSignup" false "enableCaptcha" false "users" $users) -}}
{{- else -}}
{{- $o := $v.auth.oidc -}}
{{- $props := list "pkce" -}}
{{- if $v.monitoring.metrics.enabled }}{{ $props = append $props (dict "escapeHatch" (dict "username" "metrics" "secret" "${metrics-password}")) }}{{ end -}}
{{- $realm = dict "oic" (dict "clientId" $o.clientId "clientSecret" "${oidc-client-secret}" "userNameField" $o.usernameClaim "groupsFieldName" $o.groupsClaim "fullNameFieldName" "name" "emailFieldName" "email" "logoutFromOpenidProvider" true "postLogoutRedirectUrl" (include "jenkins.url" .) "serverConfiguration" (dict "wellKnown" (dict "wellKnownOpenIDConfigurationUrl" (printf "%s/.well-known/openid-configuration" (trimSuffix "/" $o.issuer)) "scopesOverride" $o.scopes)) "properties" $props) -}}
{{- end -}}
{{- $jenkins := dict "numExecutors" 0 "mode" "EXCLUSIVE" "systemMessage" $v.jenkins.systemMessage "slaveAgentPort" -1 "securityRealm" $realm "authorizationStrategy" (dict "globalMatrix" (dict "entries" $entries)) "crumbIssuer" "standard" "markupFormatter" (dict "rawHtml" (dict "disableSyntaxHighlighting" false)) -}}
{{- if $v.agents.enabled -}}
{{- $tpl := dict "name" "default" "id" "chart-default" "label" $v.agents.label "nodeUsageMode" "NORMAL" "namespace" (include "jenkins.agentNamespace" .) "serviceAccount" (include "jenkins.agentAccount" .) "workspaceVolume" (dict "emptyDirWorkspaceVolume" (dict "memory" false)) "yamlMergeStrategy" "merge" "yaml" (include "jenkins.agentPod" .) -}}
{{- $_ := set $jenkins "clouds" (list (dict "kubernetes" (dict "name" "kubernetes" "serverUrl" "" "namespace" (include "jenkins.agentNamespace" .) "jenkinsUrl" (printf "http://%s.%s.svc:%v" $full .Release.Namespace $v.service.port) "webSocket" true "containerCapStr" ($v.agents.maximum | toString) "restrictedPssSecurityContext" true "defaultsProviderTemplate" "default" "podLabels" (list (dict "key" "jenkins-agent-of" "value" $full)) "templates" (list $tpl)))) -}}
{{- end -}}
{{- $un := dict "location" (dict "url" (printf "%s/" (include "jenkins.url" .)) "adminAddress" (default "Jenkins <nobody@invalid.invalid>" $v.jenkins.adminEmail)) -}}
{{- if $v.monitoring.metrics.enabled }}{{ $_ := set $un "prometheusConfiguration" (dict "useAuthenticatedEndpoint" true "collectDiskUsage" false "collectingMetricsPeriodInSeconds" 60) }}{{ end -}}
{{- with $v.tracing.otlp.endpoint }}{{ $_ := set $un "openTelemetry" (dict "endpoint" . "serviceName" $full) }}{{ end -}}
{{- $c := dict "jenkins" $jenkins "unclassified" $un "appearance" (dict "pipelineGraphView" (dict "showGraphOnJobPage" true "showGraphOnBuildPage" true)) -}}
{{- if $v.demo.enabled }}{{ $_ := set $c "jobs" (list (dict "script" (.Files.Get "files/demo.groovy"))) }}{{ end -}}
{{- toYaml (mergeOverwrite $c (deepCopy $v.jenkins.config)) -}}
{{- end -}}
