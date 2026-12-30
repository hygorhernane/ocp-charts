#!/bin/bash
# Runs a Celery worker and stops it well. Tasks that run may finish. But a worker that has lost its queue does not react to
# a stop, not even without tasks, and Kubernetes would wait ten minutes for it: then this script ends it.
/opt/airflow-venv/bin/airflow celery worker & w=$!

parent() { local k v; while read -r k v; do [ "$k" != PPid: ] || { echo "$v"; return; }; done 2>/dev/null < "/proc/$1/status"; }

# A task runs in a process of its own, started by one of the worker's processes: worker > pool process > task.
busy() {
  local p
  for p in /proc/[0-9]*; do [ "$(parent "$(parent "${p#/proc/}")")" != "$w" ] || return 0; done
  return 1
}

stop() {
  local idle=0
  trap - TERM INT
  kill -TERM "$w"
  while kill -0 "$w" 2>/dev/null; do
    if busy; then idle=0; else idle=$((idle + 1)); fi
    if [ "$idle" -ge 15 ]; then echo "chart: no task runs, but the worker does not stop; ending it"; kill -KILL "$w"; break; fi
    sleep 1
  done
  echo "chart: worker stopped"
  exit 0
}
trap stop TERM INT
wait "$w"
