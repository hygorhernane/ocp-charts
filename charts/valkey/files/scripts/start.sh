#!/bin/sh
# Writes this pod's configuration and starts Valkey (argument: valkey) or Sentinel (argument: sentinel).
. /scripts/lib.sh
umask 077
q() { printf '%s' "$1" | sed 's/[\\"]/\\&/g'; }   # inside "..." of a configuration file
if [ "$1" = valkey ]; then
  if [ "$HA" = true ]; then
    # Who is the primary? The other pods' Sentinels know; the newest answer counts. If none answers, everything was
    # stopped: then what this pod wrote down last. On the very first start: pod 0.
    best=$(for p in $(peers); do T=2 primary_of "$p"; done | sort -rn | head -1)
    [ -n "$best" ] && from="the other pods" || { best=$(cat $ST 2>/dev/null || true); from="this pod's own notes"; }
    [ -n "$best" ] || { best="0 $SET-0.$HEADLESS"; from="the first start"; }
    host=${best#* }; say "primary: ${host%%.*} (from $from)"
    echo "$best" > /run/valkey/primary
  fi
  {
    cat /config/valkey.conf
    echo "requirepass \"$(q "$PW")\""
    if [ "$HA" = true ]; then
      echo "primaryauth \"$(q "$PW")\""
      echo "replica-announce-ip $SELF"
      [ "$host" = "$SELF" ] || echo "replicaof $host 6379"
    fi
  } > /run/valkey/valkey.conf
  exec valkey-server /run/valkey/valkey.conf
fi
# Sentinel waits for the decision above, so both start with the same primary.
n=0; until [ -s /run/valkey/primary ]; do sleep 1; n=$((n+1)); [ $n -lt 120 ] || { say "Valkey did not decide on a primary"; exit 1; }; done
read -r epoch host < /run/valkey/primary
{
  cat /config/sentinel.conf
  echo "requirepass \"$(q "$PW")\""
  echo "sentinel announce-ip $SELF"
  # Always the same name for the same pod: otherwise a restarted Sentinel counts as an additional one.
  echo "sentinel myid $(printf '%s' "$SELF" | sha1sum | cut -c1-40)"
  echo "sentinel monitor primary $host 6379 $((REPLICAS / 2 + 1))"
  echo "sentinel auth-pass primary \"$(q "$PW")\""
  echo "sentinel sentinel-pass \"$(q "$PW")\""
  echo "sentinel down-after-milliseconds primary $((DOWN_AFTER * 1000))"
  echo "sentinel failover-timeout primary $((FAILOVER_TIMEOUT * 1000))"
  echo "sentinel parallel-syncs primary 1"
  echo "sentinel config-epoch primary $epoch"
  echo "sentinel leader-epoch primary $epoch"
  # Name the replicas too: if the primary never comes back after a full stop, nobody else could tell who they are.
  i=0; while [ $i -lt "$REPLICAS" ]; do p="$SET-$i.$HEADLESS"; [ "$p" = "$host" ] || echo "sentinel known-replica primary $p 6379"; i=$((i+1)); done
  echo "sentinel current-epoch $epoch"
} > /run/valkey/sentinel.conf
exec valkey-sentinel /run/valkey/sentinel.conf
