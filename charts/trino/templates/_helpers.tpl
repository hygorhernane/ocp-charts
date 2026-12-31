{{/* Short enough for the names of the StatefulSets and their pods. */}}
{{- define "trino.base" -}}{{ include "common.names.fullname" . | trunc 40 | trimSuffix "-" }}{{- end -}}
{{- define "trino.nodes" -}}{{ include "trino.base" . }}-nodes{{- end -}}
{{- define "trino.secret" -}}{{ default (include "common.names.fullname" .) .Values.trino.existingSecret }}{{- end -}}
{{- define "trino.tlsSecret" -}}{{ default (printf "%s-tls" (include "common.names.fullname" .)) .Values.tls.existingSecret }}{{- end -}}
{{- define "trino.host" -}}{{ include "common.names.fullname" . }}.{{ .Release.Namespace }}.svc{{- end -}}
{{- define "trino.hasCa" -}}{{ if or .Values.trustedCA.existingConfigMap .Values.trustedCA.openshift }}true{{ end }}{{- end -}}
{{- define "trino.hasWorkers" -}}{{ if or .Values.workers.autoscaling.enabled (gt (int .Values.workers.replicas) 0) }}true{{ end }}{{- end -}}

{{/* 2Gi to 2048. */}}
{{- define "trino.mib" -}}
{{- $q := toString . -}}{{- $n := regexFind "^[0-9]+" $q -}}{{- $u := trimPrefix $n $q -}}
{{- $units := dict "Gi" 1073741824 "Mi" 1048576 "G" 1000000000 "M" 1000000 -}}
{{- if or (not $n) (not (hasKey $units $u)) -}}{{ fail (printf "%q: write memory and disk sizes as whole numbers with Mi or Gi" $q) }}{{- end -}}
{{- div (mul (int64 $n) (index $units $u)) 1048576 -}}
{{- end -}}

{{/* Usage: include "trino.resources" (dict "context" $ "role" "coordinator") */}}
{{- define "trino.resources" -}}
{{- $r := index .context.Values .role "resources" -}}
{{- if $r -}}
{{- toYaml $r -}}
{{- else -}}
{{- $p := index (dict "small" (list "250m" "2" "1536Mi" "2Gi") "medium" (list "1" "4" "8Gi" "8Gi") "large" (list "4" "16" "32Gi" "32Gi")) .context.Values.size -}}
requests: {cpu: {{ index $p 0 | quote }}, memory: {{ index $p 2 }}}
limits: {cpu: {{ index $p 1 | quote }}, memory: {{ index $p 3 }}}
{{- end -}}
{{- end -}}

{{/* Java's memory in MiB: the limit, less a fifth and at least 900Mi for everything in Java that is not this memory. */}}
{{- define "trino.heap" -}}
{{- $l := dig "limits" "memory" "" (include "trino.resources" . | fromYaml) -}}
{{- if not $l -}}{{ fail (printf "%s.resources needs limits.memory: Java's memory and the limits for queries follow it" .role) }}{{- end -}}
{{- $m := int (include "trino.mib" $l) -}}
{{- if lt $m 1792 -}}{{ fail (printf "%s.resources.limits.memory: Trino needs 1792Mi or more" .role) }}{{- end -}}
{{- sub $m (max 900 (div $m 5)) -}}
{{- end -}}

{{/* A value from the values file for a .properties file: large numbers stay as they are written. */}}
{{- define "trino.value" -}}
{{- if kindIs "float64" . -}}{{- if eq (floor .) . -}}{{ int64 . }}{{- else -}}{{ . }}{{- end -}}{{- else -}}{{ . }}{{- end -}}
{{- end -}}
{{- define "trino.properties" -}}
{{- range $k, $x := . }}
{{ $k }}={{ include "trino.value" $x }}
{{- end }}
{{- end -}}

{{/* Refuses passwords in clear text. Usage: include "trino.clear" (dict "where" "trino.config" "map" .Values.trino.config "hint" "...") */}}
{{- define "trino.clear" -}}
{{- $d := . -}}
{{- range $k, $x := $d.map -}}
{{- $s := toString $x -}}
{{- if and (or (regexMatch "(password|secret|secret-key|token|credential|access-key|account-key|private-key|passphrase)$" (lower $k)) (regexMatch "(?i)[?&;](password|secret)=" $s)) (not (contains "${ENV:" $s)) (not (has $s (list "" "true" "false"))) -}}
{{- fail (printf "%s: %s would be readable in a ConfigMap. %s" $d.where $k $d.hint) -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{- define "trino.catalogs" -}}
{{- $c := deepCopy .Values.catalogs -}}
{{- if and .Values.demo.enabled (not (hasKey $c "tpch")) -}}{{- $_ := set $c "tpch" (dict "properties" (dict "connector.name" "tpch")) -}}{{- end -}}
{{- toJson $c -}}
{{- end -}}
{{/* The variable that brings one secret value to its catalog. */}}
{{- define "trino.catalogVariable" -}}{{ regexReplaceAll "[^A-Z0-9]" (printf "CATALOG_%s_%s" (index . 0) (index . 1) | upper) "_" }}{{- end -}}

{{- define "trino.admins" -}}
{{- $n := list .Values.auth.adminUser -}}
{{- range .Values.auth.accounts -}}{{- if .admin -}}{{- $n = append $n .name -}}{{- end -}}{{- end -}}
{{- $n = concat $n .Values.auth.oidc.adminUsers | uniq -}}
{{- $q := list -}}{{- range $n -}}{{- $q = append $q (regexQuoteMeta .) -}}{{- end -}}
{{- join "|" $q -}}
{{- end -}}

{{/* Trino's rights file. The first rule that fits counts. */}}
{{- define "trino.rules" -}}
{{- $v := .Values -}}{{- $a := include "trino.admins" . -}}{{- $level := dict "none" "none" "read" "read-only" "write" "all" -}}
{{- $own := "trino-stop|trino-metrics" -}}
{{- $c := list (dict "user" $a "allow" "all") (dict "user" $own "allow" "none") (dict "catalog" "system" "allow" "read-only") -}}
{{- range $v.access.catalogs -}}
{{- $r := dict "catalog" (regexQuoteMeta .catalog) "allow" (index $level .allow) -}}
{{- $u := list -}}{{- range (default list .users) -}}{{- $u = append $u (regexQuoteMeta .) -}}{{- end -}}
{{- $g := list -}}{{- range (default list .groups) -}}{{- $g = append $g (regexQuoteMeta .) -}}{{- end -}}
{{- if $u -}}{{- $c = append $c (merge (dict "user" (join "|" $u)) $r) -}}{{- end -}}
{{- if $g -}}{{- $c = append $c (merge (dict "group" (join "|" $g)) $r) -}}{{- end -}}
{{- if not (or $u $g) -}}{{- $c = append $c $r -}}{{- end -}}
{{- end -}}
{{- $c = append $c (dict "allow" (index $level $v.auth.authenticated)) -}}
{{- $f := dict "catalogs" $c
  "queries" (list (dict "user" $a "allow" (list "execute" "view" "kill")) (dict "user" $own "allow" list) (dict "allow" (list "execute")))
  "system_information" (list (dict "user" $a "allow" (list "read" "write")) (dict "user" "trino-metrics" "allow" (list "read")) (dict "user" "trino-stop" "allow" (list "write"))) -}}
{{- $first := dict
  "schemas" (dict "user" $a "owner" true)
  "tables" (dict "user" $a "privileges" (list "SELECT" "INSERT" "DELETE" "UPDATE" "OWNERSHIP" "GRANT_SELECT"))
  "functions" (dict "user" $a "privileges" (list "EXECUTE" "GRANT_EXECUTE" "OWNERSHIP"))
  "procedures" (dict "user" $a "privileges" (list "EXECUTE" "GRANT_EXECUTE"))
  "system_session_properties" (dict "user" $a "allow" true)
  "catalog_session_properties" (dict "user" $a "allow" true) -}}
{{- $rules := merge (deepCopy $v.access.rules) (dict "functions" list "procedures" list) -}}
{{- range $k, $x := $rules -}}{{- $_ := set $f $k (concat (hasKey $first $k | ternary (list (index $first $k)) list) $x) -}}{{- end -}}
{{- toPrettyJson $f -}}
{{- end -}}

{{/* Settings of one kind of node. Usage: include "trino.config" (dict "context" $ "role" "coordinator") */}}
{{- define "trino.config" -}}
{{- $ := .context -}}{{- $v := $.Values -}}{{- $heap := int (include "trino.heap" .) -}}{{- $lead := eq .role "coordinator" -}}
{{- $c := dict "coordinator" $lead
  "http-server.http.port" 8080 "http-server.https.enabled" true "http-server.https.port" 8443 "http-server.https.keystore.path" "/private/https.pem"
  "http-server.process-forwarded" true "http-server.log.enabled" false "http-server.authentication.type" "PASSWORD"
  "discovery.uri" (printf "https://%s-coordinator-0.%s.%s.svc:8443" (include "trino.base" $) (include "trino.nodes" $) $.Release.Namespace)
  "internal-communication.shared-secret" "${ENV:INTERNAL_SECRET}" "internal-communication.https.required" true "internal-communication.https.truststore.path" "/tls/ca.crt"
  "query.max-memory" (printf "%dMB" (mul $heap 30)) -}}
{{- /* What Trino keeps back for everything that it does not count. Its own 30% were too little on a node of 2Gi: three large joins at once ended Java. */ -}}
{{- $room := max 512 (div (mul $heap 3) 10) -}}{{- $_ := set $c "memory.heap-headroom-per-node" (printf "%dMB" $room) -}}
{{- /* With HTTP/2, all requests to a node share one connection that is never given up: after a worker was lost, the coordinator went on talking to its old address
       and did not use the new pod of the same name for more than six minutes. */ -}}
{{- $_ := set $c "internal-communication.http2.enabled" false -}}
{{- if $lead -}}{{- $_ := set $c "node-scheduler.include-coordinator" (ne (include "trino.hasWorkers" $) "true") -}}{{- else -}}{{- $_ := set $c "shutdown.grace-period" "15s" -}}{{- end -}}
{{- if $v.spill.enabled -}}
{{- $most := printf "%dMB" (div (mul (int (include "trino.mib" $v.spill.size)) 9) 10) -}}
{{- $_ := mergeOverwrite $c (dict "spill-enabled" true "spiller-spill-path" "/spill" "spill-encryption-enabled" true "max-spill-per-node" $most "query-max-spill-per-node" $most) -}}
{{- end -}}
{{- if $v.faultTolerance.enabled -}}
{{- /* Each part of a query keeps two buffers of 5MB for each partition that it writes to the bucket. With Trino's 50 partitions, or with four parts at once,
       a node of 2Gi ran out of Java memory. So: half of a node's memory for queries for each part, at most Trino's 5GB, and fewer partitions on small nodes. */ -}}
{{- $_ := mergeOverwrite $c (dict "retry-policy" (upper $v.faultTolerance.policy)) -}}
{{- if eq $v.faultTolerance.policy "task" -}}
{{- $part := printf "%dMB" (min 5120 (div (sub $heap $room) 2)) -}}{{- $partitions := min 50 (max 8 (div $heap 80)) -}}
{{- $_ := mergeOverwrite $c (dict "fault-tolerant-execution-task-memory" $part "fault-tolerant-execution-coordinator-task-memory" $part "fault-tolerant-execution-max-partition-count" $partitions "fault-tolerant-execution-min-partition-count-for-write" $partitions) -}}
{{- end -}}
{{- end -}}
{{- if and $lead $v.auth.oidc.issuer -}}
{{- $o := $v.auth.oidc -}}{{- $p := "http-server.authentication.oauth2." -}}
{{- $_ := mergeOverwrite $c (dict "http-server.authentication.type" "PASSWORD,OAUTH2" "web-ui.authentication.type" "OAUTH2" (print $p "issuer") $o.issuer (print $p "client-id") $o.clientId
  (print $p "client-secret") "${ENV:OIDC_CLIENT_SECRET}" (print $p "scopes") (join "," $o.scopes) (print $p "principal-field") $o.usernameClaim (print $p "user-mapping.file") "/rights/names.json") -}}
{{- end -}}
{{- include "trino.properties" (mergeOverwrite $c (deepCopy $v.trino.config) (deepCopy (index $v .role "config"))) -}}
{{- end -}}

{{- define "trino.jvm" -}}
{{- $heap := int (include "trino.heap" .) -}}
-server
-Xmx{{ $heap }}M
-XX:+UseG1GC
{{- if ge $heap 4096 }}
-XX:G1HeapRegionSize=32M
{{- end }}
-XX:+ExplicitGCInvokesConcurrent
-XX:+ExitOnOutOfMemoryError
-XX:-OmitStackTraceInFastThrow
-XX:ReservedCodeCacheSize={{ ternary "512M" "256M" (ge $heap 4096) }}
-XX:PerMethodRecompilationCutoff=10000
-XX:PerBytecodeRecompilationCutoff=10000
-Djdk.attach.allowAttachSelf=true
-Djdk.nio.maxCachedBufferSize=2000000
-Dfile.encoding=UTF-8
--enable-native-access=ALL-UNNAMED
--sun-misc-unsafe-memory-access=allow
{{- if include "trino.hasCa" .context }}
-Djavax.net.ssl.trustStore=/private/authorities.p12
-Djavax.net.ssl.trustStorePassword=changeit
{{- end }}
{{- end -}}

{{/* The chart's own certificate, made once for one rendering: .Values.tls.made has Ca, Crt, Key (base64) and Sum. */}}
{{- define "trino.tls" -}}
{{- if not (hasKey .Values.tls "made") -}}
{{- $full := include "common.names.fullname" . -}}{{- $ns := .Release.Namespace -}}{{- $nodes := include "trino.nodes" . -}}
{{- $hosts := list "localhost" $full (printf "%s.%s" $full $ns) (printf "%s.%s.svc" $full $ns) (printf "%s.%s.svc.cluster.local" $full $ns) (printf "*.%s.%s.svc" $nodes $ns) -}}
{{- $hosts = concat $hosts .Values.tls.extraHosts -}}{{- $sum := $hosts | join "," | sha256sum | trunc 16 -}}
{{- $old := lookup "v1" "Secret" $ns (printf "%s-tls" $full) -}}
{{- if and $old $old.data (eq (dig "metadata" "annotations" "trino/hosts" "" $old) $sum) -}}
{{- $_ := set .Values.tls "made" (dict "Ca" (index $old.data "ca.crt") "Crt" (index $old.data "tls.crt") "Key" (index $old.data "tls.key") "Sum" $sum) -}}
{{- else -}}
{{- $ca := genCA (printf "%s-ca" $full | trunc 60) 3650 -}}{{- $crt := genSignedCert ($full | trunc 63) (list "127.0.0.1") $hosts 3650 $ca -}}
{{- $_ := set .Values.tls "made" (dict "Ca" ($ca.Cert | b64enc) "Crt" ($crt.Cert | b64enc) "Key" ($crt.Key | b64enc) "Sum" $sum) -}}
{{- end -}}
{{- end -}}
{{- end -}}

{{/* What every pod has. */}}
{{- define "trino.pod" -}}
serviceAccountName: {{ include "common.names.serviceAccount" . }}
automountServiceAccountToken: false
enableServiceLinks: false
{{- include "common.images.pullSecrets" . | nindent 0 }}
{{- include "common.security.pod" . | nindent 0 }}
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

{{- define "trino.image" -}}
image: {{ include "common.images.image" (dict "image" .Values.image "context" $) }}
imagePullPolicy: {{ .Values.image.pullPolicy }}
{{ include "common.security.container" . }}
{{- end -}}

{{/* The one container of a node. Usage: include "trino.node" (dict "context" $ "role" "coordinator") */}}
{{- define "trino.node" -}}
{{- $ := .context -}}{{- $v := $.Values -}}{{- $o := $v.objectStorage -}}
{{ include "trino.image" $ }}
command: [bash, /scripts/start.sh]
env:
  - {name: POD_NAME, valueFrom: {fieldRef: {fieldPath: metadata.name}}}
  - {name: NODE_ADDRESS, value: "$(POD_NAME).{{ include "trino.nodes" $ }}.{{ $.Release.Namespace }}.svc"}
  - {name: INTERNAL_SECRET, valueFrom: {secretKeyRef: {name: {{ include "trino.secret" $ }}, key: internal-secret}}}
  {{- if and (eq .role "coordinator") $v.auth.oidc.issuer }}
  - {name: OIDC_CLIENT_SECRET, valueFrom: {secretKeyRef: {name: {{ $v.auth.oidc.existingSecret }}, key: oidc-client-secret}}}
  {{- end }}
  {{- if and $v.faultTolerance.enabled $o.existingSecret }}
  - {name: EXCHANGE_S3_ID, valueFrom: {secretKeyRef: {name: {{ $o.existingSecret }}, key: {{ $o.accessKeyKey }}}}}
  - {name: EXCHANGE_S3_KEY, valueFrom: {secretKeyRef: {name: {{ $o.existingSecret }}, key: {{ $o.secretKeyKey }}}}}
  {{- end }}
  {{- range $n, $c := include "trino.catalogs" $ | fromJson }}
  {{- range $k, $s := $c.secrets }}
  - {name: {{ include "trino.catalogVariable" (list $n $k) }}, valueFrom: {secretKeyRef: {name: {{ $s.name }}, key: {{ $s.key }}}}}
  {{- end }}
  {{- end }}
{{- with $v.trino.envFrom }}
envFrom: {{- toYaml . | nindent 2 }}
{{- end }}
ports: [{name: https, containerPort: 8443}]
startupProbe: {exec: {command: [bash, /scripts/ready.sh]}, periodSeconds: 3, timeoutSeconds: 5, failureThreshold: 120}
readinessProbe: {exec: {command: [bash, /scripts/ready.sh]}, periodSeconds: 10, timeoutSeconds: 5}
livenessProbe: {httpGet: {path: /v1/info, port: 8443, scheme: HTTPS}, periodSeconds: 20, timeoutSeconds: 10, failureThreshold: 6}
resources: {{- include "trino.resources" . | nindent 2 }}
volumeMounts:
  - {name: settings, mountPath: /etc/trino, readOnly: true}
  - {name: rights, mountPath: /rights, readOnly: true}
  - {name: scripts, mountPath: /scripts, readOnly: true}
  - {name: accounts, mountPath: /accounts, readOnly: true}
  - {name: tls, mountPath: /tls, readOnly: true}
  - {name: private, mountPath: /private}
  - {name: data, mountPath: /data/trino}
  - {name: tmp, mountPath: /tmp}
  {{- if $v.spill.enabled }}
  - {name: spill, mountPath: /spill}
  {{- end }}
  {{- if include "trino.hasCa" $ }}
  - {name: ca-sources, mountPath: /ca-sources, readOnly: true}
  {{- end }}
{{- end -}}

{{- define "trino.volumes" -}}
{{- $ := .context -}}{{- $v := $.Values -}}{{- $full := include "common.names.fullname" $ -}}
- name: settings
  projected:
    sources:
      - configMap: {name: {{ $full }}-{{ .role }}}
      - configMap:
          name: {{ $full }}-catalogs
          items:
            {{- range $n, $_ := include "trino.catalogs" $ | fromJson }}
            - {key: {{ $n }}.properties, path: catalog/{{ $n }}.properties}
            {{- else }}
            - {key: none, path: catalog/none}
            {{- end }}
- {name: rights, configMap: {name: {{ $full }}-rights}}
- {name: scripts, configMap: {name: {{ $full }}-scripts}}
- name: accounts      # one file with the password for each account; workers only know the two that the chart itself uses
  projected:
    sources:
      - secret:
          name: {{ include "trino.secret" $ }}
          items:
            - {key: metrics-password, path: trino-metrics}
            {{- if eq .role "coordinator" }}
            - {key: admin-password, path: {{ $v.auth.adminUser | quote }}}
            {{- else }}
            - {key: stop-password, path: trino-stop}
            {{- end }}
      {{- if eq .role "coordinator" }}
      {{- range $v.auth.accounts }}
      - secret: {name: {{ .existingSecret }}, items: [{key: password, path: {{ .name | quote }}}]}
      {{- end }}
      {{- end }}
- {name: tls, secret: {secretName: {{ include "trino.tlsSecret" $ }}}}
- {name: private, emptyDir: {medium: Memory, sizeLimit: 8Mi}}      # hashed passwords and the key: never on a disk
- {name: data, emptyDir: {sizeLimit: 1Gi}}
- {name: tmp, emptyDir: {sizeLimit: 2Gi}}
{{- if $v.spill.enabled }}
- {name: spill, emptyDir: {sizeLimit: {{ $v.spill.size }}}}
{{- end }}
{{- if include "trino.hasCa" $ }}
- name: ca-sources
  projected:
    sources:
      {{- with $v.trustedCA.existingConfigMap }}
      - configMap: {name: {{ . }}}
      {{- end }}
      {{- if $v.trustedCA.openshift }}
      - configMap: {name: {{ $full }}-trusted-ca, items: [{key: ca-bundle.crt, path: openshift-cluster.crt}]}
      {{- end }}
{{- end }}
{{- end -}}

{{/* A change of its settings restarts a node; changes of the rights reach it without that. */}}
{{- define "trino.annotations" -}}
{{- $x := dict "checksum/settings" (print (include "trino.settings" .) (include "trino.catalogFiles" .context) (.context.Files.Glob "files/scripts/*").AsConfig | sha256sum | trunc 40) -}}
{{- /* Other names in the chart's own certificate also mean a new authority, which a node only reads at its start. */ -}}
{{- if not .context.Values.tls.existingSecret -}}{{- include "trino.tls" .context -}}{{- $_ := set $x "checksum/names" .context.Values.tls.made.Sum -}}{{- end -}}
{{- toYaml (merge (deepCopy .context.Values.podAnnotations) $x) -}}
{{- end -}}

{{/* A pod that asks questions with Trino's own command line: demo and helm test. */}}
{{- define "trino.client" -}}
{{ include "trino.image" . }}
env:
  - {name: SERVER, value: "https://{{ include "trino.host" . }}:8443"}
  - {name: TRINO_USER, value: {{ .Values.auth.adminUser | quote }}}
  - {name: TRINO_PASSWORD, valueFrom: {secretKeyRef: {name: {{ include "trino.secret" . }}, key: admin-password}}}
  - {name: NODES, value: {{ add 1 (ternary .Values.workers.autoscaling.minReplicas .Values.workers.replicas .Values.workers.autoscaling.enabled) | quote }}}
  - {name: DEMO, value: {{ .Values.demo.enabled | quote }}}
resources:
  requests: {cpu: 50m, memory: 128Mi}
  limits: {memory: 512Mi}
volumeMounts:
  - {name: scripts, mountPath: /scripts, readOnly: true}
  - {name: ca, mountPath: /ca, readOnly: true}
  - {name: tmp, mountPath: /tmp}
{{- end -}}
{{- define "trino.clientVolumes" -}}
- {name: scripts, configMap: {name: {{ include "common.names.fullname" . }}-scripts}}
- {name: ca, secret: {secretName: {{ include "trino.tlsSecret" . }}, items: [{key: ca.crt, path: ca.crt}]}}
- {name: tmp, emptyDir: {}}
{{- end -}}

{{- define "trino.validate" -}}
{{- $v := .Values -}}{{- $type := include "common.exposure.type" . -}}
{{- $seen := list "trino-stop" "trino-metrics" -}}
{{- if has $v.auth.adminUser $seen -}}{{ fail "auth.adminUser: the chart itself uses trino-stop and trino-metrics" }}{{- end -}}{{- $seen = append $seen $v.auth.adminUser -}}
{{- range $v.auth.accounts -}}
{{- if has .name $seen -}}{{ fail (printf "auth.accounts: the name %q is taken" .name) }}{{- end -}}{{- $seen = append $seen .name -}}
{{- end -}}
{{- range $v.auth.oidc.adminUsers -}}{{- if has . $seen -}}{{ fail (printf "auth.oidc.adminUsers: %q is an account with a password; nobody from the company sign-in may have that name" .) }}{{- end -}}{{- end -}}
{{- range $v.access.catalogs -}}
{{- range $g := default list .groups -}}{{- if not (hasKey $v.auth.groups $g) -}}{{ fail (printf "access.catalogs: the group %q is not in auth.groups" $g) }}{{- end -}}{{- end -}}
{{- if not (hasKey (include "trino.catalogs" $ | fromJson) .catalog) -}}{{ fail (printf "access.catalogs: there is no catalog %q in catalogs" .catalog) }}{{- end -}}
{{- end -}}
{{- range $k, $_ := $v.access.rules -}}{{- if has $k (list "catalogs" "queries" "system_information" "principals") -}}{{ fail (printf "access.rules.%s is written by the chart: use access.catalogs, auth.accounts and auth.authenticated" $k) }}{{- end -}}{{- end -}}
{{- range $n, $c := $v.catalogs -}}
{{- if not (hasKey (default dict $c.properties) "connector.name") -}}{{ fail (printf "catalogs.%s.properties needs connector.name" $n) }}{{- end -}}
{{- include "trino.clear" (dict "where" (printf "catalogs.%s.properties" $n) "map" $c.properties "hint" (printf "Name its Secret in catalogs.%s.secrets" $n)) -}}
{{- end -}}
{{- $hint := "Write ${ENV:NAME} and bring NAME from a Secret with trino.envFrom" -}}
{{- range $w, $m := dict "trino.config" $v.trino.config "coordinator.config" $v.coordinator.config "workers.config" $v.workers.config -}}
{{- include "trino.clear" (dict "where" $w "map" $m "hint" $hint) -}}
{{- range $k, $_ := $m -}}
{{- if or (has $k (list "coordinator" "discovery.uri" "node-scheduler.include-coordinator" "http-server.http.port" "http-server.process-forwarded" "http-server.authentication.type" "http-server.authentication.allow-insecure-over-http" "retry-policy")) (hasPrefix "http-server.https." $k) (hasPrefix "internal-communication." $k) -}}
{{- fail (printf "%s: %s is set by the chart" $w $k) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- range $n, $t := $v.trino.files -}}
{{- if or (has $n (list "config.properties" "node.properties" "jvm.config" "log.properties" "access-control.properties" "password-authenticator.properties" "exchange-manager.properties" "group-provider.properties")) -}}{{ fail (printf "trino.files: %s is written by the chart" $n) }}{{- end -}}
{{- range $line := splitList "\n" $t -}}{{- $p := splitn "=" 2 $line -}}{{- if $p._1 -}}{{- include "trino.clear" (dict "where" (printf "trino.files, %s" $n) "map" (dict (trim $p._0) $p._1) "hint" $hint) -}}{{- end -}}{{- end -}}
{{- end -}}
{{- if and $v.auth.oidc.issuer (not $v.auth.oidc.existingSecret) -}}{{ fail "auth.oidc.existingSecret is required: a Secret with the key oidc-client-secret" }}{{- end -}}
{{- if and $v.auth.oidc.issuer (eq $type "none") -}}{{ fail "auth.oidc needs a public address, to which the company sign-in sends people back: set exposure" }}{{- end -}}
{{- if and $v.faultTolerance.enabled (not $v.objectStorage.enabled) -}}{{ fail "faultTolerance needs objectStorage.enabled: the intermediate results must outlive a worker" }}{{- end -}}
{{- if and $v.objectStorage.enabled (not $v.faultTolerance.enabled) -}}{{ fail "objectStorage is for the intermediate results of faultTolerance: set faultTolerance.enabled too, or describe a data lake in catalogs" }}{{- end -}}
{{- if $v.objectStorage.enabled -}}
{{- include "common.validate.required" (dict "value" $v.objectStorage.bucket "name" "objectStorage.bucket" "hint" "the bucket for intermediate results") -}}
{{- if and $v.objectStorage.endpoint (not $v.objectStorage.existingSecret) -}}{{ fail "objectStorage.existingSecret is required with objectStorage.endpoint: a Secret with the two keys of the bucket" }}{{- end -}}
{{- end -}}
{{- if and $v.workers.autoscaling.enabled (gt (int $v.workers.autoscaling.minReplicas) (int $v.workers.autoscaling.maxReplicas)) -}}{{ fail "workers.autoscaling: minReplicas is larger than maxReplicas" }}{{- end -}}
{{- if ne $type "none" -}}
{{- include "common.validate.required" (dict "value" $v.exposure.host "name" "exposure.host" "hint" "the public name, or set exposure.type=none") -}}
{{- if not $v.exposure.tls.enabled -}}{{ fail "exposure.tls.enabled=false would send passwords readable through other networks" }}{{- end -}}
{{- if and (eq $type "ingress") (not $v.exposure.annotations) -}}{{ fail "Trino speaks HTTPS: an Ingress needs the annotation of your ingress controller for HTTPS to the pods, in exposure.annotations" }}{{- end -}}
{{- if and $v.tls.existingSecret (eq $type "route") (not $v.exposure.tls.destinationCA) -}}{{ fail "exposure.tls.destinationCA is required with tls.existingSecret: the router must know the authority of that certificate (its ca.crt)" }}{{- end -}}
{{- end -}}
{{- if and $v.monitoring.rules.enabled (not $v.monitoring.serviceMonitor.enabled) -}}{{ fail "monitoring.rules.enabled needs monitoring.serviceMonitor.enabled" }}{{- end -}}
{{- end -}}

{{/* The files of /etc/trino for one kind of node. */}}
{{- define "trino.settings" -}}
{{- $ := .context -}}{{- $v := $.Values -}}{{- $o := $v.objectStorage -}}
config.properties: |
  {{- include "trino.config" . | trim | nindent 2 }}
node.properties: |
  node.environment={{ $v.trino.environment }}
  node.data-dir=/data/trino
  node.internal-address=${ENV:NODE_ADDRESS}
jvm.config: |
  {{- include "trino.jvm" . | nindent 2 }}
log.properties: |
  {{- include "trino.properties" $v.trino.logLevels | trim | nindent 2 }}
password-authenticator.properties: |
  password-authenticator.name=file
  file.password-file=/private/password.db
access-control.properties: |
  access-control.name=file
  security.config-file=/rights/rules.json
  security.refresh-period=5s
{{- if and $v.auth.groups (eq .role "coordinator") }}
group-provider.properties: |
  group-provider.name=file
  file.group-file=/rights/groups.txt
  file.refresh-period=5s
{{- end }}
{{- if $v.faultTolerance.enabled }}
exchange-manager.properties: |
  exchange-manager.name=filesystem
  exchange.base-directories=s3://{{ $o.bucket }}/{{ default (printf "%s/%s" $.Release.Namespace (include "common.names.fullname" $)) $o.prefix | trimAll "/" }}
  exchange.s3.region={{ $o.region }}
  {{- if $o.endpoint }}
  exchange.s3.endpoint={{ $o.endpoint }}
  exchange.s3.path-style-access=true
  {{- end }}
  {{- if $o.existingSecret }}
  exchange.s3.aws-access-key=${ENV:EXCHANGE_S3_ID}
  exchange.s3.aws-secret-key=${ENV:EXCHANGE_S3_KEY}
  {{- end }}
{{- end }}
{{- range $n, $t := $v.trino.files }}
{{ $n }}: |
  {{- $t | nindent 2 }}
{{- end }}
{{- end -}}

{{- define "trino.catalogFiles" -}}
{{- range $n, $c := include "trino.catalogs" . | fromJson }}
{{ $n }}.properties: |
  {{- include "trino.properties" $c.properties | trim | nindent 2 }}
  {{- range $k, $_ := $c.secrets }}
  {{ $k }}=${ENV:{{ include "trino.catalogVariable" (list $n $k) }}}
  {{- end }}
{{- else }}
none: ""
{{- end }}
{{- end -}}
