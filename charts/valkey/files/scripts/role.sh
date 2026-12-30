#!/bin/sh
# Labels this pod primary or replica, so that the Service always leads to the primary, and notes the primary for a full restart.
. /scripts/lib.sh
trap 'exit 0' TERM INT
api="https://kubernetes.default.svc/api/v1/namespaces/$NAMESPACE/pods/$POD_NAME"
label() {
  curl -fsS -m 5 -o /dev/null --cacert /var/run/api/ca.crt -H @- -X PATCH -H 'Content-Type: application/merge-patch+json' \
    -d "{\"metadata\":{\"labels\":{\"valkey-role\":\"$1\"}}}" "$api" <<H
Authorization: Bearer $(cat /var/run/api/token)
H
}
now=; noted=; led=
while :; do
  s=$(T=2 primary_of 127.0.0.1 || true); host=${s#* }
  if [ -n "$s" ]; then
    [ "$s" = "$noted" ] || { echo "$s" > $ST.new && mv $ST.new $ST && noted=$s; }
    # Primary only when both Sentinel and Valkey say so: never two pods behind the Service.
    role=replica; case "$(T=2 info 127.0.0.1 2>/dev/null || true)" in *role:master*) master=1;; *) master=;; esac
    [ "$host" = "$SELF" ] && { led=1; [ -n "$master" ] && role=primary; }
    # This pod led, was silent for too long and was replaced. Sentinel tells it after some 10 seconds; until then it would
    # go on taking writes from apps that are still connected, and those would be lost. So it steps back at once.
    if [ "$host" != "$SELF" ] && [ -n "$led" ]; then led=
      [ -z "$master" ] || { cli -h 127.0.0.1 REPLICAOF "$host" 6379 >/dev/null && say "replaced by ${host%%.*}: this pod follows it now"; }
    fi
    [ "$role" = "$now" ] || { label $role && { now=$role; say "this pod is now the $role"; }; } || say "could not set the label, trying again"
  fi
  sleep .5 & wait $!
done
