{{- define "vec.replicas" -}}{{ ternary (int .Values.ha.replicas) 1 .Values.ha.enabled }}{{- end -}}
{{- define "vec.headless" -}}{{ include "common.names.fullname" . | trunc 54 | trimSuffix "-" }}-headless{{- end -}}
{{- define "vec.inputsSecret" -}}{{ default (printf "%s-inputs" (include "common.names.fullname" .)) .Values.inputs.existingSecret }}{{- end -}}
{{- define "vec.tlsSecret" -}}{{ default (printf "%s-tls" (include "common.names.fullname" .)) .Values.tls.existingSecret }}{{- end -}}
{{- define "vec.withPassword" -}}{{ if or .Values.inputs.http.enabled .Values.inputs.splunk.enabled }}true{{ end }}{{- end -}}

{{/* The ports that are open: name, number, and whether senders sign in with a password or token. */}}
{{- define "vec.ports" -}}
{{- $i := .Values.inputs -}}{{- $p := list -}}
{{- if $i.http.enabled }}{{ $p = append $p (dict "name" "http" "port" 8080 "password" true) }}{{ end -}}
{{- if $i.splunk.enabled }}{{ $p = append $p (dict "name" "splunk" "port" 8088 "password" true) }}{{ end -}}
{{- if $i.syslog.enabled }}{{ $p = append $p (dict "name" "syslog" "port" 6514 "password" false) }}{{ end -}}
{{- if $i.otlp.enabled }}{{ $p = append $p (dict "name" "otlp-grpc" "port" 4317 "password" false) }}{{ $p = append $p (dict "name" "otlp-http" "port" 4318 "password" false) }}{{ end -}}
{{- if $i.fluent.enabled }}{{ $p = append $p (dict "name" "fluent" "port" 24224 "password" false) }}{{ end -}}
{{- if $i.datadog.enabled }}{{ $p = append $p (dict "name" "datadog" "port" 8282 "password" false) }}{{ end -}}
{{- if $i.vector.enabled }}{{ $p = append $p (dict "name" "vector" "port" 6000 "password" false) }}{{ end -}}
{{- toJson $p -}}
{{- end -}}

{{/* The inputs with a public address: with passthrough the router cannot look at the path, so there is only one. */}}
{{- define "vec.public" -}}
{{- $p := list -}}
{{- if .Values.inputs.http.enabled }}{{ $p = append $p (dict "name" "http" "path" "/") }}{{ end -}}
{{- if .Values.inputs.splunk.enabled }}{{ $p = append $p (dict "name" "splunk" "path" (ternary "/services/collector" "/" .Values.inputs.http.enabled)) }}{{ end -}}
{{- if and $p (eq .Values.exposure.tls.termination "passthrough") }}{{ $p = list (first $p) }}{{ end -}}
{{- toJson $p -}}
{{- end -}}

{{- define "vec.validate" -}}
{{- $v := .Values -}}{{- $ports := include "vec.ports" . | fromJsonArray -}}{{- $type := include "common.exposure.type" . -}}
{{- if not (or $ports $v.demo.enabled $v.config.sources) -}}{{ fail "nothing comes in: switch on one of inputs.*, for example inputs.http.enabled=true" }}{{- end -}}
{{- if and $v.ha.enabled (not $v.persistence.data.enabled) -}}{{ fail "ha.enabled needs persistence.data.enabled: every pod keeps the events that wait for an output" }}{{- end -}}
{{- if and $v.tls.verifyClients (not $v.tls.enabled) -}}{{ fail "tls.verifyClients needs tls.enabled" }}{{- end -}}
{{- $open := list -}}{{- range $ports -}}{{- if not .password -}}{{- $open = append $open .name -}}{{- end -}}{{- end -}}
{{- if and (ne $v.service.type "ClusterIP") (not $v.networkPolicy.from) -}}
{{- fail (printf "service.type=%s opens Vector to other networks: name them in networkPolicy.from, for example [{ipBlock: {cidr: 10.1.0.0/16}}]%s" $v.service.type (ternary (printf ". These inputs know no password: %s" (join ", " $open)) "" (gt (len $open) 0))) -}}
{{- end -}}
{{- if and $open (not $v.networkPolicy.enabled) (not $v.tls.verifyClients) -}}
{{- fail (printf "these inputs know no password: %s. Keep networkPolicy.enabled=true, or let senders show a certificate with tls.enabled and tls.verifyClients" (join ", " $open)) -}}
{{- end -}}
{{- if ne $type "none" -}}
{{- if not (include "vec.public" . | fromJsonArray) -}}{{ fail "exposure: only the inputs http and splunk get a public address, because they ask for a password. Switch one of them on" }}{{- end -}}
{{- include "common.validate.required" (dict "value" $v.exposure.host "name" "exposure.host" "hint" "the public name for senders outside the cluster, or set exposure.type=none") -}}
{{- if and $v.tls.enabled (ne $v.exposure.tls.termination "passthrough") -}}{{ fail "with tls.enabled the inputs speak TLS themselves: set exposure.tls.termination=passthrough" }}{{- end -}}
{{- if and (not $v.tls.enabled) (eq $v.exposure.tls.termination "passthrough") -}}{{ fail "exposure.tls.termination=passthrough needs tls.enabled" }}{{- end -}}
{{- if and $v.tls.enabled (eq $type "ingress") (not $v.exposure.annotations) -}}{{ fail "an Ingress in front of tls.enabled needs the annotation of your ingress controller for TLS passthrough: set it in exposure.annotations" }}{{- end -}}
{{- if and (not $v.exposure.tls.enabled) -}}{{ fail "exposure.tls.enabled=false would send the password readable through other networks" }}{{- end -}}
{{- end -}}
{{- $own := list "http" "splunk" "syslog" "otlp" "fluent" "datadog" "vector" "demo" "own_numbers" "own_changes" "events" "numbers" -}}
{{- range $what := list "sources" "transforms" "sinks" -}}{{- range $name, $_ := (index $v.config $what) -}}
{{- if has $name $own -}}{{ fail (printf "config.%s.%s: this name belongs to the chart, take another one" $what $name) }}{{- end -}}
{{- end -}}{{- end -}}
{{- if $v.config.sinks -}}{{ fail "config.sinks: use outputs, there every output also gets its waiting room on the volume" }}{{- end -}}
{{- range $k := list "data_dir" "api" "secret" "acknowledgements" -}}{{- if hasKey $v.config $k -}}{{ fail (printf "config.%s is set by the chart" $k) }}{{- end -}}{{- end -}}
{{- range $name, $o := $v.outputs -}}
{{- if has $name $own -}}{{ fail (printf "outputs.%s: this name belongs to the chart, take another one" $name) }}{{- end -}}
{{- if not $o.type -}}{{ fail (printf "outputs.%s.type: which kind of sink is it? See https://vector.dev/docs/reference/configuration/sinks/" $name) }}{{- end -}}
{{- if and (contains "SECRET[outputs." (toJson $o)) (not $v.outputsSecret) -}}{{ fail (printf "outputs.%s takes a value from SECRET[outputs...]: name the Secret in outputsSecret" $name) }}{{- end -}}
{{- end -}}
{{- if and $v.outputs $v.persistence.data.enabled (regexMatch "^[0-9]+Gi$" $v.persistence.data.size) -}}
{{- $need := mul (len $v.outputs) (int $v.buffer.maxSizeMiB) -}}{{- $have := mul (trimSuffix "Gi" $v.persistence.data.size | int) 1024 -}}
{{- if gt (add $need (div $have 20)) $have -}}{{ fail (printf "the waiting rooms need %d MiB (%d outputs of buffer.maxSizeMiB=%d) and do not fit on a volume of %s: raise persistence.data.size" $need (len $v.outputs) (int $v.buffer.maxSizeMiB) $v.persistence.data.size) }}{{- end -}}
{{- end -}}
{{- if and $v.monitoring.rules.enabled (not $v.monitoring.serviceMonitor.enabled) -}}{{ fail "monitoring.rules.enabled needs monitoring.serviceMonitor.enabled" }}{{- end -}}
{{- end -}}

{{/* A regular expression as VRL writes it. A single quote would end it. */}}
{{- define "vec.regex" -}}r'{{ . | replace "'" "\\x27" }}'{{- end -}}

{{/*
The masking, in VRL. Fields are hidden in the event's JSON text, because VRL cannot go through lists by field name; events
without such a field are not touched. The time stays a real time, which many outputs need.
*/}}
{{- define "vec.masking" -}}
{{- $m := .Values.masking -}}
{{- $names := list -}}{{- range $m.fields }}{{ $names = append $names (regexQuoteMeta .) }}{{ end -}}{{- $names = join "|" $names -}}
{{- if $names }}
text = encode_json(.)
if match(text, {{ include "vec.regex" (printf `(?i)"(?:%s)"\s*:` $names) }}) {
  time = .timestamp
  text = replace(text, {{ include "vec.regex" (printf `(?i)(?P<name>"(?:%s)"\s*:\s*)(?:"(?:[^"\\]|\\.)*"|-?[0-9][0-9.eE+-]*|true|false)` $names) }}, "${name}\"[hidden]\"")
  . = object!(parse_json!(text))
  if is_timestamp(time) { .timestamp = time }
}
{{- end }}
{{- $f := list -}}
{{- if and $names $m.inText }}{{ $f = append $f (include "vec.regex" (printf `(?i)\b(?:%s)"?\s*[=:]\s*"?(?:(?:Bearer|Basic|Splunk)\s+)?[^\s,;&"]+` $names)) }}{{ end -}}
{{- if $m.emailAddresses }}{{ $f = append $f (include "vec.regex" `[\w.+-]+@[\w-]+(?:\.[\w-]+)+`) }}{{ end -}}
{{- range $m.patterns }}{{ $f = append $f (include "vec.regex" .) }}{{ end -}}
{{- if $f }}
. = map_values(., recursive: true) -> |value| {
  if is_string(value) { redact(string!(value), filters: [{{ join ", " $f }}], redactor: {"type": "text", "replacement": "[hidden]"}) } else { value }
}
{{- end }}
{{- if not (or $names $f) }}
. = .
{{- end }}
{{- end -}}

{{/* Vector's settings, as JSON. Secrets are read by Vector itself from the mounted files. */}}
{{- define "vec.config" -}}
{{- $v := .Values -}}{{- $i := $v.inputs -}}
{{- $tls := dict -}}
{{- if $v.tls.enabled -}}{{- $tls = dict "enabled" true "crt_file" "/tls/tls.crt" "key_file" "/tls/tls.key" -}}
{{- if $v.tls.verifyClients -}}{{- $_ := set $tls "ca_file" "/tls/ca.crt" -}}{{- $_ := set $tls "verify_certificate" true -}}{{- end -}}{{- end -}}
{{- $t := ternary (dict "tls" $tls) (dict) $v.tls.enabled -}}
{{- $s := deepCopy (default dict $v.config.sources) -}}{{- $from := list -}}
{{- if $i.http.enabled -}}{{- $_ := set $s "http" (merge (dict "type" "http_server" "address" "0.0.0.0:8080" "strict_path" false "decoding" (dict "codec" "json") "auth" (dict "strategy" "basic" "username" $i.http.user "password" "SECRET[inputs.http-password]")) $t) -}}{{- $from = append $from "http" -}}{{- end -}}
{{- if $i.splunk.enabled -}}{{- $_ := set $s "splunk" (merge (dict "type" "splunk_hec" "address" "0.0.0.0:8088" "valid_tokens" (list "SECRET[inputs.splunk-token]")) $t) -}}{{- $from = append $from "splunk" -}}{{- end -}}
{{- if $i.syslog.enabled -}}{{- $_ := set $s "syslog" (merge (dict "type" "syslog" "mode" "tcp" "address" "0.0.0.0:6514") $t) -}}{{- $from = append $from "syslog" -}}{{- end -}}
{{- if $i.otlp.enabled -}}{{- $_ := set $s "otlp" (dict "type" "opentelemetry" "grpc" (merge (dict "address" "0.0.0.0:4317") $t) "http" (merge (dict "address" "0.0.0.0:4318") $t)) -}}{{- $from = append $from "otlp.logs" -}}{{- end -}}
{{- if $i.fluent.enabled -}}{{- $_ := set $s "fluent" (merge (dict "type" "fluent" "address" "0.0.0.0:24224") $t) -}}{{- $from = append $from "fluent" -}}{{- end -}}
{{- if $i.datadog.enabled -}}{{- $_ := set $s "datadog" (merge (dict "type" "datadog_agent" "address" "0.0.0.0:8282" "multiple_outputs" true) $t) -}}{{- $from = append $from "datadog.logs" -}}{{- end -}}
{{- if $i.vector.enabled -}}{{- $_ := set $s "vector" (merge (dict "type" "vector" "address" "0.0.0.0:6000") $t) -}}{{- $from = append $from "vector" -}}{{- end -}}
{{- if $v.demo.enabled -}}{{- $_ := set $s "demo" (dict "type" "demo_logs" "format" "shuffle" "interval" 2 "decoding" (dict "codec" "json") "lines" (without (.Files.Lines "files/demo.jsonl") "")) -}}{{- $from = append $from "demo" -}}{{- end -}}
{{- $from = concat $from $v.processing.inputs -}}
{{- $_ := set $s "own_numbers" (dict "type" "internal_metrics") -}}
{{- $tr := deepCopy (default dict $v.config.transforms) -}}
{{- if $v.processing.program -}}
{{- /* A mistake in the program lets the event pass unchanged, and is counted; the masking always runs after it. */ -}}
{{- $_ := set $tr "own_changes" (dict "type" "remap" "inputs" $from "source" $v.processing.program "drop_on_error" false "drop_on_abort" true) -}}{{- $from = list "own_changes" -}}
{{- end -}}
{{- $_ := set $tr "events" (dict "type" "remap" "inputs" $from "source" (ternary (include "vec.masking" .) ". = ." $v.masking.enabled) "drop_on_error" true) -}}
{{- $sinks := dict "numbers" (dict "type" "prometheus_exporter" "inputs" (list "own_numbers") "address" "0.0.0.0:9598") -}}
{{- if not $v.outputs -}}{{- $_ := set $sinks "print" (dict "type" "console" "inputs" (list "events") "encoding" (dict "codec" "json")) -}}{{- end -}}
{{- $buffer := dict "type" "disk" "max_size" (mul (int $v.buffer.maxSizeMiB) 1048576) "when_full" $v.buffer.whenFull -}}
{{- range $name, $o := $v.outputs -}}
{{- $_ := set $sinks $name (merge (deepCopy $o) (dict "inputs" (list "events") "buffer" (deepCopy $buffer) "acknowledgements" (dict "enabled" true))) -}}
{{- end -}}
{{- $secret := dict -}}
{{- if include "vec.withPassword" . -}}{{- $_ := set $secret "inputs" (dict "type" "directory" "path" "/secrets/inputs" "remove_trailing_whitespace" true) -}}{{- end -}}
{{- if $v.outputsSecret -}}{{- $_ := set $secret "outputs" (dict "type" "directory" "path" "/secrets/outputs" "remove_trailing_whitespace" true) -}}{{- end -}}
{{- /* Vector forgets a number that did not change for 5 minutes: a waiting room that is stuck would vanish just when it matters. */ -}}
{{- $c := dict "data_dir" "/var/lib/vector" "expire_metrics_secs" 604800 "api" (dict "enabled" true "address" "127.0.0.1:8686") "sources" $s "transforms" $tr "sinks" $sinks -}}
{{- if $secret -}}{{- $_ := set $c "secret" $secret -}}{{- end -}}
{{- toRawJson (merge $c (omit (deepCopy $v.config) "sources" "transforms")) -}}
{{- end -}}

{{/* What the server and helm test have in common: the settings, the secrets and the certificates. */}}
{{- define "vec.volumes" -}}
{{- $full := include "common.names.fullname" . -}}
- {name: config, configMap: {name: {{ $full }}}}
{{- if include "vec.withPassword" . }}
- {name: inputs, secret: {secretName: {{ include "vec.inputsSecret" . }}}}
{{- end }}
{{- with .Values.outputsSecret }}
- {name: outputs, secret: {secretName: {{ . }}}}
{{- end }}
{{- if .Values.tls.enabled }}
- {name: tls, secret: {secretName: {{ include "vec.tlsSecret" . }}}}
{{- end }}
{{- with .Values.trustedCA.existingConfigMap }}
- {name: ca, configMap: {name: {{ . }}}}
{{- end }}
{{- end -}}

{{- define "vec.mounts" -}}
- {name: config, mountPath: /etc/vector, readOnly: true}
{{- if include "vec.withPassword" . }}
- {name: inputs, mountPath: /secrets/inputs, readOnly: true}
{{- end }}
{{- if .Values.outputsSecret }}
- {name: outputs, mountPath: /secrets/outputs, readOnly: true}
{{- end }}
{{- if .Values.tls.enabled }}
- {name: tls, mountPath: /tls, readOnly: true}
{{- end }}
{{- if .Values.trustedCA.existingConfigMap }}
- {name: ca, mountPath: /ca, readOnly: true}
{{- end }}
{{- end -}}
