#!/bin/bash
# Is this server ready? The first time it waits until all copies of the data are back, so that an update goes on with the
# next server only then. Later it only asks whether the server is part of the cluster.
p=$(</secrets/monitor-password); p=${p//\\/\\\\}; p=${p//\"/\\\"}
ask() { curl -s -m 8 --cacert "$HTTP_CA" --connect-to ::localhost:9200 -K - "https://$SERVICE.$NAMESPACE.svc:9200$1" <<< "user = \"monitor:$p\""; }   # not in the list of processes
if [ ! -e /tmp/was-ready ]; then
  h=$(ask '/_cluster/health?timeout=1s') || exit 1
  read -r status moving <<< "$(jq -r '"\(.status) \(.initializing_shards + .relocating_shards)"' <<< "$h" 2>/dev/null)"
  case "$status" in
    green) ;;
    # One server has no place for copies. And after ten minutes, copies that find no place must not block an update.
    yellow) [ "$moving" = 0 ] && { [ "$REPLICAS" = 1 ] || [ "$(ps -o etimes= -p 1)" -gt 600 ]; } || { echo "copies are still made"; exit 1; } ;;
    *) echo "not ready: ${h:0:200}"; exit 1 ;;
  esac
  touch /tmp/was-ready
fi
ask '/_cluster/health?local=true' | jq -e .discovered_cluster_manager >/dev/null
