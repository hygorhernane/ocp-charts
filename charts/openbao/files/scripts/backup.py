"""save: takes a snapshot from the leader while everything runs, checks it, and keeps it on the volume and in the bucket.
restore: gives a snapshot back to OpenBao. The token for that comes from a person, in a Secret that is there only for this."""
import datetime
import hashlib
import os
import re
import shutil
import sys
import tarfile
import time

import bao

KEEP, NAME = int(os.environ["KEEP"]), re.compile(r"^\d{4}-\d\d-\d\dT\d{6}Z\.snap$")


def bucket():
    if not os.environ.get("S3_BUCKET"):
        return None
    import s3
    return s3.S3()


def here():
    return sorted(f for f in os.listdir("/backup") if NAME.match(f))


def check(path):
    """A snapshot is an archive with the sums of its parts. Every part must be whole."""
    sums, found = {}, {}
    try:
        with tarfile.open(path, "r:gz") as t:
            for m in t:
                h, f = hashlib.sha256(), t.extractfile(m)
                text = b""
                while part := f.read(1 << 20):
                    h.update(part)
                    text = part if m.name == "SHA256SUMS" else b""
                if m.name == "SHA256SUMS":
                    sums = {n: s for s, n in (line.split() for line in text.decode().splitlines() if line.strip())}
                found[m.name] = h.hexdigest()
    except (tarfile.TarError, EOFError, OSError, ValueError) as e:
        raise SystemExit(f"the snapshot is damaged: {e}")
    if "state.bin" not in sums or any(found.get(n) != s for n, s in sums.items()):
        raise SystemExit("the snapshot is damaged: its parts do not have the sums that it names")
    return f"{os.path.getsize(path)} bytes, {len(sums)} parts checked"


def patient(*a):
    """For two minutes: after a restart, the servers first have to agree on a leader."""
    for n in range(24):
        try:
            return bao.call(*a)
        except (bao.Refused, OSError) as e:
            if n == 23 or getattr(e, "status", 500) in (400, 403):
                raise
            time.sleep(5)


def save():
    new, name = "/backup/new.part", datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H%M%SZ.snap")
    try:
        token = patient("POST", "auth/approle/login", {"role_id": "backup", "secret_id": open("/keys/backup-secret-id").read()})["auth"]["client_token"]
    except (bao.Refused, OSError) as e:
        raise SystemExit(f"OpenBao does not let the backup in ({e}). Is it unlocked? With unseal.mode=manual, was the backup's sign-in made (README, \"The first start\")?")
    bao.call("GET", "sys/storage/raft/snapshot", token=token, url=bao.leader(), save=new, timeout=600)
    say = check(new)
    os.replace(new, f"/backup/{name}")
    size = os.path.getsize(f"/backup/{name}")
    print(f"backup {name[:-5]}: {say}")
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
    want, b, token = os.environ["RESTORE"], bucket(), os.environ.get("TOKEN", "").strip()
    far = [f for f in (b.list() if b else {}) if NAME.match(f)]
    names = sorted(set(here() + far))
    name = f"{want}.snap" if want != "latest" else names[-1] if names else ""
    if name not in names:
        raise SystemExit(f"there is no backup {want}. There are: {' '.join(n[:-5] for n in names[-20:]) or 'none'}")
    if not token:
        raise SystemExit("a person must allow this: put a token that may do everything into the Secret named in the README, key token")
    part = "/tmp/restore.snap"
    if name in here():
        shutil.copyfile(f"/backup/{name}", part)
    else:
        b.get(name, part)
    print(f"{name[:-5]} from the {'volume' if name in here() else 'bucket'}: {check(part)}")
    force = os.environ["FORCE"] == "true"
    try:
        bao.call("POST", "sys/storage/raft/snapshot" + ("-force" if force else ""), token=token, url=bao.leader(), send=part, timeout=600)
    except bao.Refused as e:
        raise SystemExit(f"OpenBao did not take it: {e}" + ("" if force else "\nIf other unseal keys belong to this backup, set backup.restoreForce=true. Afterwards only those keys unlock it."))
    print("OpenBao took it. What was written after the backup is gone, and so are the sign-ins since then.")
    for _ in range(60):
        time.sleep(2)
        try:
            h = bao.call("GET", "sys/health")
        except (OSError, ValueError, bao.Refused):
            continue
        if h.get("initialized") and not h.get("sealed", True):
            return print("It is unlocked and answers.")
    print("It is locked now: unlock every server with the keys that belong to this backup.")


{"save": save, "restore": restore}[sys.argv[1]]()
