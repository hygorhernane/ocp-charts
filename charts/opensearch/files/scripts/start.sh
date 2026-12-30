#!/bin/bash
# Starts OpenSearch with what prepare.sh made. The settings stay in memory, because there are private keys among them.
set -euo pipefail
mkdir -p /tmp/opensearch-logs
export OPENSEARCH_PATH_CONF=/config OPENSEARCH_JAVA_OPTS="-Dopensearch.cgroups.hierarchy.override=/ $OPENSEARCH_JAVA_OPTS"
exec /usr/share/opensearch/bin/opensearch
