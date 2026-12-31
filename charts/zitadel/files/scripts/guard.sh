#!/bin/bash
# ZITADEL itself does not notice a wrong master key: it starts, says that it is ready, and cannot read a single key or secret in its database.
# So the chart keeps the fingerprint of the master key in the database (schema "chart") and compares it before every start.
# begin: before the setup. done: after it. wait: before a pod of ZITADEL starts.
set -euo pipefail
q() { psql --no-psqlrc -qAtX -v ON_ERROR_STOP=1 "$@"; }
state() { if [ "$(q -c "select to_regclass('chart.state') is not null")" = t ]; then q -v n="$1" <<< "select value from chart.state where name = :'n'"; fi; }
keep() { q -v n="$1" -v v="$2" <<< "insert into chart.state (name, value) values (:'n', :'v') on conflict (name) do update set value = excluded.value, since = now()"; }
mine=$(cat /prepared/fingerprint)
other() {
  echo "chart: STOPPED. The masterkey in the Secret $SECRET is not the one that this database was made with. Nothing was changed."
  echo "chart: with a wrong key ZITADEL would start, and nobody could sign in. Put the old key back into the Secret, from your safe copy."
  exit 1
}

for i in $(seq 150); do
  q -c 'select 1' > /dev/null 2> /tmp/why && break
  if [ "$i" = 150 ]; then echo "chart: the database cannot be reached: $(tail -1 /tmp/why)"; exit 1; fi
  if [ $((i % 10)) = 1 ]; then echo "chart: waiting for the database: $(tail -1 /tmp/why)"; fi
  sleep 2
done

case $1 in
begin)
  there=$(state master-key)
  if [ -z "$there" ]; then
    used=0
    if [ "$(q -c "select to_regclass('system.encryption_keys') is not null")" = t ]; then used=$(q -c 'select count(*) from system.encryption_keys'); fi
    if [ "$used" != 0 ] && [ "$ADOPT" != true ]; then
      echo "chart: STOPPED. This database was used by a ZITADEL that this chart did not install. Nothing was changed."
      echo "chart: put that ZITADEL's master key into the Secret $SECRET, then set zitadel.adoptDatabase=true once."
      exit 1
    fi
    q -c 'create schema if not exists chart; create table if not exists chart.state (name text primary key, value text not null, since timestamptz not null default now())' 2> /dev/null
    keep master-key "$mine"
    echo "chart: the fingerprint of the master key is written down"
  elif [ "$there" != "$mine" ]; then other
  else echo "chart: the master key is the one of this database"
  fi;;
done)
  keep setup "$SETUP_FOR"
  echo "chart: the database is ready for this version";;
wait)
  for i in $(seq 450); do
    there=$(state master-key)
    if [ -n "$there" ] && [ "$there" != "$mine" ]; then other; fi
    if [ "$(state setup)" = "$SETUP_FOR" ]; then echo "chart: the database is ready and the master key is the right one"; exit 0; fi
    if [ $((i % 15)) = 1 ]; then echo "chart: waiting for the setup Job"; fi
    sleep 2
  done
  echo "chart: the setup Job did not finish in 15 minutes: see its log"; exit 1;;
esac
