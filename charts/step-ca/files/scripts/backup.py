"""save: copies the database while the server runs, checks the copy, and keeps it on the volume and in the bucket.
restore: lays a backup ready beside the database. The server takes it at its next start."""
import datetime
import os
import re
import shutil
import sys
import time

import bolt

LIVE, READY, KEEP = "/data/ca.db", "/data/restore.db", int(os.environ["KEEP"])
NAME = re.compile(r"^\d{4}-\d\d-\d\dT\d{6}Z\.db$")


def bucket():
    if not os.environ.get("S3_BUCKET"):
        return None
    import s3
    return s3.S3()


def here():
    return sorted(f for f in os.listdir("/backup") if NAME.match(f))


def say(t):
    return f"{t.get('x509_certs', 0)} certificates, {t.get('revoked_x509_certs', 0)} revoked, {t.get('acme_accounts', 0)} ACME accounts"


def save():
    # The database never writes over pages of its last state. So a copy is whole when no change was finished while it was made.
    new = "/backup/new.part"
    for n in range(60):
        shutil.copyfile(LIVE, new)
        try:
            with open(new, "rb") as a, open(LIVE, "rb") as b:
                if bolt.state(a)[0] == bolt.state(b)[0]:
                    break
        except ValueError:
            pass
        time.sleep(min(0.2 * n, 5))
    else:
        raise SystemExit("the database changed during each of 60 copies. Take a quieter hour for backup.schedule")
    t, name = bolt.tables(new), datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H%M%SZ.db")
    os.rename(new, f"/backup/{name}")
    size = os.path.getsize(f"/backup/{name}")
    print(f"backup {name[:-3]}: {size} bytes, {say(t)}")
    b = bucket()
    if b:
        b.put(name, f"/backup/{name}")
        there = b.list()
        if there.get(name) != size:
            raise SystemExit("the copy in the bucket is not complete")
        print(f"copied to {b.bucket}/{b.prefix}/{name}")
        for old in sorted(f for f in there if NAME.match(f))[:-KEEP]:
            b.delete(old)
            print("deleted in the bucket:", old)
    for old in here()[:-KEEP]:
        os.remove(f"/backup/{old}")
        print("deleted on the volume:", old)


def restore():
    want, b = os.environ["RESTORE"], bucket()
    far = [f for f in (b.list() if b else {}) if NAME.match(f)]
    names = sorted(set(here() + far))
    name = f"{want}.db" if want != "latest" else names[-1] if names else ""
    if name not in names:
        raise SystemExit(f"there is no backup {want}. There are: {' '.join(n[:-3] for n in names[-20:]) or 'none'}")
    part = READY + ".part"
    if name in here():
        shutil.copyfile(f"/backup/{name}", part)
    else:
        b.get(name, part)
    print(f"{name[:-3]} from the {'volume' if name in here() else 'bucket'}: {say(bolt.tables(part))}")
    os.replace(part, READY)
    print(f"Ready. It counts from the next start of the server: kubectl -n {os.environ['NAMESPACE']} delete pod {os.environ['POD']}")


{"save": save, "restore": restore}[sys.argv[1]]()
