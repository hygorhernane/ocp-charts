#!/bin/bash
# helm test: the pages answer, the four parts are well and know each other.
bad=0
check() { if [ "$2" = "$3" ]; then echo "ok     $1"; else echo "FAILED $1 (got: ${2:0:200})"; bad=1; fi; }
code() { curl -s -m 20 -o /dev/null -w '%{http_code}' "$1"; }
check "meeting page" "$(code "$WEB/helm-test")" 200
check "config.js" "$(curl -s -m 20 "$WEB/config.js" | grep -c '^var config = {')" 1
check "client program" "$(code "$WEB/libs/app.bundle.min.js")" 200
check "XMPP over HTTP" "$(code "$WEB/http-bind")" 200
check "XMPP over websocket" "$(curl -s -m 5 -o /dev/null -w '%{http_code}' -H 'Connection: Upgrade' -H 'Upgrade: websocket' -H 'Sec-WebSocket-Version: 13' -H 'Sec-WebSocket-Key: aGVsbSB0ZXN0IG9mIGpzaQ==' -H 'Sec-WebSocket-Protocol: xmpp' --http1.1 "$WEB/xmpp-websocket")" 101
check "Jicofo" "$(code "$FOCUS/about/health")" 200
check "Jicofo sees $BRIDGES bridge(s)" "$(curl -s -m 20 "$FOCUS/stats" | grep -oE '"(operational_)?bridge_count": *[0-9]+' | grep -oE '[0-9]+$' | sort -n | head -1)" "$BRIDGES"
for ((i = 0; i < BRIDGES; i++)); do check "bridge $i" "$(code "http://$FULL-bridge-$i:8080/about/health")" 200; done
exit $bad
