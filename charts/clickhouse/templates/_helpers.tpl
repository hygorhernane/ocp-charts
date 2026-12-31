{{- define "ch.name" -}}{{ include "common.names.fullname" . | trunc 42 | trimSuffix "-" }}{{- end -}}
{{- define "ch.secret" -}}{{ default (include "common.names.fullname" .) .Values.auth.existingSecret }}{{- end -}}
{{- define "ch.tlsSecret" -}}{{ default (printf "%s-tls" (include "common.names.fullname" .)) .Values.tls.existingSecret }}{{- end -}}
{{- define "ch.replicas" -}}{{ ternary (int .Values.ha.replicas) 1 .Values.ha.enabled }}{{- end -}}
{{/* "true" when Keeper and the encrypted traffic between servers are needed. */}}
{{- define "ch.cluster" -}}{{ or .Values.ha.enabled (gt (int .Values.shards) 1) }}{{- end -}}
{{- define "ch.headless" -}}{{ include "ch.name" . }}-pods{{- end -}}
{{- define "ch.keeperName" -}}{{ include "ch.name" . }}-keeper{{- end -}}
{{/* Secret of an account: its own, or the chart's. Call with (list $ $account). */}}
{{- define "ch.account" -}}{{ default (printf "%s-%s" (include "common.names.fullname" (first .)) (last .).name) (last .).existingSecret }}{{- end -}}
{{- define "ch.http" -}}{{ ternary 8443 8123 .Values.tls.enabled }}{{- end -}}
{{- define "ch.native" -}}{{ ternary 9440 9000 .Values.tls.enabled }}{{- end -}}
{{- define "ch.scheme" -}}{{ ternary "https" "http" .Values.tls.enabled }}{{- end -}}
{{- define "ch.url" -}}{{ include "ch.scheme" . }}://{{ include "common.names.fullname" . }}.{{ .Release.Namespace }}.svc:{{ include "ch.http" . }}{{- end -}}
{{- define "ch.prefix" -}}{{ default (printf "%s/%s" .Release.Namespace (include "common.names.fullname" .)) .Values.objectStorage.prefix | trimAll "/" }}{{- end -}}
{{- define "ch.keepers" -}}{{- $l := list -}}{{- range $i := until (int .Values.keeper.replicas) -}}{{- $l = append $l (printf "%s-%d.%s.%s.svc" (include "ch.keeperName" $) $i (include "ch.keeperName" $) $.Release.Namespace) -}}{{- end -}}{{- join " " $l -}}{{- end -}}
{{/* The chart's own certificate, made once for all names, also those of servers that come later. */}}
{{- define "ch.tls" -}}
{{- if not (hasKey .Values.tls "made") -}}
{{- $full := include "common.names.fullname" . -}}{{- $ns := .Release.Namespace -}}
{{- $hosts := list "localhost" $full (printf "%s.%s" $full $ns) (printf "%s.%s.svc" $full $ns) (printf "%s.%s.svc.cluster.local" $full $ns) (printf "*.%s.%s.svc" (include "ch.headless" .) $ns) (printf "*.%s.%s.svc" (include "ch.keeperName" .) $ns) -}}
{{- /* ClickHouse compares a name with a star to the full name that DNS gives it. */ -}}
{{- $hosts = concat $hosts (list (printf "*.%s.%s.svc.cluster.local" (include "ch.headless" .) $ns) (printf "*.%s.%s.svc.cluster.local" (include "ch.keeperName" .) $ns)) -}}
{{- $hosts = concat $hosts .Values.tls.extraHosts -}}{{- $sum := $hosts | join "," | sha256sum | trunc 16 -}}
{{- $old := lookup "v1" "Secret" $ns (printf "%s-tls" $full) -}}
{{- if and $old $old.data (eq (dig "metadata" "annotations" "clickhouse/hosts" "" $old) $sum) (lookup "v1" "Secret" $ns (printf "%s-ca" $full)) -}}
{{- $_ := set .Values.tls "made" (dict "Ca" (index $old.data "ca.crt") "Crt" (index $old.data "tls.crt") "Key" (index $old.data "tls.key") "Sum" $sum) -}}
{{- else -}}
{{- /* New names: the same authority signs again, so that old and new servers understand each other during the update. */ -}}
{{- $ca := genCA (printf "%s-ca" $full | trunc 60) 3650 -}}
{{- $oldCa := lookup "v1" "Secret" $ns (printf "%s-ca" $full) -}}
{{- if and $oldCa $oldCa.data -}}{{- $ca = buildCustomCert (index $oldCa.data "tls.crt") (index $oldCa.data "tls.key") -}}{{- end -}}
{{- $_ := set .Values.tls "newCa" (dict "Crt" ($ca.Cert | b64enc) "Key" ($ca.Key | b64enc)) -}}{{- $crt := genSignedCert ($full | trunc 63) (list "127.0.0.1") $hosts 3650 $ca -}}
{{- $_ := set .Values.tls "made" (dict "Ca" ($ca.Cert | b64enc) "Crt" ($crt.Cert | b64enc) "Key" ($crt.Key | b64enc) "Sum" $sum) -}}
{{- end -}}
{{- end -}}
{{- end -}}
{{- define "ch.needsTls" -}}{{ or .Values.tls.enabled (eq (include "ch.cluster" .) "true") }}{{- end -}}

{{/* Every server by name, for setup, backup and tests. */}}
{{- define "ch.servers" -}}
{{- $l := list -}}
{{- range $s := until (int .Values.shards) -}}{{- range $r := until (int (include "ch.replicas" $)) -}}
{{- $l = append $l (printf "%s://%s-s%d-%d.%s.%s.svc:%s" (include "ch.scheme" $) (include "ch.name" $) $s $r (include "ch.headless" $) $.Release.Namespace (include "ch.http" $)) -}}
{{- end -}}{{- end -}}
{{- join " " $l -}}
{{- end -}}

{{- define "ch.resources" -}}
{{- if .Values.resources -}}
{{- toYaml .Values.resources -}}
{{- else -}}
{{- $p := index (dict "small" (list "250m" "2" "1Gi" "2Gi") "medium" (list "1" "4" "4Gi" "8Gi") "large" (list "4" "16" "32Gi" "32Gi")) .Values.size -}}
requests: {cpu: {{ index $p 0 | quote }}, memory: {{ index $p 2 }}}
limits: {cpu: {{ index $p 1 | quote }}, memory: {{ index $p 3 }}}
{{- end -}}
{{- end -}}

{{- define "ch.validate" -}}
{{- $v := .Values -}}{{- $type := include "common.exposure.type" . -}}{{- $cluster := eq (include "ch.cluster" .) "true" -}}
{{- if and $cluster (not $v.persistence.data.enabled) -}}{{ fail "a cluster needs persistence.data.enabled" }}{{- end -}}
{{- $old := dict -}}
{{- range (lookup "apps/v1" "StatefulSet" .Release.Namespace "").items -}}{{- if hasPrefix (printf "%s-s" (include "ch.name" $)) .metadata.name -}}{{- if eq (dig "labels" "app.kubernetes.io/component" "" .metadata) "server" -}}{{- $_ := set $old .metadata.name . -}}{{- end -}}{{- end -}}{{- end -}}
{{- if $old -}}
{{- if ne (dig "metadata" "annotations" "clickhouse/cluster" "" (first (values $old))) (include "ch.cluster" .) -}}
{{- fail "one server and a cluster store their tables differently, so this is a new installation: see \"One server or a cluster\" in the README" -}}
{{- end -}}
{{- if lt (int $v.shards) (len $old) -}}{{- fail (printf "shards: there are %d, and each holds rows that no other has. Fewer would lose them" (len $old)) -}}{{- end -}}
{{- end -}}
{{- $names := $v.clickhouse.databases -}}{{- if $v.demo.enabled -}}{{- $names = append $names "demo" -}}{{- end -}}
{{- if ne (len $names) (len (uniq $names)) -}}{{ fail "clickhouse.databases: a name is there twice (demo belongs to the example data while demo.enabled is on)" }}{{- end -}}
{{- $seen := list "admin" "default" -}}
{{- range $a := $v.auth.accounts -}}
{{- if has $a.name $seen -}}{{ fail (printf "auth.accounts: the name %q is taken" $a.name) }}{{- end -}}{{- $seen = append $seen $a.name -}}
{{- if and (not $a.existingSecret) (has $a.name (list "tls" "ca" "cluster" "scripts" "keeper")) -}}{{ fail (printf "auth.accounts: the chart uses the name of %q itself; take another name or existingSecret" $a.name) }}{{- end -}}
{{- $all := concat (default list $a.read) (default list $a.write) -}}
{{- if and (not $all) (not $a.admin) -}}{{ fail (printf "auth.accounts: %q may neither read nor write" $a.name) }}{{- end -}}
{{- range $all -}}{{- if not (has . $names) -}}{{ fail (printf "auth.accounts: %q uses the database %q, which is not in clickhouse.databases" $a.name .) }}{{- end -}}{{- end -}}
{{- end -}}
{{- if and $v.backup.enabled (not $v.objectStorage.enabled) -}}{{ fail "backup.enabled needs a bucket: set objectStorage" }}{{- end -}}
{{- if $v.objectStorage.enabled -}}
{{- if not $v.backup.enabled -}}{{ fail "objectStorage is for the backups: set backup.enabled too" }}{{- end -}}
{{- include "common.validate.required" (dict "value" $v.objectStorage.bucket "name" "objectStorage.bucket" "hint" "the bucket for the backups") -}}
{{- include "common.validate.required" (dict "value" $v.objectStorage.existingSecret "name" "objectStorage.existingSecret" "hint" "a Secret with the two keys of the bucket") -}}
{{- end -}}
{{- if ne $type "none" -}}
{{- include "common.validate.required" (dict "value" $v.exposure.host "name" "exposure.host" "hint" "the public name, or set exposure.type=none") -}}
{{- if not $v.exposure.tls.enabled -}}{{ fail "exposure.tls.enabled=false would send passwords readable through other networks" }}{{- end -}}
{{- if and $v.tls.enabled (eq $type "ingress") (not $v.exposure.annotations) -}}{{ fail "an Ingress in front of tls.enabled needs the annotation of your ingress controller for HTTPS to the pods: set it in exposure.annotations" }}{{- end -}}
{{- if and $v.tls.existingSecret $v.tls.enabled (eq $type "route") (not $v.exposure.tls.destinationCA) -}}{{ fail "exposure.tls.destinationCA is required with tls.existingSecret: the router checks the pods' certificate with it" }}{{- end -}}
{{- end -}}
{{- if and $v.monitoring.rules.enabled (not $v.monitoring.serviceMonitor.enabled) -}}{{ fail "monitoring.rules.enabled needs monitoring.serviceMonitor.enabled" }}{{- end -}}
{{- range $k, $_ := $v.clickhouse.config -}}
{{- if or (has $k (list "path" "tmp_path" "http_port" "https_port" "tcp_port" "tcp_port_secure" "interserver_http_port" "interserver_https_port" "interserver_http_host" "remote_servers" "zookeeper" "macros" "openSSL" "users_config" "user_directories" "listen_host")) (hasPrefix "include" $k) -}}{{ fail (printf "clickhouse.config.%s is set by the chart: use its own option if there is one" $k) }}{{- end -}}
{{- end -}}
{{- end -}}

{{/* The server's settings, laid over ClickHouse's own config.xml. "@remove" switches off what is not wanted. */}}
{{- define "ch.config" -}}
{{- $v := .Values -}}{{- $cluster := eq (include "ch.cluster" .) "true" -}}{{- $off := dict "@remove" "1" -}}
{{- $c := dict "listen_host" "0.0.0.0" "mysql_port" $off "postgresql_port" $off "grpc" $off "ssh_server" $off "interserver_http_port" $off -}}
{{- $_ := set $c "allow_no_password" 0 -}}{{- $_ := set $c "allow_plaintext_password" 0 -}}{{- $_ := set $c "allow_implicit_no_password" 0 -}}
{{- $_ := set $c "logger" (dict "level" "warning" "console" 1 "log" $off "errorlog" $off "levels" (dict "logger" (list (dict "name" "ServerErrorHandler" "level" "fatal")))) -}}
{{- $_ := set $c "prometheus" (dict "endpoint" "/metrics" "port" 9363 "metrics" true "events" true "asynchronous_metrics" true) -}}
{{- $_ := set $c "shutdown_wait_unfinished" 60 -}}
{{- /* Its own logs: what helps, for some days. The rest costs more than it gives on a small server. */ -}}
{{- $ttl := printf "event_date + INTERVAL %d DAY DELETE" (int $v.clickhouse.logDays) -}}
{{- range $t := list "query_log" "part_log" "query_views_log" "error_log" "asynchronous_metric_log" "metric_log" "crash_log" "backup_log" "asynchronous_insert_log" -}}{{- $_ := set $c $t (dict "ttl" $ttl) -}}{{- end -}}
{{- range $t := list "trace_log" "text_log" "query_thread_log" "query_metric_log" "instrumentation_trace_log" "iceberg_metadata_log" "delta_lake_metadata_log" "opentelemetry_span_log" "processors_profile_log" "background_schedule_pool_log" "zookeeper_connection_log" "aggregated_zookeeper_log" -}}{{- $_ := set $c $t $off -}}{{- end -}}
{{- if or $cluster $v.tls.enabled -}}
{{- $_ := set $c "openSSL" (dict "server" (dict "certificateFile" "/tls/tls.crt" "privateKeyFile" "/tls/tls.key" "caConfig" "/run/ch/ca.pem" "verificationMode" "none" "disableProtocols" "sslv2,sslv3,tlsv1,tlsv1_1") "client" (dict "certificateFile" "/tls/tls.crt" "privateKeyFile" "/tls/tls.key" "caConfig" "/run/ch/ca.pem" "verificationMode" "strict" "disableProtocols" "sslv2,sslv3,tlsv1,tlsv1_1")) -}}
{{- $_ := set $c "tcp_port_secure" 9440 -}}
{{- else -}}
{{- $_ := set $c "openSSL" (dict "client" (dict "caConfig" "/run/ch/ca.pem" "verificationMode" "strict")) -}}
{{- end -}}
{{- if $v.tls.enabled -}}{{- $_ := set $c "http_port" $off -}}{{- $_ := set $c "tcp_port" $off -}}{{- $_ := set $c "https_port" 8443 -}}{{- end -}}
{{- if $cluster -}}
{{- $_ := set $c "interserver_https_port" 9010 -}}{{- $_ := set $c "interserver_http_host" (dict "@from_env" "POD_ADDRESS") -}}
{{- $_ := set $c "macros" (dict "shard" (dict "@from_env" "SHARD") "replica" (dict "@from_env" "POD_NAME") "cluster" "default") -}}
{{- $shards := list -}}
{{- range $s := until (int $v.shards) -}}
{{- $r := list -}}{{- range $i := until (int (include "ch.replicas" $)) -}}{{- $r = append $r (dict "host" (printf "%s-s%d-%d.%s.%s.svc" (include "ch.name" $) $s $i (include "ch.headless" $) $.Release.Namespace) "port" 9440 "secure" 1) -}}{{- end -}}
{{- $shards = append $shards (dict "internal_replication" true "replica" $r) -}}
{{- end -}}
{{- $_ := set $c "remote_servers" (dict "@replace" "1" "default" (dict "secret" (dict "@from_env" "CLUSTER_SECRET") "shard" $shards)) -}}
{{- $k := list -}}{{- range $i := until (int $v.keeper.replicas) -}}{{- $k = append $k (dict "host" (printf "%s-%d.%s.%s.svc" (include "ch.keeperName" $) $i (include "ch.keeperName" $) $.Release.Namespace) "port" 9281 "secure" 1) -}}{{- end -}}
{{- $_ := set $c "zookeeper" (dict "node" $k "session_timeout_ms" 15000 "operation_timeout_ms" 10000) -}}
{{- $_ := set $c "interserver_http_credentials" (dict "user" "server" "password" (dict "@from_env" "CLUSTER_SECRET")) -}}
{{- /* Users made with SQL are the same on all servers. */ -}}
{{- $_ := set $c "user_directories" (dict "local_directory" $off "replicated" (dict "zookeeper_path" "/clickhouse/access")) -}}
{{- $_ := set $c "distributed_ddl" (dict "path" "/clickhouse/task_queue/ddl") -}}
{{- /* After losing its Keeper, a table asks for a new session at once, not after up to a minute. */ -}}
{{- $_ := set $c "merge_tree" (dict "zookeeper_session_expiration_check_period" 3) -}}
{{- $_ := set $c "default_replica_path" "/clickhouse/tables/{uuid}/{shard}" -}}{{- $_ := set $c "default_replica_name" "{replica}" -}}
{{- else -}}
{{- $_ := set $c "remote_servers" (dict "@replace" "1") -}}
{{- end -}}
{{- $q := list -}}{{- $db := $v.clickhouse.databases -}}{{- if $v.demo.enabled -}}{{- $db = append $db "demo" -}}{{- end -}}
{{- range $db -}}{{- $q = append $q (dict "query" (printf "CREATE DATABASE IF NOT EXISTS %s%s" . (ternary (printf " ENGINE = Replicated('/clickhouse/databases/%s', '{shard}', '{replica}')" .) "" $cluster))) -}}{{- end -}}
{{- $_ := set $c "startup_scripts" (dict "throw_on_error" true "scripts" $q) -}}
{{- if $v.objectStorage.enabled -}}
{{- $o := $v.objectStorage -}}
{{- $_ := set $c "named_collections" (dict "backup_bucket" (dict "url" (printf "%s/%s/%s/" (default (printf "https://s3.%s.amazonaws.com" $o.region) $o.endpoint | trimSuffix "/") $o.bucket (include "ch.prefix" .)) "access_key_id" (dict "@from_env" "S3_ID") "secret_access_key" (dict "@from_env" "S3_KEY"))) -}}
{{- end -}}
{{- toYaml (mergeOverwrite $c (deepCopy $v.clickhouse.config)) -}}
{{- end -}}

{{/* Settings of one Keeper server. Call with (list $ number). It shows itself only to those with a certificate of the installation.
     The wait before a new election is longer than ClickHouse's own (1 to 2 s): a volume in the network sometimes takes that long.
     Its control port answers only /ready: without "handlers" it would let everybody read and change the contents. */}}
{{- define "ch.keeperConfig" -}}
{{- $ := first . -}}{{- $i := last . -}}
{{- $raft := list -}}{{- range $n := until (int $.Values.keeper.replicas) -}}{{- $raft = append $raft (dict "id" (add1 $n) "hostname" (printf "%s-%d.%s.%s.svc" (include "ch.keeperName" $) $n (include "ch.keeperName" $) $.Release.Namespace) "port" 9234) -}}{{- end -}}
{{- $ssl := dict "certificateFile" "/tls/tls.crt" "privateKeyFile" "/tls/tls.key" "caConfig" "/tls/ca.crt" "loadDefaultCAFile" false "verificationMode" "strict" "disableProtocols" "sslv2,sslv3,tlsv1,tlsv1_1" -}}
{{- dict "listen_host" "0.0.0.0" "path" "/data" "logger" (dict "console" 1 "level" "warning" "levels" (dict "logger" (list (dict "name" "ServerErrorHandler" "level" "fatal")))) "openSSL" (dict "server" $ssl "client" $ssl)
  "prometheus" (dict "endpoint" "/metrics" "port" 9363 "metrics" true "events" true "asynchronous_metrics" true)
  "keeper_server" (dict "tcp_port_secure" 9281 "server_id" (add1 $i) "log_storage_path" "/data/log" "snapshot_storage_path" "/data/snapshots" "four_letter_word_white_list" "ruok,srvr"
    "coordination_settings" (dict "operation_timeout_ms" 10000 "session_timeout_ms" 30000 "raft_logs_level" "warning"
      "heart_beat_interval_ms" 500 "election_timeout_lower_bound_ms" 3000 "election_timeout_upper_bound_ms" 6000)
    "http_control" (dict "port" 9182 "readiness" (dict "endpoint" "/ready") "handlers" (dict "rule" (dict "url" "/ready" "handler" (dict "type" "ready"))))
    "raft_configuration" (dict "secure" true "server" $raft)) | toYaml -}}
{{- end -}}

{{/* What the program that writes the accounts and the setup Job read. No secrets. */}}
{{- define "ch.wanted" -}}
{{- $v := .Values -}}{{- $a := list -}}
{{- range $v.auth.accounts -}}{{- $a = append $a (dict "name" .name "admin" (default false .admin) "read" (default list .read) "write" (default list .write)) -}}{{- end -}}
{{- $db := $v.clickhouse.databases -}}{{- if $v.demo.enabled -}}{{- $db = append $db "demo" -}}{{- end -}}
{{- $p := deepCopy $v.clickhouse.profile -}}
{{- /* In a cluster, a table without copies would be a trap: each server would have other rows. With shards, ClickHouse would refuse the
       tables of the engine Distributed too, so there the helm test looks for the trap. */ -}}
{{- if eq (include "ch.cluster" .) "true" -}}{{- $p = merge $p (dict "database_replicated_allow_only_replicated_engine" (ternary 1 0 (eq (int $v.shards) 1)) "distributed_ddl_task_timeout" 60) -}}{{- end -}}
{{- toRawJson (dict "accounts" $a "databases" $db "databases_kept" $v.clickhouse.databases "cluster" (eq (include "ch.cluster" .) "true") "shards" (int $v.shards) "replicas" (int (include "ch.replicas" .)) "profile" $p) -}}
{{- end -}}

{{- define "ch.pod" -}}
serviceAccountName: {{ include "common.names.serviceAccount" . }}
automountServiceAccountToken: false
enableServiceLinks: false
{{- include "common.images.pullSecrets" . | nindent 0 }}
{{- include "common.security.pod" . | nindent 0 }}
{{- end -}}

{{- define "ch.placement" -}}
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

{{/* A container with Python that signs in as admin: setup, demo, backup, restore, helm test. */}}
{{- define "ch.python" -}}
image: {{ include "common.images.image" (dict "image" .Values.tools.image "context" $) }}
imagePullPolicy: {{ .Values.tools.image.pullPolicy }}
{{ include "common.security.container" . }}
resources:
  requests: {cpu: 20m, memory: 48Mi}
  limits: {memory: 256Mi}
{{- end -}}
{{- define "ch.python.env" -}}
- {name: PYTHONDONTWRITEBYTECODE, value: "1"}
- {name: PYTHONUNBUFFERED, value: "1"}
- {name: URL, value: {{ include "ch.url" . }}}
- {name: SERVERS, value: {{ include "ch.servers" . | quote }}}
- {name: ADMIN_PASSWORD, valueFrom: {secretKeyRef: {name: {{ include "ch.secret" . }}, key: admin-password}}}
{{- end -}}
{{- define "ch.python.mounts" -}}
- {name: scripts, mountPath: /scripts, readOnly: true}
- {name: config, mountPath: /config, readOnly: true}
- {name: tmp, mountPath: /tmp}
{{- if .Values.tls.enabled }}
- {name: ca, mountPath: /tls, readOnly: true}
{{- end }}
{{- end -}}
{{- define "ch.accounts.volume" -}}
- name: accounts
  projected:
    sources:
      {{- range .Values.auth.accounts }}
      - secret: {name: {{ include "ch.account" (list $ .) }}, items: [{key: password, path: {{ .name }}/password}]}
      {{- end }}
{{- end -}}
{{/* The two keys of the bucket. */}}
{{- define "ch.s3" -}}
- {name: S3_ID, valueFrom: {secretKeyRef: {name: {{ .Values.objectStorage.existingSecret }}, key: {{ .Values.objectStorage.accessKeyKey }}}}}
- {name: S3_KEY, valueFrom: {secretKeyRef: {name: {{ .Values.objectStorage.existingSecret }}, key: {{ .Values.objectStorage.secretKeyKey }}}}}
{{- end -}}
{{- define "ch.python.volumes" -}}
- {name: scripts, configMap: {name: {{ include "common.names.fullname" . }}-scripts}}
- {name: config, configMap: {name: {{ include "common.names.fullname" . }}}}
- {name: tmp, emptyDir: {}}
{{- if .Values.tls.enabled }}
- {name: ca, secret: {secretName: {{ include "ch.tlsSecret" . }}, items: [{key: ca.crt, path: ca.crt}]}}
{{- end }}
{{- end -}}
