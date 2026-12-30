#!/bin/sh
. /scripts/lib.sh
bad=0; ok() { echo "ok $*"; }; no() { echo "FAILED $*"; bad=1; }
k="chart-test:$$"
[ "$(cli -h "$SERVICE" SET $k hello EX 60)" = OK ] && [ "$(cli -h "$SERVICE" GET $k)" = hello ] && ok "write and read" || no "write and read"
REDISCLI_AUTH= cli -h "$SERVICE" GET $k 2>&1 | grep -q NOAUTH && ok "no password, no access" || no "answers without a password"
[ "$TLS_ENABLED" = true ] && { T=4; TLS= cli -h "$SERVICE" PING 2>/dev/null | grep -q PONG && no "answers without encryption" || ok "only encrypted"; T=3; }
m=$(cli -h "$SERVICE" CONFIG GET maxmemory | tail -1 | tr -d '\r'); [ "${m:-0}" -gt 0 ] && ok "memory limit $((m/1024/1024)) MB" || no "no memory limit"
if [ "$PERSISTENT" = true ]; then cli -h "$SERVICE" INFO persistence | tr -d '\r' | grep -q '^aof_enabled:1' && ok "data is written to disk" || no "nothing is written to disk"; fi
if [ "$HA" = true ]; then
  i=$(info "$SERVICE"); echo "$i" | grep -q '^role:master' && ok "the Service leads to the primary" || no "the Service leads to a replica"
  n=$(echo "$i" | grep -c 'state=online' || true); [ "$n" -eq $((REPLICAS-1)) ] && ok "$n replicas in step" || no "$n replicas in step, expected $((REPLICAS-1))"
  cli -h "$SERVICE" WAIT $((REPLICAS-1)) 2000 >/dev/null
  [ "$(cli -h "$SERVICE-replicas" GET $k)" = hello ] && ok "replicas can be read" || no "replicas cannot be read"
  cli -h "$SERVICE-replicas" SET $k x 2>&1 | grep -q READONLY && ok "replicas refuse writes" || no "replicas accept writes"
  c=$(sentinel "$SERVICE-sentinel" SENTINEL CKQUORUM primary 2>&1); case "$c" in OK*) ok "Sentinel: $c";; *) no "Sentinel: $c";; esac
fi
cli -h "$SERVICE" DEL $k >/dev/null
exit $bad
