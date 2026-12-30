#!/bin/bash
# helm test: do the servers agree, is ZooKeeper closed to strangers? Cleans up behind itself.
set -uo pipefail
zk() { bash /scripts/zk.sh "$@" 2>&1; }
ok() { echo "ok: $1"; }; bad() { echo "WRONG: $1"; echo "$2" | grep -v "^$" | tail -3; [ -n "${n:-}" ] && zk deleteall "$n" >/dev/null; exit 1; }
n="/helm-test-$RANDOM$RANDOM"; text="hello $RANDOM"
out=$(zk create "$n" "$text"); [[ $out == *"Created $n"* ]] && ok "an entry is written" || bad "writing" "$out"
for p in $PODS; do
  out=$(ZK_SERVER="$p:$PORT" zk sync "$n"; ZK_SERVER="$p:$PORT" zk get "$n"); [[ $out == *"$text"* ]] && ok "${p%%.*} has it" || bad "${p%%.*} does not have it" "$out"
done
if [ "$AUTH" = true ]; then
  out=$(ZK_USER='' ZK_TIMEOUT=6000 zk get "$n"); [[ $out == *"$text"* ]] && bad "a stranger can read" "$out" || ok "without an account nobody gets in"
  out=$(ZK_PASSWORD=wrong ZK_TIMEOUT=6000 zk get "$n"); [[ $out == *"$text"* ]] && bad "a wrong password works" "$out" || ok "a wrong password is refused"
elif [ "$VERIFY" = true ]; then
  out=$(ZK_CERT='' ZK_TIMEOUT=6000 zk get "$n"); [[ $out == *"$text"* ]] && bad "a stranger can read" "$out" || ok "without a certificate nobody gets in"
fi
if [ "$PORT" = 2281 ]; then
  for p in $PODS; do (timeout 4 bash -c "exec 3<>/dev/tcp/$p/2181") 2>/dev/null && bad "${p%%.*}: the port without encryption is open" ""; done; ok "the port without encryption is closed"
fi
for p in $PODS; do
  if (timeout 4 bash -c "exec 3<>/dev/tcp/$p/8080") 2>/dev/null; then bad "${p%%.*}: the administration port is open for this pod" ""; fi
done; ok "the administration port is closed for this pod"
out=$(zk deleteall "$n"; zk stat "$n"); [[ $out == *"does not exist"* || $out == *NoNode* ]] && ok "and it is deleted again" || bad "deleting" "$out"
echo "all fine"
