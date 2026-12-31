"""backup.py save: a copy of everything from a running server, named by its date. backup.py restore: gives one of them to every server."""
import datetime
import json
import os
import re
import ssl
import sys
import urllib.error
import urllib.request

ROOT, KEEP, STAY = "/backup", int(os.environ["KEEP"]), os.environ["VOLUME"] == "true"
PODS = os.environ["PODS"].split()
NAME = re.compile(r"^\d{4}-\d\d-\d\dT\d{6}Z$")
TLS = ssl.create_default_context(cafile="/tls/ca.crt")
TLS.verify_flags &= ~ssl.VERIFY_X509_STRICT      # certificates made by hand often lack an extension that Python insists on
TLS.load_cert_chain("/tls/tls.crt", "/tls/tls.key")
with open("/secrets/super-password", encoding="utf-8") as f:
    AUTH = {"Authorization": "digest super:" + f.read().rstrip("\n")}


def ask(pod, path, data=None):
    r = urllib.request.Request(f"https://{pod}:8080/commands/{path}", data, {**AUTH, "Content-Type": "application/octet-stream"})
    try:
        with urllib.request.urlopen(r, timeout=300, context=TLS) as a:
            return a.status, a.read()
    except urllib.error.HTTPError as e:
        return e.code, e.read()
    except OSError as e:
        return 0, repr(e).encode()


def bucket():
    if not os.environ.get("S3_BUCKET"):
        return None
    import s3
    return s3.S3()


def save():
    for pod in PODS:
        s, d = ask(pod, "snapshot?streaming=true")
        if s == 200 and d[:4] == b"ZKSN":      # a server that does not work answers 200 too, with an explanation instead
            break
        print(f"{pod.split('.')[0]}: no backup from here: {s} {d[:150]!r}")
    else:
        raise SystemExit("no server gave a backup")
    name = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H%M%SZ")
    with open(f"{ROOT}/{name}.new", "wb") as f:
        f.write(d)
        f.flush()
        os.fsync(f.fileno())
    os.rename(f"{ROOT}/{name}.new", f"{ROOT}/{name}")
    print(f"backup {name}: {len(d)} bytes, from {pod.split('.')[0]}")
    b = bucket()
    if b:
        b.put(name, f"{ROOT}/{name}")
        there = b.list()
        if there.get(name) != len(d):
            raise SystemExit("the copy in the bucket is not complete")
        print(f"copied to {b.bucket}/{b.prefix}/{name}")
        for old in sorted(filter(NAME.match, there))[:-KEEP]:
            b.delete(old)
    if STAY:
        for old in sorted(filter(NAME.match, os.listdir(ROOT)))[:-KEEP]:
            os.remove(f"{ROOT}/{old}")


def restore():
    want, b, here = os.environ["RESTORE"], bucket(), sorted(filter(NAME.match, os.listdir(ROOT)))
    there = sorted(filter(NAME.match, b.list())) if b else []
    if want == "latest":
        if not here + there:
            raise SystemExit("there is no backup")
        want = max(here + there)
    if want in here:
        path = f"{ROOT}/{want}"
    elif want in there:
        path = "/tmp/restore"
        b.get(want, path)
    else:
        raise SystemExit(f"there is no backup {want}. There are: {' '.join(sorted(set(here + there))[-20:])}")
    with open(path, "rb") as f:
        data = f.read()
    if data[:4] != b"ZKSN":
        raise SystemExit(f"{want} is not a backup of ZooKeeper")
    for pod in PODS:      # first: do all of them work?
        s, d = ask(pod, "server_stats")
        if s != 200 or json.loads(d).get("error"):
            raise SystemExit(f"{pod} does not work, nothing was changed. All servers must run: {s} {d[:200]!r}")
    zxid = set()
    for pod in PODS:
        s, d = ask(pod, "restore", data)
        d = json.loads(d or b"{}")
        if s != 200 or d.get("error") or "last_zxid" not in d:
            raise SystemExit(f"{pod} did not take the backup: {s} {d}. Run this again until all servers have it")
        zxid.add(d["last_zxid"])
        print(f"{pod.split('.')[0]}: has the backup {want}")
    if len(zxid) != 1:
        raise SystemExit(f"the servers do not agree: {zxid}. Run this again")
    print("done. Now restart the programs that use ZooKeeper")


{"save": save, "restore": restore}[sys.argv[1]]()
