# Puts a checked copy into the database, in one step: it either works completely or changes nothing. The schema chart_restore keeps NetBox closed meanwhile,
# and stays until the files are back, too (backup.py files).
set -euo pipefail
export PGAPPNAME=netbox-load
export PGOPTIONS='-c tcp_keepalives_idle=5 -c tcp_keepalives_interval=3 -c tcp_keepalives_count=3'      # see SERVER in chart_lib.py
sql() { psql --no-psqlrc --quiet --tuples-only --no-align --set=ON_ERROR_STOP=1 "$@"; }
dump=/backup/restore/database.dump
pg_restore --list "$dump" > /tmp/list
grep -q 'TABLE DATA .* dcim_device ' /tmp/list || { echo "this is not a backup of NetBox: nothing was changed"; exit 1; }
sql -c "SET client_min_messages = warning" -c "CREATE SCHEMA IF NOT EXISTS chart_restore" -c "CREATE TABLE IF NOT EXISTS chart_restore.running ()"
{
  echo "SET client_min_messages = warning; SET lock_timeout = '60s'; DROP SCHEMA IF EXISTS public CASCADE; CREATE SCHEMA public; RESET lock_timeout;"
  # The first setting is unknown to PostgreSQL before 17. A copy that cannot be read to its end must not count as a whole one: the division stops everything.
  { pg_restore --no-owner --no-privileges --file=- "$dump" || echo "SELECT 1/0 AS the_copy_broke_off;"; } | sed '1,50{/^SET transaction_timeout = 0;$/d}'
} | sql --single-transaction --file=- > /dev/null || {
  sql -c "SET client_min_messages = warning" -c "DROP SCHEMA chart_restore CASCADE"
  echo "stopped: the database is as it was before"; exit 1
}
sql -c "SET client_min_messages = error" -c "ANALYZE"
echo "the database is back: $(sql -c 'SELECT count(*) FROM dcim_device') devices, $(sql -c 'SELECT count(*) FROM ipam_ipaddress') addresses"
