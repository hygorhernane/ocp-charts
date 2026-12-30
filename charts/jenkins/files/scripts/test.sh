#!/usr/bin/bash
# helm test: is Jenkins closed to strangers, does the administrator get in, and does a build really run in a pod?
set -uo pipefail
B=http://$SERVICE:$PORT; bad=0; ok() { echo "ok $*"; }; no() { echo "FAILED $*"; bad=1; }
code() { curl -s -m 20 -o /tmp/body -w '%{http_code}' "$@"; }
[ "$(code "$B/login")" = 200 ] && ok "sign-in page" || no "sign-in page"
c=$(code "$B/api/json"); [ "$c" = 403 ] && ok "closed to strangers" || no "strangers get $c, not 403"
grep -q signup /tmp/body && no "anybody can make an account" || ok "no open sign-up"
if [ "$METRICS" = true ]; then
  c=$(code "$B/prometheus/"); [ "$c" = 403 ] || [ "$c" = 401 ] && ok "metrics closed to strangers" || no "metrics without a password: $c"
  for _ in $(seq 24); do c=$(code -u "metrics:$(cat /secrets/metrics-password)" "$B/prometheus/"); grep -q '^default_jenkins_up' /tmp/body && break; sleep 5; done
  grep -q '^default_jenkins_up' /tmp/body && ok "metrics: $(grep -vc '^#' /tmp/body) values" || no "metrics with the password: $c"
  c=$(code -u "metrics:$(cat /secrets/metrics-password)" "$B/manage/"); [ "$c" = 403 ] && ok "the metrics user can do nothing else" || no "the metrics user opens /manage: $c"
fi
if [ -r /secrets/admin-password ]; then
  a=(-u "$ADMIN:$(cat /secrets/admin-password)" -c /tmp/c -b /tmp/c)
  c=$(code "${a[@]}" "$B/crumbIssuer/api/json"); [ "$c" = 200 ] && ok "administrator signs in" || no "administrator: $c"
  h="$(jq -r '.crumbRequestField+": "+.crumb' /tmp/body)"; j=chart-test-$RANDOM
  [ "$(code "${a[@]}" "$B/computer/(built-in)/api/json?tree=numExecutors")" = 200 ] && [ "$(jq .numExecutors /tmp/body)" = 0 ] && ok "no builds in Jenkins' own pod" || no "Jenkins' own pod takes builds: $(head -c 200 /tmp/body)"
  if [ "$AGENTS" = true ]; then
    s="pipeline { agent any; stages { stage('t') { steps { sh 'echo agent-uid=\$(id -u); touch x; test ! -e /var/run/secrets/kubernetes.io &amp;&amp; echo no-token' } } } }"
    printf '<flow-definition plugin="workflow-job"><definition class="org.jenkinsci.plugins.workflow.cps.CpsFlowDefinition" plugin="workflow-cps"><script>%s</script><sandbox>true</sandbox></definition></flow-definition>' "$s" > /tmp/job.xml
    c=$(code "${a[@]}" -H "$h" -H 'Content-Type: application/xml' --data-binary @/tmp/job.xml "$B/createItem?name=$j"); [ "$c" = 200 ] || { no "create a job: $c"; exit 1; }
    code "${a[@]}" -H "$h" -X POST "$B/job/$j/build" >/dev/null; r=null
    for _ in $(seq 60); do sleep 3; code "${a[@]}" "$B/job/$j/1/api/json?tree=result" >/dev/null; r=$(jq -r .result /tmp/body 2>/dev/null); [ -n "$r" ] && [ "$r" != null ] && break; done
    code "${a[@]}" "$B/job/$j/1/consoleText" >/dev/null; u=$(sed -n 's/^agent-uid=//p' /tmp/body)
    [ "$r" = SUCCESS ] && [ "${u:-0}" != 0 ] && grep -q '^no-token' /tmp/body && ok "a build ran in a pod of its own, user $u, without cluster rights" || { no "build: $r"; tail -30 /tmp/body; }
    code "${a[@]}" -H "$h" -X POST "$B/job/$j/doDelete" >/dev/null
  fi
fi
exit $bad
