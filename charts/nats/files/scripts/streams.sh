#!/bin/bash
# Makes the streams of the values, or brings them up to date. Each file: user, name, then one option per line.
set -euo pipefail; . /scripts/lib.sh
for f in /streams/*; do
  mapfile -t line < "$f"; user=${line[0]} name=${line[1]}
  wait_ready "$user"
  if as "$user" stream info "$name" --json >/dev/null 2>&1; then as "$user" stream edit "$name" --force "${line[@]:2}" >/dev/null; echo "stream $name: up to date"
  else as "$user" stream add "$name" --defaults "${line[@]:2}" >/dev/null; echo "stream $name: made"; fi
done
