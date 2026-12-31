"""backup: ClickHouse writes its databases into the bucket; then old backups are deleted. restore: from the bucket into databases without rows."""
import concurrent.futures
import datetime
import os
import re
import sys
import time

import ch
import s3

NAMES = ch.WANTED["databases_kept"]
WHERE = " ON CLUSTER default" if ch.WANTED["cluster"] else ""
bucket = s3.S3()


def found():
    """{name of a backup: its files}. Complete ones have the file .backup, which ClickHouse writes last."""
    all_ = {}
    for f, size in bucket.list().items():
        name = f.split("/")[0]
        if re.fullmatch(r"\d{4}-\d\d-\d\dT\d{6}Z", name):
            all_.setdefault(name, {})[f] = size
    return all_, sorted(n for n, files in all_.items() if f"{n}/.backup" in files)


def run(sql):
    server = next((s for s in ch.SERVERS if alive(s)), None) or sys.exit("no server answers")
    id_ = ch.ask(sql + " ASYNC", server=server).split("\t")[0]
    while True:
        status, error, files, size = ch.rows(f"SELECT status, error, num_files, formatReadableSize(total_size) FROM system.backups WHERE id = {ch.text(id_)}", server=server)[0]
        if status in ("BACKUP_CREATED", "RESTORED"):
            return f"{files} files, {size}" if int(files) else "done"      # in a cluster, a restore counts on each server for itself
        if status not in ("CREATING_BACKUP", "RESTORING"):
            sys.exit(f"{status}: {error[:900]}")
        time.sleep(1)


def alive(server):
    try:
        return ch.ask("SELECT 1", server=server, timeout=15) == "1"
    except (OSError, ch.Refused):
        return False


def backup():
    name = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H%M%SZ")
    print(f"backup {name}:", run(f"BACKUP {', '.join('DATABASE ' + d for d in NAMES)}{WHERE} TO S3(backup_bucket, {ch.text(name)})"))
    files, complete = found()
    if name not in complete:
        sys.exit(f"the bucket has no complete backup {name}")
    keep = complete[-int(os.environ["KEEP"]):]
    old = [n for n in files if n not in keep and n < name]      # also halves of failed ones
    with concurrent.futures.ThreadPoolExecutor(16) as pool:
        list(pool.map(bucket.delete, [f for n in old for f in files[n]]))
    print(f"the bucket has {len(keep)} backups" + (f"; deleted {len(old)} old ones" if old else ""))


def restore():
    _, complete = found()
    name = os.environ["RESTORE"]
    if name == "latest":
        name = complete[-1] if complete else "latest"
    if name not in complete:
        sys.exit(f"there is no backup {name}. There are: {', '.join(complete) or 'none'}")
    full = [f"{d}.{t} ({n} rows)" for s in ch.SERVERS for d, t, n in ch.rows(
        f"SELECT database, name, toUInt32(total_rows) FROM system.tables WHERE database IN ({', '.join(map(ch.text, NAMES))}) AND total_rows > 0", server=s)]
    if full:
        sys.exit("nothing was changed. These tables have rows; move or drop them first (DROP TABLE ... SYNC): " + ", ".join(sorted(set(full))[:20]))
    print(f"restore of {name}:", run(f"RESTORE {', '.join('DATABASE ' + d for d in NAMES)}{WHERE} FROM S3(backup_bucket, {ch.text(name)})"))
    for d, t, n in ch.rows(f"SELECT database, name, toUInt64(total_rows) FROM system.tables WHERE database IN ({', '.join(map(ch.text, NAMES))}) AND total_rows > 0 ORDER BY 1, 2"):
        print(f"  {d}.{t}: {n} rows" + (" in this shard" if ch.WANTED["shards"] > 1 else ""))


{"backup": backup, "restore": restore}[sys.argv[1]]()
