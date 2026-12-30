#!/bin/bash
# A few entries as programs make them: settings that all servers of an app read, and the queue in which they elect their leader.
set -uo pipefail
zk() { bash /scripts/zk.sh "$@" 2>&1; }
# An entry that is there already is fine: the job runs again after an update.
make() { local out; out=$(zk create "$@"); case $out in *Created*|*"already exists"*) echo "${out##*$'\n'}";; *) echo "$out" | tail -3; exit 1;; esac; }
make /demo "Example data"
while read -r path text; do make "$path" "$text"; done <<'X'
/demo/settings {"language": "en", "pageSize": 20}
/demo/servers known servers of the app
/demo/servers/app-1 10.0.0.11:8983
/demo/servers/app-2 10.0.0.12:8983
/demo/leader who does the work that only one may do
X
zk ls -R /demo | grep "^/"
