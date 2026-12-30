#!/bin/bash
# Starts one part of Spark: master, worker, connect, history, or "run" for a program. Passwords go only into the settings in memory.
set -euo pipefail
umask 0077
export SPARK_CONF_DIR=/conf SPARK_NO_DAEMONIZE=1 SPARK_LOCAL_HOSTNAME=$POD_IP
cp /opt/spark/conf/log4j2.properties.template /conf/log4j2.properties
{ cat /settings/spark-defaults.conf; echo; echo "spark.authenticate.secret $(</secrets/auth-secret)"; } > /conf/spark-defaults.conf
if [ -d /ca-sources ]; then      # Java's own list of authorities, and yours
  store=/tmp/authorities.p12; rm -f $store; cp "$JAVA_HOME/lib/security/cacerts" $store; chmod 0600 $store
  n=0; for f in /ca-sources/*.crt /ca-sources/*.pem; do [ -e "$f" ] || continue
    rm -f /tmp/ca-*.pem; awk '/BEGIN CERT/{n++} n{print > ("/tmp/ca-" n ".pem")}' "$f"
    for c in /tmp/ca-*.pem; do n=$((n+1)); "$JAVA_HOME/bin/keytool" -importcert -noprompt -keystore $store -storepass changeit -alias "own-$n" -file "$c" >/dev/null 2>&1 || true; done; done
  export JAVA_TOOL_OPTIONS="${JAVA_TOOL_OPTIONS:-} -Djavax.net.ssl.trustStore=$store -Djavax.net.ssl.trustStorePassword=changeit"
fi
# Waits until the master's name is known, or, with "answers", until the master takes programs.
wait_for() { python3 - "$@" <<'P'
import socket, sys, time
host, what = sys.argv[1], sys.argv[2]
for _ in range(100):
    try:
        if what == "answers": socket.create_connection((host, 7077), timeout=5).close()
        else: socket.getaddrinfo(host, None)
        sys.exit()
    except OSError: time.sleep(2)
sys.exit(f"chart: FAILED: the master {host} " + ("does not answer" if what == "answers" else "is not known by its name"))
P
}
h=${MASTER#spark://}; h=${h%:*}
[ "$1" != master ] || wait_for "$h" name
case $1 in worker|connect|run) wait_for "$h" answers ;; esac
case $1 in
master) unset SPARK_LOCAL_HOSTNAME; export SPARK_DAEMON_MEMORY=512m
  exec /opt/spark/bin/spark-class org.apache.spark.deploy.master.Master --host "$h" --port 7077 --webui-port 8080 ;;
worker) export SPARK_DAEMON_MEMORY=512m SPARK_LOCAL_DIRS=/scratch
  exec /opt/spark/bin/spark-class org.apache.spark.deploy.worker.Worker --host "$POD_IP" --port 7078 --webui-port 8081 --cores "$CORES" --memory "$MEMORY" --work-dir /scratch/work "$MASTER" ;;
history) mkdir -p /shared/events; export SPARK_DAEMON_MEMORY=768m SPARK_HISTORY_OPTS="-Dspark.ui.proxyBase=/history"
  exec /opt/spark/bin/spark-class org.apache.spark.deploy.history.HistoryServer ;;
connect) [ ! -d /shared ] || mkdir -p /shared/events /shared/tables; SPARK_CONNECT_AUTHENTICATE_TOKEN=$(</secrets/connect-token); export SPARK_CONNECT_AUTHENTICATE_TOKEN
  exec /opt/spark/bin/spark-submit --class org.apache.spark.sql.connect.service.SparkConnectServer --name "Spark Connect" --driver-memory "$DRIVER_MEMORY" \
    --conf spark.driver.host="$POD_IP" --conf spark.driver.bindAddress=0.0.0.0 --conf spark.cores.max="$CORES" --conf spark.executor.cores=1 --conf spark.executor.memory="$EXECUTOR_MEMORY" \
    --conf spark.dynamicAllocation.enabled=true --conf spark.dynamicAllocation.shuffleTracking.enabled=true --conf spark.dynamicAllocation.minExecutors=0 --conf spark.dynamicAllocation.executorIdleTimeout=120s \
    --conf spark.connect.grpc.binding.port=15002 spark-internal ;;
run) shift; [ ! -d /shared ] || mkdir -p /shared/events; exec /opt/spark/bin/spark-submit --conf spark.driver.host="$POD_IP" --conf spark.driver.bindAddress=0.0.0.0 "$@" ;;
*) exec "$@" ;;
esac
