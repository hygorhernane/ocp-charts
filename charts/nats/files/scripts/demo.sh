#!/bin/bash
# A small shop: a stream with orders, one reader that has work left, a key-value bucket with prices, and a file.
set -euo pipefail; . /scripts/lib.sh; u=$FIRST_USER
wait_ready "$u"
if as "$u" stream info DEMO_ORDERS --json >/dev/null 2>&1 && as "$u" kv get demo_prices espresso --raw >/dev/null 2>&1; then echo "demo: already there"; exit; fi
as "$u" stream add DEMO_ORDERS --subjects 'demo.orders.>' --replicas "$REPLICAS" --defaults >/dev/null 2>&1 || as "$u" stream purge DEMO_ORDERS --force >/dev/null
i=0
for city in lisbon porto brasilia berlin; do for product in espresso filter grinder; do
  i=$((i + 1)); as "$u" pub "demo.orders.$city" "{\"product\":\"$product\",\"city\":\"$city\",\"number\":$i{{Count}}}" --count 25 >/dev/null 2>&1
done; done
as "$u" consumer add DEMO_ORDERS invoices --pull --deliver all --ack explicit --defaults >/dev/null
as "$u" consumer next DEMO_ORDERS invoices --count 100 --ack >/dev/null 2>&1
as "$u" kv add demo_prices --replicas "$REPLICAS" --history 5 >/dev/null
for p in espresso=9.50 filter=8.20 grinder=49.00 espresso=9.90; do as "$u" kv put demo_prices "${p%=*}" "${p#*=}" >/dev/null; done
as "$u" object add demo_files --replicas "$REPLICAS" >/dev/null
printf 'Coffee tastes best in the first six weeks after roasting.\n' > /tmp/leaflet.txt; as "$u" object put demo_files /tmp/leaflet.txt --name leaflet.txt --no-progress --force >/dev/null
echo "demo: $(as "$u" stream info DEMO_ORDERS --json | grep -m1 -oE '"messages": *[0-9]+' | grep -oE '[0-9]+') orders loaded"
