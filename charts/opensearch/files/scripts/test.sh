#!/bin/bash
# helm test: is OpenSearch closed to strangers, encrypted and complete, and does it keep and find a document?
set -uo pipefail
bad=0; say() { [ "$1" = 0 ] && echo "ok $2" || { echo "FAILED $2"; bad=1; }; }
url=https://$SERVICE.$NAMESPACE.svc:$PORT
as() { local p; p=$(<"/secrets/$1-password"); p=${p//\\/\\\\}; p=${p//\"/\\\"}; curl -s -m 30 --cacert "$HTTP_CA" -H 'Content-Type: application/json' -K <(echo "user = \"$1:$p\"") "${@:2}"; }
code() { "$@" -o /dev/null -w '%{http_code}'; }
c=$(curl -s -m 20 --cacert "$HTTP_CA" -o /dev/null -w '%{http_code}' $url/); [ "$c" = 401 ]; say $? "closed to strangers ($c), and the certificate is right"
c=$(curl -s -m 20 --cacert "$HTTP_CA" -u admin:admin -o /dev/null -w '%{http_code}' $url/); [ "$c" = 401 ]; say $? "the well-known example password is refused ($c)"
c=$(curl -s -m 20 -o /dev/null -w '%{http_code}' "http://$SERVICE:$PORT/"); [ "$c" = 000 ]; say $? "no answer without encryption"
h=$(as admin "$url/_cluster/health?wait_for_status=yellow&timeout=25s"); [ "$(jq -r .number_of_nodes <<< "$h")" = "$REPLICAS" ] && [ "$(jq -r .status <<< "$h")" != red ]; say $? "servers: $(jq -r '"\(.number_of_nodes), \(.status)"' <<< "$h") (expected $REPLICAS)"
i=chart-test-$RANDOM; c=$(code as admin -X PUT -d '{"title":"Dom Casmurro"}' "$url/$i/_doc/1?refresh=true"); f=$(as admin "$url/$i/_search?q=casmurro" | jq -r '.hits.hits[0]._source.title'); [ "$f" = "Dom Casmurro" ]; say $? "a document is stored ($c) and found"
c=$(code as monitor "$url/$i/_search"); n=$(as monitor "$url/_prometheus/metrics" | grep -c '^opensearch_'); [ "$c" = 403 ] && [ "$n" -gt 100 ]; say $? "the monitoring user reads $n metrics, but no data ($c)"
c=$(code as admin -X DELETE "$url/$i"); [ "$c" = 200 ]; say $? "the test data is gone again"
if [ "$DASHBOARDS" = true ]; then
  d=http://$SERVICE-dashboards:5601
  c=$(curl -s -m 20 -o /dev/null -w '%{http_code}' "$d/api/saved_objects/_find?type=dashboard"); [ "$c" = 401 ]; say $? "Dashboards is closed to strangers ($c)"
  s=$(as admin $d/api/status | jq -r .status.overall.state); [ "$s" = green ]; say $? "Dashboards works and the administrator gets in ($s)"
fi
if [ "$DEMO" = true ]; then
  n=$(as admin "$url/opensearch_dashboards_sample_data_ecommerce/_count" | jq -r .count); b=$(as admin -H 'securitytenant: global' "$d/api/saved_objects/_find?type=dashboard" | jq -r '[.saved_objects[].attributes.title] | join(", ")'); [ "${n:-0}" -gt 1000 ] && [ -n "$b" ]; say $? "example data: $n orders; dashboards: $b"
fi
if [ "$BACKUP" = true ]; then n=$(as admin -X POST "$url/_snapshot/backup/_verify" | jq '.nodes | length'); [ "${n:-0}" = "$REPLICAS" ]; say $? "all servers can write to the bucket for backups ($n)"; fi
exit $bad
