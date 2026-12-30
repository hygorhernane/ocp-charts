"""Around InfluxDB's own tool. clean, then keep: names the new backup by its date, copies it to the bucket, deletes the oldest.
fetch: puts the backup to restore at /backup/restore, from the volume or from the bucket."""
import datetime
import os
import re
import shutil
import sys

ROOT, KEEP, STAY = "/backup", int(os.environ["KEEP"]), os.environ["VOLUME"] == "true"
NAME = re.compile(r"^\d{4}-\d\d-\d\dT\d{6}Z$")


def bucket():
    if not os.environ.get("S3_BUCKET"):
        return None
    import s3
    return s3.S3()


def clean():      # what an earlier run left behind
    shutil.rmtree(f"{ROOT}/new", ignore_errors=True)
    if os.path.islink(f"{ROOT}/restore"):
        os.remove(f"{ROOT}/restore")
    shutil.rmtree(f"{ROOT}/restore", ignore_errors=True)


def here():
    return sorted(d for d in os.listdir(ROOT) if NAME.match(d))


def names(files):
    return sorted({k.split("/")[0] for k in files if NAME.match(k.split("/")[0])})


def complete(files):
    return any(f.endswith(".manifest") for f in files)


def keep():
    name = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H%M%SZ")
    files = sorted(os.listdir(f"{ROOT}/new"))
    if not complete(files):
        raise SystemExit("the backup is not complete: it has no list of its files")
    os.rename(f"{ROOT}/new", f"{ROOT}/{name}")
    size = {f: os.path.getsize(f"{ROOT}/{name}/{f}") for f in files}
    print(f"backup {name}: {len(files)} files, {sum(size.values())} bytes")
    b = bucket()
    if b:
        for f in sorted(files, key=lambda f: f.endswith(".manifest")):      # the list of files last: a copy that broke off has none
            b.put(f"{name}/{f}", f"{ROOT}/{name}/{f}")
        there = b.list()
        wrong = [f for f in files if there.get(f"{name}/{f}") != size[f]]
        if wrong:
            raise SystemExit(f"the copy in the bucket is not complete: {wrong[:5]}")
        print(f"copied to {b.bucket}/{b.prefix}/{name}")
        for old in names(there)[:-KEEP]:
            for k in there:
                if k.startswith(old + "/"):
                    b.delete(k)
            print("deleted in the bucket:", old)
    if STAY:
        for old in here()[:-KEEP]:
            shutil.rmtree(f"{ROOT}/{old}")
            print("deleted on the volume:", old)


def fetch():
    clean()
    want, b = os.environ["RESTORE"], bucket()
    there = b.list() if b else {}
    ok = [n for n in here() if complete(os.listdir(f"{ROOT}/{n}"))]
    far = [n for n in names(there) if complete(k for k in there if k.startswith(n + "/"))]
    if want == "latest":
        if not ok + far:
            raise SystemExit("there is no backup")
        want = max(ok + far)
    if want in ok:
        os.symlink(want, f"{ROOT}/restore")
        print(f"restoring {want} from the volume")
    elif want in far:
        os.mkdir(f"{ROOT}/restore")
        for k, size in there.items():
            if k.startswith(want + "/"):
                to = f"{ROOT}/restore/{k.split('/', 1)[1]}"
                b.get(k, to)
                if os.path.getsize(to) != size:
                    raise SystemExit(f"{k} did not arrive completely")
        print(f"restoring {want} from the bucket")
    else:
        raise SystemExit(f"there is no backup {want}. There are: {' '.join(sorted(set(ok + far))[-20:])}")


{"clean": clean, "keep": keep, "fetch": fetch}[sys.argv[1]]()
