#!/bin/bash
# After every install and update: users of the chart, sign-in, defaults, backups. It can run again at any time, and it leaves
# alone what people made in OpenSearch themselves. It proves who it is with a certificate, so no password has to exist yet.
set -euo pipefail
bash /scripts/certificate.sh /tmp/admin admin admin
url=https://$SERVICE.$NAMESPACE.svc:9200      # reached through the servers' own names, because they are not ready before this is done
api() { # api <method> <path> [<body>]   prints the answer; ends the Job when OpenSearch refuses
  local a=(-sS -m 60 --cacert "$HTTP_CA" --connect-to "::$NODES:9200" --cert /tmp/admin.crt --key /tmp/admin.key -X "$1" -w '\n%{http_code}' -H 'Content-Type: application/json')
  [ $# -lt 3 ] || a+=(--data-binary @-)
  local r; r=$(printf '%s' "${3:-}" | curl "${a[@]}" "$url$2") || return 1
  [[ ${r##*$'\n'} = 2* ]] || { echo "chart: $1 $2 was refused: ${r:0:600}" >&2; return 1; }
  printf '%s' "${r%$'\n'*}"
}
for i in $(seq 150); do api GET '/_plugins/_security/health?mode=strict' 2>/dev/null | grep -q '"UP"' && break; [ "$i" -lt 150 ] || { echo "OpenSearch did not start in time"; exit 1; }; sleep 4; done

user() { jq -n --arg n "$1" --rawfile p "/secrets/$1-password" --argjson r "$2" --arg d "$3" '{op: "add", path: ("/" + $n), value: {password: ($p | rtrimstr("\n")), backend_roles: $r, description: $d}}'; }
api PATCH /_plugins/_security/api/roles "$(jq -n '[{op: "add", path: "/chart_monitor", value: {description: "Health and metrics, no data", cluster_permissions: ["cluster:monitor/*"], index_permissions: [{index_patterns: ["*"], allowed_actions: ["indices:monitor/*"]}]}}]')" >/dev/null
api PATCH /_plugins/_security/api/internalusers "$( { user admin '["admin"]' 'Administrator, made by the chart'; user monitor '[]' 'Health checks and metrics, made by the chart'; user kibanaserver '[]' 'OpenSearch Dashboards, made by the chart'; } | jq -s .)" >/dev/null
api PATCH /_plugins/_security/api/rolesmapping '[{"op": "add", "path": "/chart_monitor", "value": {"users": ["monitor"]}}]' >/dev/null
echo "chart: users ready"

if [ -s /settings/role-groups.json ]; then
  api PATCH /_plugins/_security/api/rolesmapping "$(cat /settings/role-groups.json)" >/dev/null; echo "chart: groups of the sign-in service have their roles"
fi
# How people sign in. This tool is OpenSearch's own; the API does not take this part.
bash /usr/share/opensearch/plugins/opensearch-security/tools/securityadmin.sh -icl -nhnv -h "$NODES" -cacert "$HTTP_CA" -cert /tmp/admin.crt -key /tmp/admin.key -t config -f /settings/security-config.yml > /tmp/admin.log 2>&1 || { cat /tmp/admin.log; exit 1; }
echo "chart: sign-in settings loaded"

api PUT /_cluster/settings "$(jq -n --argjson n "$((REPLICAS > 1 ? 1 : 0))" '{persistent: {"cluster.default_number_of_replicas": $n}}')" >/dev/null
if [ -n "${S3_BUCKET:-}" ]; then
  api PUT /_snapshot/backup "$(jq -n --arg b "$S3_BUCKET" --arg p "$S3_PREFIX" '{type: "s3", settings: {bucket: $b, base_path: $p, server_side_encryption: false}}')" >/dev/null; echo "chart: backups go to bucket $S3_BUCKET"
  policy=$(cat /settings/backup-policy.json)
  if now=$(api GET /_plugins/_sm/policies/chart-backup 2>/dev/null); then api PUT "/_plugins/_sm/policies/chart-backup?if_seq_no=$(jq ._seq_no <<< "$now")&if_primary_term=$(jq ._primary_term <<< "$now")" "$policy" >/dev/null
  else api POST /_plugins/_sm/policies/chart-backup "$policy" >/dev/null; fi
  echo "chart: automatic backups planned"
fi
n=$(jq length /settings/requests.json); for ((i = 0; i < n; i++)); do
  m=$(jq -r ".[$i].method // \"PUT\"" /settings/requests.json) p=$(jq -r ".[$i].path" /settings/requests.json)
  if api "$m" "$p" "$(jq -c ".[$i].body // {}" /settings/requests.json)" > /dev/null 2>/tmp/answer; then echo "chart: $m $p"
  elif grep -qE 'version_conflict|already_exists' /tmp/answer; then echo "chart: $m $p exists already and stays as it is"
  else cat /tmp/answer; exit 1; fi
done
if [ "${DEMO:-}" = true ]; then
  p=$(</secrets/admin-password); p=${p//\\/\\\\}; p=${p//\"/\\\"}
  for d in ecommerce logs; do
    for i in $(seq 90); do
      c=$(curl -s -m 60 -o /tmp/answer -w '%{http_code}' -K - -X POST -H 'osd-xsrf: true' -H 'securitytenant: global' "http://$SERVICE-dashboards:5601/api/sample_data/$d" <<< "user = \"admin:$p\"") || true
      [ "$c" != 200 ] || break; [ "$i" -lt 90 ] || { echo "chart: the example data was refused ($c)"; cat /tmp/answer; exit 1; }; sleep 4
    done
    echo "chart: example data: $d"
  done
fi
echo "chart: setup done"
