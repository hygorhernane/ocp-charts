# For the demo and the helm test: Trino's command line, with the certificate of this installation.
ask() { trino --server "$SERVER" --truststore-path /ca/ca.crt --user "$TRINO_USER" --password --output-format TSV --progress=false --execute "$1" 2>/tmp/why || { grep -v JAVA_TOOL /tmp/why | head -3 >&2; return 1; }; }
started() { for _ in $(seq 100); do [ "$(ask 'SELECT 1' 2>/dev/null)" = 1 ] && return; sleep 3; done; echo "FAILED: no answer from $SERVER"; ask 'SELECT 1'; exit 1; }
