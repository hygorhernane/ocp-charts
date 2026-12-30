#!/bin/bash
# helm test: the doors that must be closed, then messages, storage and the number of servers.
set -uo pipefail; . /scripts/lib.sh; u=$FIRST_USER; bad=0
ok() { echo "ok      $*"; }; no() { echo "FAILED  $*"; bad=1; }
# "nats rtt" says "failed" in its text only, and still ends well.
signs_in() { said=$(as "$u" rtt 2>&1) && ! grep -qi failed <<<"$said"; }
wait_ready_any() { for _ in $(seq 40); do as sys server list 1 >/dev/null 2>&1 && return; sleep 2; done; }
wait_ready_any
nats pub chart.test x >/dev/null 2>&1 && no "without a password: let in" || ok "without a password: refused"
NATS_USER=$u NATS_PASSWORD=wrong nats pub chart.test x >/dev/null 2>&1 && no "wrong password: let in" || ok "wrong password: refused"
signs_in && ok "user $u signs in" || no "user $u cannot sign in: ${said##*$'\n'}"
as "$u" --timeout 3s server list 1 >/dev/null 2>&1 && no "user $u sees the server's own account" || ok "user $u cannot see the server's own account"
n=$(as sys server list "$REPLICAS" --json 2>/dev/null | grep -cE '"server_name"|"name": "'"${SERVER%%.*}"'-[0-9]+"'); [ "$n" -ge "$REPLICAS" ] && ok "$REPLICAS server(s) answer" || no "$n of $REPLICAS servers answer"
if [ "$NETWORK_POLICY" = true ]; then timeout 3 bash -c "exec 3<>/dev/tcp/$FIRST_SERVER/8222" 2>/dev/null && no "the monitoring page is open" || ok "the monitoring page is closed"; fi
if [ "$TLS" = true ]; then (export NATS_CA=; signs_in) && no "a certificate of an unknown authority is accepted" || ok "without the authority: refused"; fi
if [ "$WEBSOCKET" = true ]; then (export NATS_URL=ws://$SERVER:8080; unset NATS_CA NATS_CERT NATS_KEY; signs_in) && ok "web socket" || no "web socket"; fi
if [ "$RESTRICTED" = true ]; then echo "--      user $u has restricted rights: messages not tried"
else
  as "$u" reply chart.test.echo 'heard {{Request}}' --count 1 >/dev/null 2>&1 & sleep 2
  as "$u" request chart.test.echo hello --timeout 5s --raw 2>/dev/null | grep -q "heard hello" && ok "question and answer" || no "question and answer"
  if [ "$JETSTREAM" = true ]; then
    s=CHART_TEST_$RANDOM
    # Making a stream writes files on every server: a slow disk gets three tries.
    begin=$SECONDS made=
    for _ in 1 2 3; do said=$(as "$u" stream add $s --subjects "chart.$s" --replicas "$REPLICAS" --max-age 10m --defaults 2>&1) && { made=1; break; }; sleep 3; done
    [ "$made" ] && ok "a stream with $REPLICAS copies, made in $((SECONDS - begin)) s" || no "stream: ${said##*$'\n'}"
    as "$u" pub "chart.$s" "stored {{Count}}" --count 5 --jetstream >/dev/null 2>&1
    as "$u" stream get $s 5 2>/dev/null | grep -q "stored 5" && ok "five messages stored and read" || no "stored messages"
    as "$u" stream rm $s --force >/dev/null 2>&1
  fi
fi
exit $bad
