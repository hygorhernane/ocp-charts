#!/bin/sh
# demo.enabled: a small online shop, one example per kind of data. All keys start with "demo:" and are written once.
. /scripts/lib.sh
n=0; until [ "$(cli -h "$SERVICE" PING 2>/dev/null)" = PONG ]; do sleep 2; n=$((n+1)); [ $n -lt 150 ] || { say "Valkey does not answer"; exit 1; }; done
[ "$(cli -h "$SERVICE" SET demo:loaded "$(date -u +%FT%TZ)" NX)" = OK ] || { say "the demo data is already there"; exit 0; }
cli -h "$SERVICE" <<'D' >/dev/null
HSET demo:product:1 name "Coffee beans 1 kg" price 18.90 stock 120
HSET demo:product:2 name "Espresso cup" price 7.50 stock 340
HSET demo:product:3 name "Milk frother" price 32.00 stock 45
ZADD demo:bestsellers 310 "Coffee beans 1 kg" 185 "Espresso cup" 74 "Milk frother"
RPUSH demo:mail-queue "order 1001: confirmation" "order 1002: confirmation" "order 1001: shipped"
XADD demo:orders * order 1001 product 1 quantity 2
XADD demo:orders * order 1002 product 3 quantity 1
GEOADD demo:stores -47.8825 -15.7942 Brasilia -46.6333 -23.5505 "Sao Paulo" -9.1393 38.7223 Lisbon
PFADD demo:visitors:today ana bruno carla davi ana
SET demo:session:ana "cart=2" EX 86400
D
say "demo data written: $(cli -h "$SERVICE" --scan --pattern 'demo:*' | grep -c .) keys"
