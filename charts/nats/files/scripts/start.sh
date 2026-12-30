#!/bin/bash
# Fills in the passwords and the limits, in memory only, and starts the server.
set -euo pipefail
stop() { echo "chart: $*" >&2; exit 1; }

# One server and several servers keep their streams in different ways. NATS would start, say it is healthy and show no streams.
if [ "$PERSISTENT" = true ] && [ "$JETSTREAM" = true ]; then
  form=$([ "$HA" = true ] && echo several || echo single)
  if [ -f /data/.chart-form ]; then
    was=$(</data/.chart-form)
    [ "$was" = "$form" ] || stop "this volume holds the streams of a $was-server installation, and ha.enabled asks for the other form. Nothing was changed. Go back with: helm rollback. To move the streams, see the README."
  else echo "$form" > /data/.chart-form; fi
fi

limit=$(cat /sys/fs/cgroup/memory.max 2>/dev/null || echo max); [ "$limit" = max ] && limit=1073741824
export GOMEMLIMIT=$((limit / 100 * 85))
number() { numfmt --from=auto "${1%B}"; }
if [ -n "$MAX_MEMORY" ]; then memory=$(number "$MAX_MEMORY"); else memory=$((limit / 4)); fi
if [ -n "$MAX_STORAGE" ]; then storage=$(number "$MAX_STORAGE")
else   # the size of the disk, or what was asked for when the disk is shared with others
  disk=$(df -B1 --output=size /data | tail -n 1); asked=$(number "$SIZE"); [ "$disk" -lt "$asked" ] && asked=$disk
  storage=$((asked / 100 * 90))
fi
settings() {   # the settings with passwords and limits filled in
  local config f value
  config=$(</config/nats.json)
  config=${config//@@pod@@/$HOSTNAME}
  for f in /secrets/*; do
    value=$(<"$f"); value=${value//\\/\\\\}; value=${value//\"/\\\"}
    config=${config//"@@${f##*/}@@"/"$value"}
  done
  config=${config//\"@@memory@@\"/$memory}; config=${config//\"@@storage@@\"/$storage}
  if [[ $config =~ @@([^@\"]*)@@ ]]; then echo "chart: the Secret has no key ${BASH_REMATCH[1]}" >&2; return 1; fi
  (umask 077; printf '%s\n' "$config" > /run/nats/new.json) && mv /run/nats/new.json /run/nats/nats.json
}
settings || exit 1

# Changed passwords and renewed certificates are used without a restart. Kubernetes shows them to the pod after a minute or so.
files() { cat /secrets/* $([ -d /tls ] && echo '/tls/*') | sha256sum; }
(seen=$(files)
 while sleep 60; do
   now=$(files); [ "$now" != "$seen" ] || continue
   seen=$now; if settings; then echo "chart: new passwords or a new certificate"; nats-server --signal reload=/run/nats/nats.pid; fi
 done) &
exec nats-server --config /run/nats/nats.json
