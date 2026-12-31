# Puts a checked backup into the database (backup.py fetch). While it works, the schema chart_restore marks the database: the site stays
# closed, also when this breaks off. Then run it again. The large objects are the files and pictures of the site.
set -euo pipefail
export PGAPPNAME=plone-load
sql() { psql --no-psqlrc --quiet --tuples-only --no-align --set=ON_ERROR_STOP=1 "$@"; }
dump=/backup/restore/database.dump
pg_restore --list "$dump" > /tmp/list
grep -q 'TABLE DATA .* chart_state ' /tmp/list || { echo "this is not a backup of a site: nothing was changed"; exit 1; }
sql <<'SQL'
SET client_min_messages = warning;
SET lock_timeout = '60s';
BEGIN;
CREATE SCHEMA IF NOT EXISTS chart_restore;
CREATE TABLE IF NOT EXISTS chart_restore.running ();
DROP SCHEMA IF EXISTS public CASCADE;
CREATE SCHEMA public;
COMMIT;
DO $$
DECLARE n int;
BEGIN
  LOOP
    PERFORM lo_unlink(oid) FROM (SELECT oid FROM pg_largeobject_metadata WHERE lomowner = (SELECT oid FROM pg_roles WHERE rolname = current_user) LIMIT 1000) x;
    GET DIAGNOSTICS n = ROW_COUNT;
    COMMIT;
    EXIT WHEN n = 0;
  END LOOP;
END $$;
SQL
sql -c "VACUUM pg_largeobject, pg_largeobject_metadata"      # so that the files that come back use the same space
echo "the old content is gone, loading the backup"
load() { pg_restore --no-owner --no-privileges "$@" --dbname="$PGDATABASE" "$dump"; }
if [ "$(sql -c 'SHOW server_version_num')" -ge 170000 ]; then
  load --exit-on-error
else   # one setting in the backup is unknown to PostgreSQL before 17; nothing else may go wrong
  load 2> /tmp/errors || true
  if grep '^pg_restore: error:' /tmp/errors | grep -v transaction_timeout || ! sql -c "SELECT 'chart_state'::regclass, 'object_state'::regclass" > /dev/null; then
    cat /tmp/errors >&2; exit 1
  fi
fi
sql -c "SET client_min_messages = error" -c "ANALYZE" -c "DROP SCHEMA chart_restore CASCADE"
echo "loaded: $(sql -c 'SELECT count(*) FROM object_state') objects, $(sql -c 'SELECT count(*) FROM pg_largeobject_metadata') files"
rm -r /backup/restore
