{{- define "kui.secret" -}}{{ default (include "common.names.fullname" .) .Values.auth.local.existingSecret }}{{- end -}}
{{- define "kui.hasCa" -}}{{ if or .Values.trustedCA.existingConfigMap .Values.trustedCA.openshift }}true{{ end }}{{- end -}}

{{/* The clusters to show, with the demo's own first. */}}
{{- define "kui.clusters" -}}
{{- $full := include "common.names.fullname" . -}}{{- $l := list -}}
{{- if .Values.demo.enabled -}}
{{- $l = append $l (dict "name" "demo" "bootstrapServers" (printf "%s-demo:9092" $full) "readOnly" false "auth" (dict "type" "plain" "username" "shop" "existingSecret" (printf "%s-demo" $full))) -}}
{{- end -}}
{{- toJson (dict "l" (concat $l .Values.kafka.clusters)) -}}
{{- end -}}

{{- define "kui.validate" -}}
{{- $v := .Values -}}{{- $a := $v.auth -}}
{{- $l := (include "kui.clusters" . | fromJson).l -}}
{{- if not $l -}}{{ fail "kafka.clusters is empty: name at least one Kafka cluster (or set demo.enabled=true for a first look)" }}{{- end -}}
{{- if and (ne $v.exposure.type "none") (not $v.exposure.host) -}}{{ fail "exposure.host is required: the public name of the page (or set exposure.type=none)" }}{{- end -}}
{{- if and $v.monitoring.rules.enabled (not $v.monitoring.serviceMonitor.enabled) -}}{{ fail "monitoring.rules.enabled needs monitoring.serviceMonitor.enabled" }}{{- end -}}
{{- $seen := dict -}}
{{- range $c := $l -}}
{{- if hasKey $seen $c.name -}}{{ fail (printf "kafka.clusters: the name %s is there twice" $c.name) }}{{- end -}}{{- $_ := set $seen $c.name true -}}
{{- $k := default dict $c.auth -}}{{- $t := default "none" $k.type -}}
{{- if and (ne $t "none") (not $k.existingSecret) -}}{{ fail (printf "kafka.clusters, %s: auth.type %s needs auth.existingSecret" $c.name $t) }}{{- end -}}
{{- if and (eq $t "tls") (not (dig "tls" "enabled" false $c)) -}}{{ fail (printf "kafka.clusters, %s: auth.type tls needs tls.enabled" $c.name) }}{{- end -}}
{{- if and $c.schemaRegistry (dig "schemaRegistry" "username" "" $c) (not (dig "schemaRegistry" "existingSecret" "" $c)) -}}{{ fail (printf "kafka.clusters, %s: schemaRegistry.username needs schemaRegistry.existingSecret" $c.name) }}{{- end -}}
{{- end -}}
{{- if ne $a.type "local" -}}
{{- $g := get $a $a.type -}}
{{- if not $g.existingSecret -}}{{ fail (printf "auth.type %s needs auth.%s.existingSecret" $a.type $a.type) }}{{- end -}}
{{- if and (eq $a.type "oidc") (not $a.oidc.issuer) -}}{{ fail "auth.type oidc needs auth.oidc.issuer" }}{{- end -}}
{{- if and (eq $a.type "oidc") (eq $v.exposure.type "none") -}}{{ fail "auth.type oidc needs exposure.host: the sign-in service sends people back to it" }}{{- end -}}
{{- if and (eq $a.type "ldap") (or (not $a.ldap.host) (not $a.ldap.userBase) (not $a.ldap.bindDn)) -}}{{ fail "auth.type ldap needs auth.ldap.host, bindDn and userBase" }}{{- end -}}
{{- if and (eq $a.type "ldap") (or $g.adminGroups $g.readGroups) (not $a.ldap.groupBase) -}}{{ fail "auth.ldap.adminGroups and readGroups need auth.ldap.groupBase" }}{{- end -}}
{{- if and (eq $a.authenticated "none") (not $g.adminGroups) (not $g.readGroups) (not $a.roles) -}}{{ fail (printf "nobody could do anything: name auth.%s.adminGroups or readGroups, or set auth.authenticated to read or admin" $a.type) }}{{- end -}}
{{- end -}}
{{- end -}}

{{- define "kui.rights" -}}
{{- if eq . "admin" -}}
{{- range $r := list "applicationconfig" "clusterconfig" "ksql" "acl" "audit" "client_quotas" }}
- {resource: {{ $r }}, actions: [all]}
{{- end }}
{{- range $r := list "topic" "consumer" "schema" "connect" "connector" }}
- {resource: {{ $r }}, value: ".*", actions: [all]}
{{- end }}
{{- else -}}
{{- range $r := list "clusterconfig" "acl" "client_quotas" }}
- {resource: {{ $r }}, actions: [view]}
{{- end }}
- {resource: topic, value: ".*", actions: [view, messages_read, analysis_view]}
{{- range $r := list "consumer" "schema" "connect" "connector" }}
- {resource: {{ $r }}, value: ".*", actions: [view]}
{{- end }}
{{- end -}}
{{- end -}}

{{/* The configuration file. Passwords are only named in it, as ${NAME}. */}}
{{- define "kui.config" -}}
{{- $v := .Values -}}{{- $a := $v.auth -}}{{- $out := list -}}{{- $names := list -}}
{{- range $i, $c := (include "kui.clusters" . | fromJson).l -}}
{{- $names = append $names $c.name -}}
{{- $k := default dict $c.auth -}}{{- $t := default "none" $k.type -}}{{- $tls := dig "tls" "enabled" false $c -}}
{{- $sasl := has $t (list "plain" "scram-sha-256" "scram-sha-512") -}}
{{- $p := dict "security.protocol" (printf "%s%s" (ternary "SASL_" "" $sasl) (ternary "SSL" "PLAINTEXT" $tls)) -}}
{{- if $sasl -}}
{{- $_ := set $p "sasl.mechanism" (upper $t) -}}
{{- if $k.username -}}
{{- $_ := set $p "sasl.jaas.config" (printf "org.apache.kafka.common.security.%s required username=\"%s\" password=\"${KAFKA_%d_PASSWORD}\";" (ternary "plain.PlainLoginModule" "scram.ScramLoginModule" (eq $t "plain")) $k.username $i) -}}
{{- else -}}{{- $_ := set $p "sasl.jaas.config" (printf "${KAFKA_%d_JAAS}" $i) -}}{{- end -}}
{{- end -}}
{{- if and $tls (dig "tls" "caSecret" "" $c) -}}{{- $_ := set $p "ssl.truststore.type" "PEM" -}}{{- $_ := set $p "ssl.truststore.location" (printf "/kafka/%d/ca/ca.crt" $i) -}}{{- end -}}
{{- if eq $t "tls" -}}{{- $_ := set $p "ssl.keystore.type" "PKCS12" -}}{{- $_ := set $p "ssl.keystore.location" (printf "/kafka/%d/user/user.p12" $i) -}}{{- $_ := set $p "ssl.keystore.password" (printf "${KAFKA_%d_PASSWORD}" $i) -}}{{- end -}}
{{- $x := dict "name" $c.name "bootstrapServers" $c.bootstrapServers "readOnly" (ne (toString (default "true" (ternary "false" "true" (eq (toString (get $c "readOnly")) "false")))) "false") "properties" $p "audit" (dict "consoleAuditEnabled" true "topicAuditEnabled" false "level" "ALTER_ONLY") -}}
{{- with $c.schemaRegistry -}}{{- if .url -}}
{{- $_ := set $x "schemaRegistry" .url -}}
{{- if .username -}}{{- $_ := set $x "schemaRegistryAuth" (dict "username" .username "password" (printf "${KAFKA_%d_REGISTRY}" $i)) -}}{{- end -}}
{{- end -}}{{- end -}}
{{- $cs := list -}}
{{- range $j, $n := default list $c.connect -}}
{{- $o := dict "name" $n.name "address" $n.url -}}{{- if $n.username -}}{{- $_ := set $o "username" $n.username -}}{{- $_ := set $o "password" (printf "${KAFKA_%d_CONNECT_%d}" $i $j) -}}{{- end -}}
{{- $cs = append $cs $o -}}
{{- end -}}
{{- if $cs -}}{{- $_ := set $x "kafkaConnect" $cs -}}{{- end -}}
{{- with $c.masking -}}{{- $_ := set $x "masking" . -}}{{- end -}}
{{- $out = append $out (mergeOverwrite $x (deepCopy (default dict $c.config))) -}}
{{- end -}}
{{- $auth := dict "type" (get (dict "local" "LOGIN_FORM" "oidc" "OAUTH2" "ldap" "LDAP") $a.type) -}}
{{- $s := dict
  "kafka" (dict "clusters" $out)
  "auth" $auth
  "dynamic" (dict "config" (dict "enabled" false))
  "github" (dict "release" (dict "info" (dict "enabled" false)))
  "http" (dict "error" (dict "excludeStackTraces" true))
  "management" (dict "server" (dict "port" 8081) "endpoint" (dict "health" (dict "probes" (dict "enabled" true))))
  "metrics" (dict "management-port" (dict "enabled" true))
  "logging" (dict "level" (dict "io.kafbat.ui" "INFO" "reactor.netty.http.server.AccessLog" "WARN")) -}}
{{- if eq $a.type "local" -}}{{- $_ := set $s "spring" (dict "security" (dict "user" (dict "name" $a.local.user "password" "${SIGNIN_PASSWORD}"))) -}}{{- end -}}
{{- if eq $a.type "oidc" -}}
{{- $o := $a.oidc -}}
{{- $_ := set $auth "oauth2" (dict "client" (dict $o.name (dict "provider" $o.name "client-name" $o.displayName "clientId" $o.clientId "clientSecret" "${SIGNIN_PASSWORD}" "scope" $o.scopes "issuer-uri" $o.issuer "user-name-attribute" $o.usernameClaim
  "redirect-uri" (printf "%s://%s/login/oauth2/code/%s" (ternary "https" "http" $v.exposure.tls.enabled) $v.exposure.host $o.name) "authorization-grant-type" "authorization_code" "custom-params" (dict "type" "oauth" "roles-field" $o.groupsClaim)))) -}}
{{- end -}}
{{- if eq $a.type "ldap" -}}
{{- $o := $a.ldap -}}
{{- $_ := set $s "spring" (dict "ldap" (dict "urls" (printf "%s://%s:%d" (ternary "ldaps" "ldap" (eq $o.security "ssl")) $o.host (int $o.port)) "admin-user" $o.bindDn "admin-password" "${SIGNIN_PASSWORD}" "user-filter-search-base" $o.userBase "user-filter-search-filter" $o.userFilter "group-filter-search-base" $o.groupBase "group-filter-search-filter" $o.groupFilter)) -}}
{{- end -}}
{{- if ne $a.type "local" -}}
{{- $g := get $a $a.type -}}{{- $roles := list -}}{{- $kind := ternary (dict "provider" "oauth" "type" "role") (dict "provider" "ldap" "type" "group") (eq $a.type "oidc") -}}
{{- range $n, $groups := dict "admin" $g.adminGroups "read" $g.readGroups -}}
{{- if $groups -}}
{{- $subjects := list -}}{{- range $groups -}}{{- $subjects = append $subjects (merge (dict "value" .) $kind) -}}{{- end -}}
{{- $roles = append $roles (dict "name" $n "clusters" $names "subjects" $subjects "permissions" (include "kui.rights" $n | fromYamlArray)) -}}
{{- end -}}
{{- end -}}
{{- $r := dict "roles" (concat $roles $a.roles) -}}
{{- if ne $a.authenticated "none" -}}{{- $_ := set $r "default-role" (dict "permissions" (include "kui.rights" $a.authenticated | fromYamlArray)) -}}{{- end -}}
{{- $_ := set $s "rbac" $r -}}
{{- end -}}
{{- toYaml (mergeOverwrite $s (deepCopy $v.ui.config)) -}}
{{- end -}}

{{- define "kui.pod" -}}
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
