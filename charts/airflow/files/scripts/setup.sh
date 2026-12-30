#!/usr/bin/bash
# The setup Job: prepares or updates the database and makes the first administrator.
set -eu
bash /scripts/wait.sh database
/opt/airflow-venv/bin/airflow db migrate
[ ! -r /secrets/admin-password ] || /opt/airflow-venv/bin/python /scripts/admin.py
echo "chart: setup done"
