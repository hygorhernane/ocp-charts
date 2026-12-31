{{- define "ca.name" -}}{{ include "common.names.fullname" . | trunc 48 | trimSuffix "-" }}{{- end -}}
{{- define "ca.secret" -}}{{ default (printf "%s-ca" (include "ca.name" .)) .Values.ca.existingSecret }}{{- end -}}
{{- define "ca.replicas" -}}{{ ternary (int .Values.ha.replicas) 1 .Values.ha.enabled }}{{- end -}}
{{- define "ca.host" -}}{{ include "common.names.fullname" . }}.{{ .Release.Namespace }}.svc{{- end -}}
{{- define "ca.title" -}}{{ default (include "common.names.fullname" .) .Values.ca.name }}{{- end -}}
{{- define "ca.volume" -}}{{ and (eq .Values.database.mode "embedded") .Values.persistence.data.enabled }}{{- end -}}

{{- define "ca.resources" -}}
{{- if .Values.resources -}}
{{- toYaml .Values.resources -}}
{{- else -}}
{{- $p := index (dict "small" (list "50m" "1" "96Mi" "256Mi") "medium" (list "250m" "2" "256Mi" "512Mi") "large" (list "1" "4" "512Mi" "1Gi")) .Values.size -}}
requests: {cpu: {{ index $p 0 | quote }}, memory: {{ index $p 2 }}}
limits: {cpu: {{ index $p 1 | quote }}, memory: {{ index $p 3 }}}
{{- end -}}
{{- end -}}

{{- define "ca.validate" -}}
{{- $v := .Values -}}{{- $type := include "common.exposure.type" . -}}{{- $external := eq $v.database.mode "external" -}}
{{- if and $v.ca.existingSecret $v.ca.root.existingSecret -}}{{ fail "ca.existingSecret has everything already: leave ca.root.existingSecret empty" }}{{- end -}}
{{- if and $v.ha.enabled (not $external) -}}{{ fail "ha.enabled needs database.mode=external: several servers cannot share the embedded database" }}{{- end -}}
{{- if $external -}}
{{- include "common.validate.required" (dict "value" $v.database.external.host "name" "database.external.host" "hint" "address of your PostgreSQL server") -}}
{{- include "common.validate.required" (dict "value" $v.database.external.existingSecret "name" "database.external.existingSecret" "hint" "a Secret with the key db-password") -}}
{{- if $v.backup.enabled -}}{{ fail "backup.enabled is for the embedded database: with database.mode=external, back up the PostgreSQL server" }}{{- end -}}
{{- end -}}
{{- if and $v.backup.enabled (not $v.persistence.data.enabled) -}}{{ fail "backup.enabled needs persistence.data.enabled" }}{{- end -}}
{{- if and $v.backup.enabled (not $v.persistence.backup.enabled) (not $v.objectStorage.enabled) -}}{{ fail "backup.enabled needs a place that stays: persistence.backup.enabled or objectStorage.enabled" }}{{- end -}}
{{- if $v.objectStorage.enabled -}}
{{- if not $v.backup.enabled -}}{{ fail "objectStorage is for the backups: set backup.enabled too" }}{{- end -}}
{{- include "common.validate.required" (dict "value" $v.objectStorage.bucket "name" "objectStorage.bucket" "hint" "the bucket for the backups") -}}
{{- include "common.validate.required" (dict "value" $v.objectStorage.existingSecret "name" "objectStorage.existingSecret" "hint" "a Secret with the two keys of the bucket") -}}
{{- end -}}
{{- if ne $type "none" -}}
{{- include "common.validate.required" (dict "value" $v.exposure.host "name" "exposure.host" "hint" "the public name, or set exposure.type=none") -}}
{{- if and (eq $type "ingress") (not $v.exposure.annotations) -}}{{ fail "an Ingress must hand the encrypted connection through: set the annotation of your ingress controller for TLS passthrough in exposure.annotations" }}{{- end -}}
{{- end -}}
{{- $names := list -}}
{{- if $v.provisioners.acme.enabled -}}{{- $names = append $names $v.provisioners.acme.name -}}{{- end -}}
{{- if $v.provisioners.admin.enabled -}}{{- $names = append $names $v.provisioners.admin.name -}}{{- end -}}
{{- range $v.provisioners.extra -}}{{- $names = append $names .name -}}{{- end -}}
{{- if not $names -}}{{ fail "nobody could ask for a certificate: enable provisioners.acme or provisioners.admin, or add one to provisioners.extra" }}{{- end -}}
{{- if ne (len $names) (len (uniq $names)) -}}{{ fail (printf "provisioners: a name is there twice: %s" (join ", " $names)) }}{{- end -}}
{{- if and $v.demo.enabled (not $v.provisioners.admin.enabled) -}}{{ fail "demo.enabled needs provisioners.admin.enabled: the demo asks for its certificate with the password" }}{{- end -}}
{{- if and $v.demo.enabled $v.certificates.allowedNames -}}{{ fail "demo.enabled and certificates.allowedNames do not go together: the demo needs a name of this namespace" }}{{- end -}}
{{- if and $v.certificates.allowWildcards (not $v.certificates.allowedNames) -}}{{ fail "certificates.allowWildcards belongs to certificates.allowedNames: without names, everything is allowed anyway" }}{{- end -}}
{{- if lt (include "ca.minutes" $v.certificates.maxDuration | int) (include "ca.minutes" $v.certificates.defaultDuration | int) -}}{{ fail "certificates.defaultDuration is longer than certificates.maxDuration" }}{{- end -}}
{{- if and (not $v.ca.root.existingSecret) (le (trimSuffix "h" $v.ca.validity.root | int) (trimSuffix "h" $v.ca.validity.intermediate | int)) -}}{{ fail "ca.validity: the root certificate must last longer than the intermediate one" }}{{- end -}}
{{- if and $v.monitoring.rules.enabled (not $v.monitoring.serviceMonitor.enabled) -}}{{ fail "monitoring.rules.enabled needs monitoring.serviceMonitor.enabled" }}{{- end -}}
{{- range $k, $_ := $v.stepca.config -}}
{{- if has $k (list "root" "crt" "key" "address" "insecureAddress" "dnsNames" "db" "password" "metricsAddress") -}}{{ fail (printf "stepca.config.%s is set by the chart: use its own option if there is one" $k) }}{{- end -}}
{{- end -}}
{{- if hasKey (default dict $v.stepca.config.authority) "provisioners" -}}{{ fail "stepca.config.authority.provisioners is set by the chart: use provisioners.extra" }}{{- end -}}
{{- end -}}

{{/* 24h, 30m to minutes. */}}
{{- define "ca.minutes" -}}{{ mul (regexFind "^[0-9]+" . | int) (ternary 60 1 (hasSuffix "h" .)) }}{{- end -}}

{{/* ca.json without secrets: the password sign-in and the database password are added in the pod. */}}
{{- define "ca.config" -}}
{{- $v := .Values -}}{{- $c := $v.certificates -}}{{- $full := include "common.names.fullname" . -}}
{{- $hosts := list (include "ca.host" .) $full (printf "%s.%s" $full .Release.Namespace) (printf "%s.cluster.local" (include "ca.host" .)) "localhost" -}}
{{- if ne (include "common.exposure.type" .) "none" -}}{{- $hosts = append $hosts $v.exposure.host -}}{{- end -}}
{{- $hosts = concat $hosts $v.exposure.extraHosts | uniq -}}
{{- $p := list -}}
{{- if $v.provisioners.acme.enabled -}}{{- $p = append $p (dict "type" "ACME" "name" $v.provisioners.acme.name "challenges" $v.provisioners.acme.challenges) -}}{{- end -}}
{{- $authority := dict "provisioners" (concat $p $v.provisioners.extra) "claims" (dict "minTLSCertDuration" "5m" "defaultTLSCertDuration" $c.defaultDuration "maxTLSCertDuration" $c.maxDuration) -}}
{{- if $c.allowedNames -}}
{{- $_ := set $authority "policy" (dict "x509" (dict "allow" (dict "dns" $c.allowedNames) "allowWildcardNames" $c.allowWildcards)) -}}
{{- end -}}
{{- $j := dict "root" "/ca/root_ca.crt" "crt" "/ca/intermediate_ca.crt" "key" "/ca/intermediate_ca_key" "address" ":9000" "dnsNames" $hosts "logger" (dict "format" "json") "authority" $authority -}}
{{- if eq $v.database.mode "embedded" -}}{{- $_ := set $j "db" (dict "type" "bbolt" "dataSource" "/data/ca.db") -}}{{- end -}}
{{- if $v.monitoring.serviceMonitor.enabled -}}{{- $_ := set $j "metricsAddress" ":9090" -}}{{- end -}}
{{- mergeOverwrite $j (deepCopy $v.stepca.config) | toPrettyJson -}}
{{- end -}}

{{- define "ca.pod" -}}
serviceAccountName: {{ include "common.names.serviceAccount" . }}
automountServiceAccountToken: false
enableServiceLinks: false
{{- include "common.images.pullSecrets" . | nindent 0 }}
{{- include "common.security.pod" . | nindent 0 }}
{{- end -}}

{{/* A container with the step program, or with Python. */}}
{{- define "ca.step" -}}
image: {{ include "common.images.image" (dict "image" .Values.image "context" $) }}
imagePullPolicy: {{ .Values.image.pullPolicy }}
{{ include "common.security.container" . }}
resources:
  requests: {cpu: 20m, memory: 32Mi}
  limits: {memory: 128Mi}
{{- end -}}
{{- define "ca.python" -}}
image: {{ include "common.images.image" (dict "image" .Values.tools.image "context" $) }}
imagePullPolicy: {{ .Values.tools.image.pullPolicy }}
{{ include "common.security.container" . }}
resources:
  requests: {cpu: 20m, memory: 32Mi}
  limits: {memory: 256Mi}
{{- end -}}

{{/* step's arguments for one certificate with the password sign-in: dict "context" $ "name" "x" "to" "/tls/x" "extra" list */}}
{{- define "ca.issue" -}}
{{- $a := list "step" "ca" "certificate" "--force" "--provisioner" .context.Values.provisioners.admin.name "--provisioner-password-file" "/provisioner/password" "--ca-url" (printf "https://%s:9000" (include "ca.host" .context)) "--root" "/root-ca/ca.crt" -}}
{{- concat $a (default list .extra) (list .name (printf "%s.crt" .to) (printf "%s.key" .to)) | toJson -}}
{{- end -}}
