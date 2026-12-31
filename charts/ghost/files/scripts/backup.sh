# backup.sh dump | clean | check | load. Runs in the MySQL image: it has the database's own tools, tar and gzip.
set -euo pipefail; umask 007; say() { echo "chart: $*"; }; fail() { say "FAILED: $*"; exit 1; }
# The password goes into a file, not into the list of processes.
pw=$(cat /secrets/db-password); pw=${pw//\\/\\\\}; pw=${pw//\"/\\\"}; printf '[client]\nhost="%s"\nport=%s\nuser="%s"\npassword="%s"\n' "$DB_HOST" "$DB_PORT" "$DB_USER" "$pw" > /tmp/my.cnf
case $DB_TLS in own) cat /secrets/db-ca.crt > /tmp/ca.pem;; public) cat /ca/all.pem /etc/pki/tls/certs/ca-bundle.crt > /tmp/ca.pem 2>/dev/null || true;; esac
if [ -n "$DB_TLS" ]; then printf 'ssl-mode=VERIFY_IDENTITY\nssl-ca=/tmp/ca.pem\n' >> /tmp/my.cnf; fi
sql() { mysql --defaults-extra-file=/tmp/my.cnf --batch --skip-column-names "$DB_NAME" "$@"; }
dump() { mysqldump --defaults-extra-file=/tmp/my.cnf --single-transaction --quick --no-tablespaces --set-gtid-purged=OFF --default-character-set=utf8mb4 --max-allowed-packet=256M "$DB_NAME" | gzip > "$1"; }
C=/var/lib/ghost/content
case $1 in
dump)
  rm -rf /backup/.new-*; name=$(date -u +%Y-%m-%dT%H%M%SZ); n=/backup/.new-$name; mkdir -p "$n"
  dump "$n/database.sql.gz"; gzip -dc "$n/database.sql.gz" | tail -1 | grep -q '^-- Dump completed' || fail "the copy of the database is not complete"
  # A picture that arrives in this moment may change a folder; tar says so with 1, and the copy is good.
  tar -C "$C" --exclude=./logs --exclude=./public --exclude=./files/ghost-ui -czf "$n/content.tar.gz" . || [ $? = 1 ] || fail "the copy of the files is not complete"
  (cd "$n"; sha256sum database.sql.gz content.tar.gz > SHA256SUMS); sync -f "$n"; mv "$n" "/backup/$name"
  say "backup $name: $(du -sh "/backup/$name" | cut -f1), $(sql -e "select count(*) from posts where type='post'") posts, $(find "$C/images" "$C/files" "$C/media" -type f -not -path '*/ghost-ui/*' | wc -l) files"
  ls -d /backup/20*Z | sort -r | tail -n +$((KEEP + 1)) | while read -r d; do rm -rf "$d"; say "older backup $(basename "$d") deleted"; done;;
check)
  d=/backup/$RESTORE; if [ "$RESTORE" = latest ]; then d=$(ls -d /backup/20*Z 2>/dev/null | sort | tail -1); fi
  [ -n "$d" ] && [ -f "$d/SHA256SUMS" ] || fail "there is no backup \"$RESTORE\". There are: $(ls /backup | tr '\n' ' ')"
  (cd "$d"; sha256sum --check --quiet SHA256SUMS) || fail "the backup $d is damaged"
  # A site that is just stopping still writes: wait until its connections to the database are gone too.
  busy() { timeout 5 bash -c "exec 3<>/dev/tcp/$WEB/8080" 2>/dev/null || [ "$(sql -e "select count(*) from information_schema.processlist where user = substring_index(user(), '@', 1) and id <> connection_id()" 2>/dev/null)" != 0 ]; }
  for i in $(seq 13); do busy || break; if [ "$i" = 1 ]; then say "waiting until the site has stopped"; fi; if [ "$i" = 13 ]; then fail "the site is running. Stop it first: kubectl scale deployment $WEB --replicas=0"; fi; sleep 5; done
  basename "$d" > /tmp/restore; say "restoring $(cat /tmp/restore)";;
load)
  "$BASH" "$0" check; d=/backup/$(cat /tmp/restore)
  dump /backup/.before-restore.sql.gz; say "the database as it was is in .before-restore.sql.gz, on the volume with the backups"
  { echo 'SET FOREIGN_KEY_CHECKS=0;'; sql -e "select concat('DROP TABLE IF EXISTS \`', table_name, '\`;') from information_schema.tables where table_schema = database() and table_type = 'BASE TABLE'"; } | sql
  gzip -dc "$d/database.sql.gz" | sql; say "the database is back: $(sql -e "select count(*) from posts where type='post'") posts, $(sql -e 'select count(*) from members') members"
  mkdir -p "$C"; find "$C" -mindepth 1 -maxdepth 1 -not -name logs -exec rm -rf {} +; tar -C "$C" -xzf "$d/content.tar.gz" --no-same-owner --no-same-permissions; say "the files are back: $(find "$C" -type f | wc -l)"
  say "done. Start the site: kubectl scale deployment $WEB --replicas=1";;
esac
