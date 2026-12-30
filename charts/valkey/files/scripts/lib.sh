# Shared by every script here. Passwords go through the environment, never through arguments (visible in process lists).
set -eu
PW=$(cat /secrets/password)
export REDISCLI_AUTH="$PW"
SELF="${POD_NAME:-}.${HEADLESS:-}"
ST=/data/chart-primary   # "<epoch> <host>": the last primary this pod knew, for a restart of everything at once
TLS=; [ "${TLS_ENABLED:-false}" = true ] && TLS="--tls --cacert /tls/ca.crt"
say() { echo "$(date +%T) chart: $*"; }
cli() { timeout "${T:-3}" valkey-cli --no-auth-warning $TLS "$@"; }              # cli -h host command...
sentinel() { h=$1; shift; cli -h "$h" -p 26379 "$@"; }                           # sentinel host command...
info() { cli -h "$1" INFO replication | tr -d '\r'; }
# "<epoch> <host>" as one Sentinel sees it; empty when it does not answer.
primary_of() { sentinel "$1" SENTINEL PRIMARY primary 2>/dev/null | tr -d '\r' | awk 'k=="ip"{h=$0} k=="config-epoch"{e=$0} {k=$0} END{if (h!="") print e+0, h}'; }
peers() { i=0; while [ $i -lt "$REPLICAS" ]; do p="$SET-$i.$HEADLESS"; [ "$p" = "$SELF" ] || echo "$p"; i=$((i+1)); done; }
