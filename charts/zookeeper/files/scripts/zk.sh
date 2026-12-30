#!/bin/bash
# ZooKeeper's command line. In a server pod: kubectl exec -it <pod> -- bash /scripts/zk.sh ls /      (as the administrator)
# ZK_SERVER, ZK_USER, ZK_PASSWORD, ZK_CA, ZK_CERT, ZK_KEY choose another server, account or certificate.
set -euo pipefail
umask 077; t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
opts=(-Dorg.slf4j.simpleLogger.defaultLogLevel=error -Dlogback.configurationFile="$t/log.xml" -Dzookeeper.fips-mode=false)
echo '<configuration><root level="OFF"/></configuration>' > "$t/log.xml"
user=${ZK_USER-super}; pass=${ZK_PASSWORD-${SUPER:-}}
if [ -n "$user" ]; then
  printf 'Client {\n  org.apache.zookeeper.server.auth.DigestLoginModule required username="%s" password="%s";\n};\n' "$user" "$pass" > "$t/jaas.conf"
  opts+=(-Djava.security.auth.login.config="$t/jaas.conf")
fi
if [ -n "${ZK_CA:-}" ]; then
  opts+=(-Dzookeeper.client.secure=true -Dzookeeper.clientCnxnSocket=org.apache.zookeeper.ClientCnxnSocketNetty -Dzookeeper.ssl.trustStore.location="$ZK_CA" -Dzookeeper.ssl.trustStore.type=PEM)
  if [ -n "${ZK_CERT:-}" ]; then bash /scripts/pem.sh "$ZK_CERT" "$ZK_KEY" > "$t/client.pem"; opts+=(-Dzookeeper.ssl.keyStore.location="$t/client.pem" -Dzookeeper.ssl.keyStore.type=PEM); fi
fi
java -Xmx96m "${opts[@]}" -cp "/opt/zookeeper/lib/*:/opt/zookeeper/conf" org.apache.zookeeper.ZooKeeperMain -waitforconnection -timeout "${ZK_TIMEOUT:-15000}" -server "${ZK_SERVER:-127.0.0.1:2181}" "$@"
