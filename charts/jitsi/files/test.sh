#!/bin/bash
# helm test: the pages answer, the four parts are well and know each other. Bash alone: the image has neither curl nor grep.
bad=0
check() { if [ "$2" = "$3" ]; then echo "ok     $1"; else echo "FAILED $1 (got: ${2:0:200})"; bad=1; fi; }
ask() { # URL [headers] [HTTP version]: sends the request; the answer waits on descriptor 3
  local u=${1#http://} h port; h=${u%%/*}; port=${h##*:}; [ "$port" != "$h" ] || port=80
  { exec 3<>"/dev/tcp/${h%:*}/$port"; } 2>/dev/null && printf 'GET /%s HTTP/%s\r\nHost: %s\r\n%s\r\n' "${u#*/}" "${3:-1.0}" "$h" "${2:-}" >&3
}
code() { local c=; ask "$@" && IFS=' ' read -r -t 20 _ c _ <&3; echo "${c:-no answer}"; }
body() { ask "$1" && timeout 20 cat <&3; }
has_config() { local l; while IFS= read -r l; do [[ $l == 'var config = {'* ]] && { echo yes; return; }; done < <(body "$WEB/config.js"); echo no; }
bridges() { # the smaller of the two numbers Jicofo reports: known bridges and working bridges
  local t n=; t=$(body "$FOCUS/stats"); while [[ $t =~ \"(operational_)?bridge_count\":\ *([0-9]+) ]]; do
    [ -n "$n" ] && [ "$n" -le "${BASH_REMATCH[2]}" ] || n=${BASH_REMATCH[2]}; t=${t#*"${BASH_REMATCH[0]}"}; done; echo "${n:-no answer}"; }
check "meeting page" "$(code "$WEB/helm-test")" 200
check "config.js" "$(has_config)" yes
check "client program" "$(code "$WEB/libs/app.bundle.min.js")" 200
check "XMPP over HTTP" "$(code "$WEB/http-bind")" 200
check "XMPP over websocket" "$(code "$WEB/xmpp-websocket" $'Connection: Upgrade\r\nUpgrade: websocket\r\nSec-WebSocket-Version: 13\r\nSec-WebSocket-Key: aGVsbSB0ZXN0IG9mIGpzaQ==\r\nSec-WebSocket-Protocol: xmpp\r\n' 1.1)" 101
check "Jicofo" "$(code "$FOCUS/about/health")" 200
check "Jicofo sees $BRIDGES bridge(s)" "$(bridges)" "$BRIDGES"
for ((i = 0; i < BRIDGES; i++)); do check "bridge $i" "$(code "http://$FULL-bridge-$i:8080/about/health")" 200; done
exit $bad
