#!/bin/bash
# A node is ready when it says that it has started. This port has no encryption, so the network policy keeps it inside the pod.
exec 3<>/dev/tcp/127.0.0.1/8080 || exit 1
printf 'GET /v1/info HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\n\r\n' >&3
case $(timeout 4 cat <&3) in *'"starting":false'*) ;; *) exit 1 ;; esac
