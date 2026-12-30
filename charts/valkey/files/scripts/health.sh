#!/bin/sh
# sentinel: Sentinel answers. live: the server answers (also while it loads its data). ready: it can be used; a replica must have its primary's data.
. /scripts/lib.sh
[ "$1" = sentinel ] && { [ "$(sentinel 127.0.0.1 PING)" = PONG ]; exit; }
r=$(cli -h 127.0.0.1 PING 2>&1) || true
case "$r" in PONG) ;; *LOADING*|*MASTERDOWN*|*BUSY*) [ "$1" = live ] && exit 0; echo "$r"; exit 1;; *) echo "$r"; exit 1;; esac
[ "$1" = ready ] && [ "$HA" = true ] || exit 0
i=$(info 127.0.0.1)
echo "$i" | grep -q '^role:master' && exit 0
echo "$i" | grep -q '^master_link_status:up' || { echo "no copy of the primary's data yet"; exit 1; }
