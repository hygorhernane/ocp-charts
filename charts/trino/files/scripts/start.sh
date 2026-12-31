#!/bin/bash
# Starts a node. Hashed passwords and the key with its certificate are only in memory. New passwords and certificates are taken over while Trino runs.
set -euo pipefail
umask 0077; p=/private
sum() { cat "$1"/* | sha256sum; }
passwords() { java -Xmx48m -XX:+UseSerialGC -XX:TieredStopAtLevel=1 /scripts/Passwords.java /accounts $p/password.new 2>$p/why && mv $p/password.new $p/password.db ||
  { echo "chart: FAILED: $(grep -m1 -oE 'the password of .*' $p/why || head -c 300 $p/why)"; return 1; }; }
certificate() { { cat /tls/tls.crt; echo; cat /tls/tls.key; } > $p/https.new && mv $p/https.new $p/https.pem; }
passwords; certificate
if [ -d /ca-sources ]; then      # Java's own list of authorities, and yours
  store=$p/authorities.p12; cp "$JAVA_HOME/lib/security/cacerts" $store; chmod 0600 $store
  n=0; for f in /ca-sources/*.crt /ca-sources/*.pem; do [ -e "$f" ] || continue
    rm -f /tmp/ca-*.pem; awk '/BEGIN CERT/{n++} n{print > ("/tmp/ca-" n ".pem")}' "$f"
    for c in /tmp/ca-*.pem; do n=$((n+1)); keytool -importcert -noprompt -keystore $store -storepass changeit -alias "own-$n" -file "$c" >/dev/null 2>&1 || true; done; done
fi
( set +e; a=$(sum /accounts); t=$(sum /tls)
  while sleep 30; do
    b=$(sum /accounts); [ "$a" = "$b" ] || { a=$b; passwords && echo "chart: new passwords count from now on"; }
    u=$(sum /tls); [ "$t" = "$u" ] || { t=$u; certificate && echo "chart: a new certificate is in use within a minute"; }
  done ) &
exec /usr/local/bin/trino-entrypoint
