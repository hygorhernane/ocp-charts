#!/usr/bin/bash
# Waits for what a part needs. database: the server answers. start: the setup Job has prepared it for this version of Airflow.
# scheduler: also the API server, because tasks talk to it and the first ones would fail. worker: only the API server.
set -eu
python=/opt/airflow-venv/bin/python
database() { until $python -I -S -c 'import os,socket; socket.create_connection((os.environ["DB_HOST"], int(os.environ["DB_PORT"])), 3)' 2>/dev/null; do echo "waiting for the database"; sleep 2; done; }
prepared() { /opt/airflow-venv/bin/airflow db check-migrations --migration-wait-timeout 900; }
api() { until $python -I -S -c 'import os,urllib.request as u; u.urlopen(os.environ["AIRFLOW__CORE__EXECUTION_API_SERVER_URL"].split("/execution")[0] + "/api/v2/version", timeout=5)' 2>/dev/null; do echo "waiting for the API server"; sleep 2; done; }
case $1 in
  database) database;;
  start) database; prepared;;
  scheduler) database; prepared; api;;
  worker) api;;
esac
