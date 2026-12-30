{{- define "spark.secret" -}}{{ default (include "common.names.fullname" .) .Values.spark.existingSecret }}{{- end -}}
{{- define "spark.tlsSecret" -}}{{ default (printf "%s-tls" (include "common.names.fullname" .)) .Values.tls.existingSecret }}{{- end -}}
{{- define "spark.master" -}}spark://{{ include "common.names.fullname" . }}-master:7077{{- end -}}
{{- define "spark.hasCa" -}}{{ if or .Values.trustedCA.existingConfigMap .Values.trustedCA.openshift }}true{{ end }}{{- end -}}
{{- define "spark.sharedClaim" -}}{{ default (printf "%s-shared" (include "common.names.fullname" .)) .Values.persistence.shared.existingClaim }}{{- end -}}
{{/* workers, cores and GiB of memory of each, as "2 1 2" */}}
{{- define "spark.workers" -}}
{{- $w := .Values.workers -}}{{- $p := get (dict "small" (list 2 1 2) "medium" (list 3 4 8) "large" (list 5 8 32)) .Values.size -}}
{{- printf "%d %d %d" (int (ternary (index $p 0) $w.replicas (kindIs "invalid" $w.replicas))) (int (ternary (index $p 1) $w.cores (kindIs "invalid" $w.cores))) (int (ternary (index $p 2) $w.memoryGiB (kindIs "invalid" $w.memoryGiB))) -}}
{{- end -}}

{{- define "spark.validate" -}}
{{- $v := .Values -}}
{{- if and (ne $v.exposure.type "none") (not $v.exposure.host) -}}{{ fail "exposure.host is required: the public name of Spark's web pages (or set exposure.type=none)" }}{{- end -}}
{{- if and $v.connect.exposure.host (eq $v.connect.exposure.host $v.exposure.host) -}}{{ fail "connect.exposure.host and exposure.host must be two different names" }}{{- end -}}
{{- if and $v.connect.exposure.host (not $v.connect.enabled) -}}{{ fail "connect.exposure.host is set, but connect.enabled is false" }}{{- end -}}
{{- if and $v.history.enabled (not $v.persistence.shared.enabled) -}}{{ fail "history.enabled needs persistence.shared.enabled: programs write their records there, and the history reads them" }}{{- end -}}
{{- if and $v.persistence.shared.enabled (not $v.persistence.shared.existingClaim) (ne $v.persistence.shared.accessMode "ReadWriteMany") -}}{{ fail "persistence.shared.accessMode must be ReadWriteMany: pods on several nodes use the volume at the same time" }}{{- end -}}
{{- if and $v.monitoring.rules.enabled (not $v.monitoring.serviceMonitor.enabled) -}}{{ fail "monitoring.rules.enabled needs monitoring.serviceMonitor.enabled" }}{{- end -}}
{{- range $k, $_ := $v.spark.config -}}
{{- if or (contains "secret" (lower $k)) (contains "password" (lower $k)) (contains "authenticate" $k) -}}{{ fail (printf "spark.config must not hold %s: passwords belong into the Secret spark.existingSecret or into spark.envFrom" $k) }}{{- end -}}
{{- end -}}
{{- end -}}

{{/* spark-defaults.conf without passwords; start.sh adds those in memory. */}}
{{- define "spark.settings" -}}
{{- $v := .Values -}}{{- $w := splitList " " (include "spark.workers" .) -}}
{{- $s := dict
  "spark.master" (include "spark.master" .)
  "spark.authenticate" "true"
  "spark.network.crypto.enabled" "true"
  "spark.io.encryption.enabled" "true"
  "spark.ui.reverseProxy" "true"
  "spark.decommission.enabled" "true"
  "spark.storage.decommission.enabled" "true"
  "spark.ui.killEnabled" "false"
  "spark.metrics.conf.*.sink.prometheusServlet.class" "org.apache.spark.metrics.sink.PrometheusServlet"
  "spark.metrics.conf.*.sink.prometheusServlet.path" "/metrics/prometheus"
  "spark.metrics.conf.master.sink.prometheusServlet.path" "/metrics/master/prometheus"
  "spark.metrics.conf.applications.sink.prometheusServlet.path" "/metrics/applications/prometheus"
  "spark.ui.showConsoleProgress" "false"
  "spark.master.rest.enabled" "false"
  "spark.deploy.recoveryMode" "FILESYSTEM"
  "spark.deploy.recoveryDirectory" "/recovery"
  "spark.deploy.defaultCores" (toString $v.workers.coresPerProgram)
  "spark.worker.preferConfiguredMasterAddress" "true"
  "spark.worker.cleanup.enabled" "true"
  "spark.worker.cleanup.appDataTtl" "86400"
  "spark.sql.session.timeZone" $v.spark.timezone
  "spark.sql.warehouse.dir" (ternary "file:/shared/tables" "file:/tmp/tables" $v.persistence.shared.enabled) -}}
{{- if and $v.exposure.host (ne $v.exposure.type "none") }}{{ $_ := set $s "spark.ui.reverseProxyUrl" (printf "%s://%s" (ternary "https" "http" $v.exposure.tls.enabled) $v.exposure.host) }}{{ end -}}
{{- if $v.history.enabled -}}
{{- $_ := set $s "spark.eventLog.enabled" "true" }}{{ $_ := set $s "spark.eventLog.dir" "file:/shared/events" }}{{ $_ := set $s "spark.history.fs.logDirectory" "file:/shared/events" -}}
{{- $_ := set $s "spark.history.fs.cleaner.enabled" "true" }}{{ $_ := set $s "spark.history.fs.cleaner.maxAge" (printf "%dd" (int $v.history.keepDays)) }}{{ $_ := set $s "spark.master.ui.historyServerUrl" "/history" -}}
{{- end -}}
{{- $all := merge (deepCopy $v.spark.config) $s -}}
{{- range $k := keys $all | sortAlpha }}
{{ $k }} {{ index $all $k }}
{{- end }}
{{- end -}}

{{- define "spark.container" -}}
image: {{ include "common.images.image" (dict "image" .Values.image "context" $) }}
imagePullPolicy: {{ .Values.image.pullPolicy }}
{{ include "common.security.container" . }}
{{- end -}}

{{- define "spark.pod" -}}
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
{{- end -}}

{{- define "spark.annotations" -}}
checksum/settings: {{ printf "%s%s" (include "spark.settings" .) (.Files.Get "files/scripts/start.sh") | sha256sum }}
{{- with .Values.podAnnotations }}
{{ toYaml . }}
{{- end }}
{{- end -}}

{{- define "spark.env" -}}
- {name: MASTER, value: {{ include "spark.master" . | quote }}}
- {name: POD_IP, valueFrom: {fieldRef: {fieldPath: status.podIP}}}
- {name: TZ, value: {{ .Values.spark.timezone | quote }}}
{{- end -}}

{{- define "spark.mounts" -}}
- {name: tmp, mountPath: /tmp}
- {name: conf, mountPath: /conf}
- {name: work, mountPath: /opt/spark/work-dir}
- {name: settings, mountPath: /settings, readOnly: true}
- {name: scripts, mountPath: /scripts, readOnly: true}
- {name: secrets, mountPath: /secrets, readOnly: true}
{{- if .Values.persistence.shared.enabled }}
- {name: shared, mountPath: /shared}
{{- end }}
{{- if include "spark.hasCa" . }}
- {name: ca-sources, mountPath: /ca-sources, readOnly: true}
{{- end }}
{{- end -}}

{{/* Usage: include "spark.volumes" (dict "context" $ "keys" (list "auth-secret")) */}}
{{- define "spark.volumes" -}}
{{- $ := .context -}}{{- $full := include "common.names.fullname" $ -}}
- {name: tmp, emptyDir: {}}
- {name: conf, emptyDir: {medium: Memory, sizeLimit: 8Mi}}      # with the passwords in it: never on a disk
- {name: work, emptyDir: {}}
- {name: settings, configMap: {name: {{ $full }}}}
- {name: scripts, configMap: {name: {{ $full }}-scripts}}
- {name: secrets, secret: {secretName: {{ include "spark.secret" $ }}, defaultMode: 0440, items: [{{ range $i, $k := .keys }}{{ if $i }}, {{ end }}{key: {{ $k }}, path: {{ $k }}}{{ end }}]}}
{{- if $.Values.persistence.shared.enabled }}
- {name: shared, persistentVolumeClaim: {claimName: {{ include "spark.sharedClaim" $ }}}}
{{- end }}
{{- if include "spark.hasCa" $ }}
- name: ca-sources
  projected:
    sources:
      {{- with $.Values.trustedCA.existingConfigMap }}
      - configMap: {name: {{ . }}}
      {{- end }}
      {{- if $.Values.trustedCA.openshift }}
      - configMap: {name: {{ $full }}-trusted-ca, items: [{key: ca-bundle.crt, path: openshift-cluster.crt}]}
      {{- end }}
{{- end }}
{{- end -}}
