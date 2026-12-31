"""Backups of the database. clean, dump (pg_dump, by the chart), then keep: names the backup by its date, copies it to the bucket, deletes the
oldest. fetch, then load (psql, by the chart): the way back. The master key is never in a backup, only its fingerprint."""
import datetime
import hashlib
import json
import os
import re
import shutil
import sys
import urllib.error
import urllib.request

ROOT = "/backup"
KEEP, STAY = int(os.environ["KEEP"]), os.environ["VOLUME"] == "true"
NAME = re.compile(r"^\d{4}-\d\d-\d\dT\d{6}Z$")


def bucket():
    if not os.environ.get("S3_BUCKET"):
        return None
    import s3
    return s3.S3()


def clean():      # what an earlier run left behind
    for d in ("new", "restore"):
        shutil.rmtree(f"{ROOT}/{d}", ignore_errors=True)


def digest(file):
    with open(file, "rb") as f:
        return hashlib.file_digest(f, "sha256").hexdigest()


def mine():
    with open("/prepared/fingerprint", encoding="utf-8") as f:
        return f.read()


def here():
    return sorted(d for d in os.listdir(ROOT) if NAME.match(d) and os.path.exists(f"{ROOT}/{d}/list.json"))


def far(files):
    return sorted({k.split("/")[0] for k in files if NAME.match(k.split("/")[0]) and k.endswith("/list.json")})


def keep():
    new = f"{ROOT}/new"
    if os.path.getsize(f"{new}/database.dump") < 1000:
        raise SystemExit("the copy of the database is empty")
    files = {f: {"size": os.path.getsize(f"{new}/{f}"), "sha256": digest(f"{new}/{f}")} for f in ("database.dump",)}
    with open(f"{new}/list.json", "w", encoding="utf-8") as f:
        json.dump({"app": os.environ["APP"], "master-key": mine(), "files": files}, f)
    name = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H%M%SZ")
    os.rename(new, f"{ROOT}/{name}")
    print(f"backup {name}: {', '.join(f'{f} {x['size']} bytes' for f, x in files.items())}")
    b = bucket()
    if b:
        for f in ("database.dump", "list.json"):      # the list last: a copy that broke off has none
            b.put(f"{name}/{f}", f"{ROOT}/{name}/{f}")
        there = b.list()
        wrong = [f for f, x in files.items() if there.get(f"{name}/{f}") != x["size"]]
        if wrong or f"{name}/list.json" not in there:
            raise SystemExit(f"the copy in the bucket is not complete: {wrong}")
        print(f"copied to {b.bucket}/{b.prefix}/{name}")
        for old in far(there)[:-KEEP]:
            for k in sorted((k for k in there if k.startswith(old + "/")), key=lambda k: not k.endswith("list.json")):
                b.delete(k)
            print("deleted in the bucket:", old)
    if STAY:
        for old in here()[:-KEEP]:
            shutil.rmtree(f"{ROOT}/{old}")
            print("deleted on the volume:", old)


def running():
    try:
        with urllib.request.urlopen(os.environ["SERVER"] + "/debug/healthz", timeout=5) as r:
            return r.status == 200
    except urllib.error.HTTPError:
        return True
    except OSError:
        return False


def fetch():
    if running():
        raise SystemExit(f"stopped, nothing was changed: ZITADEL is running. First: kubectl scale deployment {os.environ['NAME']} --replicas=0")
    clean()
    want, b = os.environ["RESTORE"], bucket()
    there = b.list() if b else {}
    ok, away = here(), far(there)
    if want == "latest":
        if not ok + away:
            raise SystemExit("there is no backup")
        want = max(ok + away)
    to = f"{ROOT}/restore"
    if want in ok:
        os.mkdir(to)
        for f in os.listdir(f"{ROOT}/{want}"):
            os.link(f"{ROOT}/{want}/{f}", f"{to}/{f}")
        print(f"restoring {want} from the volume")
    elif want in away:
        os.mkdir(to)
        for f in ("list.json", "database.dump"):
            b.get(f"{want}/{f}", f"{to}/{f}")
        print(f"restoring {want} from the bucket")
    else:
        raise SystemExit(f"there is no backup {want}. There are: {' '.join(sorted(set(ok + away))[-20:])}")
    with open(f"{to}/list.json", encoding="utf-8") as f:
        what = json.load(f)
    for f, x in what["files"].items():
        if digest(f"{to}/{f}") != x["sha256"]:
            raise SystemExit(f"{f} is damaged: nothing was changed")
    if what["master-key"] != mine():
        raise SystemExit("stopped, nothing was changed: this backup was made with another master key. Put that key into the Secret first, from your safe copy")
    print(f"complete, undamaged and of this master key, made by {what['app']}; this is {os.environ['APP']}")


{"clean": clean, "keep": keep, "fetch": fetch}[sys.argv[1]]()
