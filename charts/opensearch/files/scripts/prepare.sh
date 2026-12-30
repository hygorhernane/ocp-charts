#!/bin/bash
# Before every start of a server: its settings, its own certificate, and the decision whether it may found a new cluster.
set -euo pipefail
umask 0027
home=/usr/share/opensearch out=/config data=/usr/share/opensearch/data
cp -rL $home/config/. $out/
cp /settings/log4j2.properties $out/
cp /settings/opensearch.yml $out/opensearch.yml; echo >> $out/opensearch.yml
cp /settings/security-config.yml $out/opensearch-security/config.yml
# The image's example users (admin/admin and others) never get in: the setup Job makes the real ones.
printf '_meta:\n  type: internalusers\n  config_version: 2\n' > $out/opensearch-security/internal_users.yml

mkdir -p $out/certs; cp /ca/ca.crt $out/certs/
bash /scripts/certificate.sh $out/certs/node "$HOSTNAME" node "$HOSTNAME" "$HOSTNAME.$NODES" "$NODES" "$NODES.$NAMESPACE.svc" \
  "$SERVICE" "$SERVICE.$NAMESPACE" "$SERVICE.$NAMESPACE.svc" "$SERVICE.$NAMESPACE.svc.cluster.local" localhost 127.0.0.1 ${API_HOST:-}
if [ -d /http-cert ]; then cp /http-cert/tls.crt $out/certs/http.crt; cp /http-cert/tls.key $out/certs/http.key
else cp $out/certs/node.crt $out/certs/http.crt; cp $out/certs/node.key $out/certs/http.key; fi
[ ! -d /company-ca ] || cat /etc/pki/ca-trust/extracted/pem/tls-ca-bundle.pem $(find -L /company-ca -type f \( -name '*.crt' -o -name '*.pem' \) -not -path '*/..*') > $out/certs/company.crt

# Memory-mapped files are faster, but need a kernel setting of the node. Use them where it is there.
[ "$(cat /proc/sys/vm/max_map_count)" -ge 262144 ] && mmap=true || mmap=false
grep -q '^node.store.allow_mmap:' $out/opensearch.yml || echo "node.store.allow_mmap: $mmap" >> $out/opensearch.yml

# Only the first server may found a cluster, only with an empty disk, and only when no other server knows one already.
# So a server that lost its disk joins the others again, instead of starting a second, empty cluster.
if [ "${HOSTNAME##*-}" = 0 ] && [ ! -d $data/nodes ]; then
  found=true
  for i in $(seq 1 $((REPLICAS - 1))); do
    if curl -s -m 5 --cacert "$HTTP_CA" --connect-to "::${HOSTNAME%-*}-$i.$NODES:9200" "https://$SERVICE.$NAMESPACE.svc:9200/_plugins/_security/health?mode=strict" | grep -q '"UP"'; then found=false; echo "chart: ${HOSTNAME%-*}-$i has a cluster already: join it"; fi
  done
  [ $found = false ] || { echo "cluster.initial_cluster_manager_nodes: [\"$HOSTNAME\"]" >> $out/opensearch.yml; echo "chart: empty disk and no other cluster: found one"; }
fi

if [ -d /s3 ]; then
  export OPENSEARCH_PATH_CONF=$out
  cd $home; bin/opensearch-keystore create >/dev/null
  bin/opensearch-keystore add --stdin --force s3.client.default.access_key < /s3/access-key
  bin/opensearch-keystore add --stdin --force s3.client.default.secret_key < /s3/secret-key
fi
echo "chart: ready to start, memory-mapped files $mmap"
