#!/bin/bash
# Before a worker goes: no new work, and Trino ends by itself when the parts of queries that it has are done.
exec 3<>/dev/tcp/127.0.0.1/8080 || exit 0
key=$(printf 'trino-stop:%s' "$(</accounts/trino-stop)" | base64 -w0)
printf 'PUT /v1/info/state HTTP/1.1\r\nHost: localhost\r\nX-Forwarded-Proto: https\r\nAuthorization: Basic %s\r\nContent-Type: application/json\r\nContent-Length: 15\r\nConnection: close\r\n\r\n"SHUTTING_DOWN"' "$key" >&3
read -r -t 20 _ code _ <&3
[ "$code" = 200 ] || { echo "chart: FAILED: Trino refused to finish its work: $code" >/proc/1/fd/1; exit 0; }
echo "chart: this worker finishes its work and goes" >/proc/1/fd/1
while sleep 1; do :; done      # until Trino has ended, and this container with it
