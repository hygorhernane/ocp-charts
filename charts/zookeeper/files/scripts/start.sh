#!/bin/bash
# Writes the settings that hold passwords or depend on the pod, and starts ZooKeeper.
set -euo pipefail
umask 077; D=/tmp/zk; mkdir -p $D
mkdir -p /data/data /data/log; echo $((${HOSTNAME##*-} + 1)) > /data/data/myid
bash /scripts/pem.sh /tls/tls.crt /tls/tls.key > $D/server.pem
cp /config/zoo.cfg $D/zoo.cfg

# Does another server work? Those that do show how many they are, on the port for Prometheus.
works() { local l; exec 3<>"/dev/tcp/$1/7000" || return 1; printf 'GET /metrics HTTP/1.0\r\n\r\n' >&3; while read -t 5 -r l <&3; do [[ $l == quorum_size* ]] && { exec 3<&-; return 0; }; done; exec 3<&-; return 1; }
# A server without data gets no vote until it has a copy from the others, unless this file says that there is no data yet.
if ! compgen -G '/data/data/version-2/snapshot.*' >/dev/null && ! compgen -G '/data/log/version-2/log.*' >/dev/null; then
  if [ -z "${PEERS:-}" ]; then touch /data/log/initialize; else
    for ((i = 0; ; i++)); do
      for p in $PEERS; do if [ "${p%%.*}" != "$HOSTNAME" ] && (works "$p") 2>/dev/null; then echo "chart: this server has no data; it gets a copy from the others"; break 2; fi; done
      if [ $i -ge 5 ] && [ "$(cat /config/first-installation)" = true ]; then echo "chart: no server has data, so this is a new start"; touch /data/log/initialize; break; fi
      [ $i -eq 5 ] && echo "chart: this server has no data, and no other server works. Waiting for them. If the data of all is lost, see zookeeper.allowEmptyStart"
      sleep 2
    done
  fi
fi

opts=()
if [ "${AUTH:-}" = true ]; then
  users="  user_super=\"$SUPER\""
  for a in /accounts/*/password; do
    [ -e "$a" ] || continue
    pw=$(< "$a"); a=${a%/password}; users+=$'\n'"  user_${a##*/}=\"$pw\""
    case $pw in *[\"\\]*|'') echo "chart: the password of account ${a##*/} is empty or has a quotation mark or a backslash" >&2; exit 1;; esac
  done
  printf 'Server {\n  org.apache.zookeeper.server.auth.DigestLoginModule required\n%s;\n};\n' "$users" > $D/jaas.conf
  opts+=(-Djava.security.auth.login.config=$D/jaas.conf)
fi
hex=$(printf 'super:%s' "$SUPER" | sha1sum); hex=${hex%% *}
opts+=("-Dzookeeper.DigestAuthenticationProvider.superDigest=super:$(printf "$(sed 's/../\\x&/g' <<<"$hex")" | base64)")
unset SUPER
exec java -XX:MaxRAMPercentage=60 -XX:+ExitOnOutOfMemoryError "${opts[@]}" -Dzookeeper.superUser=super -Dzookeeper.db.autocreate=false \
  -Dzookeeper.serverCnxnFactory=org.apache.zookeeper.server.NettyServerCnxnFactory -Dlogback.configurationFile=/opt/zookeeper/conf/logback.xml \
  -cp "/opt/zookeeper/lib/*:/opt/zookeeper/conf" org.apache.zookeeper.server.quorum.QuorumPeerMain $D/zoo.cfg
