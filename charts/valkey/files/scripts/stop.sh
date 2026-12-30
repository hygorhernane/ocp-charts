#!/bin/sh
# Before this pod stops: if it is the primary, hand over first. In a coordinated handover it stops taking writes, waits
# until the replica has all of them, and only then changes roles: nothing that was accepted is lost.
. /scripts/lib.sh
[ "$HA" = true ] || exit 0
primary() { info 127.0.0.1 2>/dev/null | grep -q '^role:master'; }
primary || exit 0
[ "$(info 127.0.0.1 | grep -c '^slave[0-9].*state=online')" -gt 0 ] || exit 0
for _ in 1 2 3 4; do
  # This pod's own Sentinel is stopping too, so another one leads.
  for p in $(peers); do [ "$(T=2 sentinel "$p" SENTINEL FAILOVER primary COORDINATED 2>/dev/null)" = OK ] && break; done
  for _ in $(seq 25); do sleep .2; primary || { sleep 3; exit 0; }; done   # 3 s: the Service follows, apps connect again
done
exit 0
