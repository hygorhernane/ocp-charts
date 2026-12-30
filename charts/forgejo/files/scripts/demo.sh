#!/bin/bash
# Example content: an organization, a repository with files, labels, issues, a milestone and a proposed change. Runs once.
set -euo pipefail
. /scripts/http.sh
AUTH="Basic $(b64 "$ADMIN_USER:$(</secrets/admin-password)")"
for i in $(seq 100); do api GET /api/healthz 2>/dev/null || true; [ "$code" != 200 ] || break; [ "$i" -lt 100 ] || { echo "chart: Forgejo does not answer"; exit 1; }; sleep 3; done
do_() { api "$@"; case $code in 2*) ;; *) echo "chart: $1 $2 refused ($code): ${body:0:300}"; exit 1;; esac; }
r=/api/v1/repos/example/web-shop
api GET $r/pulls/3; [ "$code" != 200 ] || { echo "chart: the example is there already"; exit 0; }
api GET /api/v1/orgs/example; [ "$code" = 200 ] || do_ POST /api/v1/orgs '{"username":"example","full_name":"Example Company","description":"Made by the demo of the chart","visibility":"private"}'
api GET $r; [ "$code" = 200 ] && do_ DELETE $r        # a first try that broke off
do_ POST /api/v1/orgs/example/repos '{"name":"web-shop","description":"A small web shop, as an example","private":true,"auto_init":false,"default_branch":"main"}'
files=; for f in /demo/main__*; do n=${f#/demo/main__}; files+="{\"operation\":\"create\",\"path\":\"${n//__//}\",\"content\":\"$(base64 -w0 "$f")\"},"; done
do_ POST $r/contents "{\"branch\":\"main\",\"message\":\"First version of the shop\",\"files\":[${files%,}]}"
for l in '"name":"bug","color":"#d73a4a"' '"name":"idea","color":"#0e8a16"'; do do_ POST $r/labels "{$l}"; case $l in *bug*) bug=$(field id);; *) idea=$(field id);; esac; done
do_ POST $r/milestones '{"title":"1.0","description":"Ready for the first customers"}'; m=$(field id)
do_ POST $r/issues "{\"title\":\"Prices are shown without cents\",\"body\":\"12.50 appears as 12.5 in the basket.\\n\\n- [x] found in \`shop.py\`\\n- [ ] corrected\",\"labels\":[$bug],\"milestone\":$m,\"assignees\":[\"$ADMIN_USER\"]}"
do_ POST $r/issues "{\"title\":\"Show the delivery date\",\"body\":\"Customers ask for it on the phone.\",\"labels\":[$idea],\"milestone\":$m}"
do_ GET "$r/contents/shop.py?ref=main"; sha=$(sed -nE 's/.*"sha":"([0-9a-f]{40,64})","last_commit_sha".*/\1/p' <<< "$body"); [ -n "$sha" ] || sha=$(field sha)
do_ POST $r/contents "{\"branch\":\"main\",\"new_branch\":\"cents\",\"message\":\"Show prices with two digits\",\"files\":[{\"operation\":\"update\",\"path\":\"shop.py\",\"sha\":\"$sha\",\"content\":\"$(base64 -w0 /demo/cents__shop.py)\"}]}"
do_ POST $r/pulls '{"base":"main","head":"cents","title":"Show prices with two digits","body":"Corrects #1. Please have a look at the test."}'
do_ POST $r/issues/3/comments '{"body":"Looks good to me. One question: do we need this in the invoice too?"}'
echo "chart: example ready: example/web-shop"
