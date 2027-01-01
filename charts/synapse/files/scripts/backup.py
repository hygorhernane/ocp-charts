"""Backups of the database and of the pictures and files that people sent.
clean, dump (pg_dump, by the chart), keep: the way there. fetch, load (psql, by the chart), place: the way back.

A backup is a folder with the date as its name: database.dump, media.gz (which files belong to it) and list.json. The files themselves are kept
once for all backups, in the folder media, named after their own checksum. So a new backup copies only what is new."""
import contextlib
import datetime
import gzip
import hashlib
import json
import os
import re
import shutil
import sys
import time

import chart

ROOT, MEDIA, STAGE = "/backup", "/data/media_store", "/data/restore"
KEEP, STAY = int(os.environ["KEEP"]), os.environ["VOLUME"] == "true"
NAME = re.compile(r"^\d{4}-\d\d-\d\dT\d{6}Z$")
SKIP = {"url_cache", "url_cache_thumbnails", "lost+found"}      # pictures of links: Synapse gets them again
DAY = 86400


def bucket():
    if not os.environ.get("S3_BUCKET"):
        return None
    import s3
    return s3.S3()


def digest(file):
    with open(file, "rb") as f:
        return hashlib.file_digest(f, "sha256").hexdigest()


def pool(sha):
    return f"media/{sha[:2]}/{sha}"


def files(top):
    """Every file of the media store: {path: (size, time)}."""
    out = {}
    for d, names, there in os.walk(top):
        if d == top:
            names[:] = [n for n in names if n not in SKIP]
        for n in there:
            try:
                s = os.stat(f"{d}/{n}")
            except FileNotFoundError:      # deleted while we were looking
                continue
            out[os.path.relpath(f"{d}/{n}", top)] = (s.st_size, s.st_mtime_ns)
    return out


def write_list(file, media):
    with gzip.open(file, "wt", encoding="utf-8", compresslevel=6) as f:
        for path, (size, when, sha) in sorted(media.items()):
            f.write(f"{sha} {size} {when} {path}\n")


def read_list(file):
    out = {}
    with gzip.open(file, "rt", encoding="utf-8") as f:
        for line in f:
            sha, size, when, path = line.rstrip("\n").split(" ", 3)
            if path.startswith("/") or ".." in path.split("/") or not re.fullmatch(r"[0-9a-f]{64}", sha):
                raise SystemExit("media.gz is damaged: nothing was changed")
            out[path] = (int(size), int(when), sha)
    return out


def here():
    return sorted(d for d in os.listdir(ROOT) if NAME.match(d) and os.path.exists(f"{ROOT}/{d}/list.json"))


def far(there):
    return sorted({k.split("/")[0] for k in there if NAME.match(k.split("/")[0]) and k.endswith("/list.json")})


def clean():      # what an earlier run left behind
    for d in ("new", "restore", "lists"):
        shutil.rmtree(f"{ROOT}/{d}", ignore_errors=True)


def identity():
    db = chart.database()
    s = chart.states(db)
    db.close()
    return {"server-name": s["server-name"], "signing-key": s["signing-key"]}


# --- the way there

def keep():
    new, b = f"{ROOT}/new", bucket()
    if os.path.getsize(f"{new}/database.dump") < 10000:
        raise SystemExit("the copy of the database is empty")
    there = b.list() if b else {}
    ok, away = here(), far(there)
    before = {}
    if ok:
        before = read_list(f"{ROOT}/{ok[-1]}/media.gz")
    elif away:
        b.get(f"{away[-1]}/media.gz", f"{new}/before.gz")
        before = read_list(f"{new}/before.gz")
        os.remove(f"{new}/before.gz")
    # The files after the database: one that came in between is then only a file too much, never one that is missing.
    media, copied, sent = {}, 0, 0
    for path, (size, when) in files(MEDIA).items():
        old = before.get(path)
        sha = old[2] if old and old[:2] == (size, when) else None
        on_volume, in_bucket = bool(sha) and os.path.exists(f"{ROOT}/{pool(sha)}"), bool(sha) and there.get(pool(sha)) == size
        if not sha or (STAY and not on_volume) or (b and not in_bucket):
            part = f"{new}/part"
            try:
                shutil.copyfile(f"{MEDIA}/{path}", part)
            except FileNotFoundError:
                continue
            size, sha = os.path.getsize(part), digest(part)      # of the copy: the file may still have been growing
            if b and there.get(pool(sha)) != size:
                b.put(pool(sha), part)
                there[pool(sha)] = size
                sent += 1
            if STAY and not os.path.exists(f"{ROOT}/{pool(sha)}"):
                os.makedirs(os.path.dirname(f"{ROOT}/{pool(sha)}"), exist_ok=True)
                os.replace(part, f"{ROOT}/{pool(sha)}")
                copied += 1
        media[path] = (size, when, sha)
    if os.path.exists(f"{new}/part"):
        os.remove(f"{new}/part")
    write_list(f"{new}/media.gz", media)
    inside = {f: {"size": os.path.getsize(f"{new}/{f}"), "sha256": digest(f"{new}/{f}")} for f in ("database.dump", "media.gz")}
    total = sum(m[0] for m in media.values())
    with open(f"{new}/list.json", "w", encoding="utf-8") as f:
        json.dump({"app": os.environ["APP"], **identity(), "files": inside, "media": {"files": len(media), "bytes": total}}, f)
    name = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H%M%SZ")
    os.rename(new, f"{ROOT}/{name}")
    print(f"backup {name}: database {inside['database.dump']['size']} bytes, media {len(media)} files with {total} bytes")
    if b:
        for f in ("database.dump", "media.gz", "list.json"):      # the list last: a copy that broke off has none
            if f == "list.json":
                there = b.list()
                wrong = [x for x, y in inside.items() if there.get(f"{name}/{x}") != y["size"]] + [p for p, m in media.items() if there.get(pool(m[2])) != m[0]]
                if wrong:
                    raise SystemExit(f"the copy in the bucket is not complete: {wrong[:5]}")
            b.put(f"{name}/{f}", f"{ROOT}/{name}/{f}")
        there = b.list()
        print(f"copied to {b.bucket}/{b.prefix}/{name}; {sent} media files were new there")
        for old in far(there)[:-KEEP]:
            for k in sorted((k for k in there if k.startswith(old + "/")), key=lambda k: not k.endswith("list.json")):
                b.delete(k)
                del there[k]
            print("deleted in the bucket:", old)
        needed = set()
        os.makedirs(f"{ROOT}/lists", exist_ok=True)
        for d in far(there):
            b.get(f"{d}/media.gz", f"{ROOT}/lists/{d}")
            needed |= {pool(m[2]) for m in read_list(f"{ROOT}/lists/{d}").values()}
        gone = [k for k in there if k.startswith("media/") and k not in needed and b.age(k) > DAY]
        for k in gone:
            b.delete(k)
        if gone:
            print(f"deleted in the bucket: {len(gone)} media files that no backup needs any more")
    if STAY:
        print(f"{copied} media files were new on the volume")
        for old in here()[:-KEEP]:
            shutil.rmtree(f"{ROOT}/{old}")
            print("deleted on the volume:", old)
        needed = {m[2] for d in here() for m in read_list(f"{ROOT}/{d}/media.gz").values()}
        gone = [f"{ROOT}/media/{p}" for p, (_, when) in files(f"{ROOT}/media").items() if p.split("/")[-1] not in needed and time.time() - when / 1e9 > DAY] if os.path.isdir(f"{ROOT}/media") else []
        for p in gone:
            os.remove(p)
        if gone:
            print(f"deleted on the volume: {len(gone)} media files that no backup needs any more")
    else:
        shutil.rmtree(f"{ROOT}/{name}")
    clean()


# --- the way back

def running():
    db = chart.database()
    db.autocommit = True
    for i in range(14):
        if chart.call("GET", "/health", timeout=5)[0]:
            return True
        with db.cursor() as c:      # also one that is only starting
            c.execute("select count(*) from pg_stat_activity where datname = current_database() and application_name = 'synapse'")
            if not c.fetchone()[0]:
                db.close()
                return False
        if i == 0:
            print("waiting: the database still has connections of Synapse. A pod that was killed leaves them open for up to two minutes", flush=True)
        time.sleep(10)
    return True


def fetch():
    if running():
        raise SystemExit(f"stopped, nothing was changed: Synapse is running. First: kubectl scale statefulset {os.environ['NAME']} --replicas=0")
    clean()
    unfinished = os.path.exists(f"{STAGE}/loading")      # database and media do not fit together until a restore went through
    shutil.rmtree(f"{STAGE}/media" if unfinished else STAGE, ignore_errors=True)
    want, b = os.environ["RESTORE"], bucket()
    there = b.list() if b else {}
    ok, away = here(), far(there)
    if want == "latest":
        if not ok + away:
            raise SystemExit("there is no backup")
        want = max(ok + away)
    if want not in ok + away:
        raise SystemExit(f"there is no backup {want}. There are: {' '.join(sorted(set(ok + away))[-20:])}")
    to, near = f"{ROOT}/restore", want in ok
    os.mkdir(to)
    for f in ("list.json", "database.dump", "media.gz"):
        os.link(f"{ROOT}/{want}/{f}", f"{to}/{f}") if near else b.get(f"{want}/{f}", f"{to}/{f}")
    print(f"restoring {want} from the {'volume' if near else 'bucket'}")
    with open(f"{to}/list.json", encoding="utf-8") as f:
        what = json.load(f)
    for f, x in what["files"].items():
        good = digest(f"{to}/{f}") == x["sha256"]
        if not good and near and want in away:
            print(f"{f} is damaged on the volume: taking it from the bucket")
            os.remove(f"{to}/{f}")
            b.get(f"{want}/{f}", f"{to}/{f}")
            good = digest(f"{to}/{f}") == x["sha256"]
        if not good:
            raise SystemExit(f"{f} is damaged: nothing was changed. Name an older backup in backup.restore. There are: {' '.join(sorted(set(ok + away))[-20:])}")
    me = identity()
    if what["server-name"] != me["server-name"]:
        raise SystemExit(f"stopped, nothing was changed: this backup is of the server {what['server-name']}, and this one is {me['server-name']}")
    if what["signing-key"] != me["signing-key"] and os.environ["ADOPT"] != "true":
        raise SystemExit("stopped, nothing was changed: this backup was made with another signing key. Put that key into the Secret first, from your safe copy")
    # Media: what is on the volume already stays, the rest is laid beside it and checked, before anything is changed.
    media, have = read_list(f"{to}/media.gz"), files(MEDIA) if os.path.isdir(MEDIA) else {}
    need = {p: m for p, m in media.items() if p not in have or have[p][0] != m[0] or digest(f"{MEDIA}/{p}") != m[2]}
    size, free = sum(m[0] for m in need.values()), shutil.disk_usage("/data").free
    if size > free:
        raise SystemExit(f"stopped, nothing was changed: {size} bytes of media are needed, and only {free} are free on the media volume")
    bad = []
    for p, m in need.items():
        out, src, good = f"{STAGE}/media/{p}", pool(m[2]), False
        os.makedirs(os.path.dirname(out), exist_ok=True)
        if STAY and os.path.exists(f"{ROOT}/{src}"):
            shutil.copyfile(f"{ROOT}/{src}", out)
            good = digest(out) == m[2]
        if not good and src in there:
            b.get(src, out)
            good = digest(out) == m[2]
        if not good:
            bad.append(p)
            with contextlib.suppress(FileNotFoundError):
                os.remove(out)
    if bad:
        print(f"{len(bad)} media files are missing or damaged in this backup:", *bad[:20], sep="\n  ")
        if os.environ["INCOMPLETE"] != "true":
            shutil.rmtree(f"{STAGE}/media" if unfinished else STAGE, ignore_errors=True)
            raise SystemExit("nothing was changed. To restore everything else: backup.restoreIncomplete=true")
    os.makedirs(STAGE, exist_ok=True)
    for mark in ["loading"] + ["unfinished"] * unfinished:      # from here on Synapse does not start until the restore is through
        with open(f"{STAGE}/{mark}", "w", encoding="utf-8") as f:
            f.write(want)
    print(f"{'the database is' if bad else 'complete,'} undamaged and of this server, made by {what['app']}; this is {os.environ['APP']}. {len(need) - len(bad)} of {len(media)} media files are not here and were fetched")


def place():
    media, moved = read_list(f"{ROOT}/restore/media.gz"), 0
    for p, m in media.items():
        if os.path.exists(f"{STAGE}/media/{p}"):
            os.makedirs(os.path.dirname(f"{MEDIA}/{p}"), exist_ok=True)
            os.replace(f"{STAGE}/media/{p}", f"{MEDIA}/{p}")
            moved += 1
        with contextlib.suppress(PermissionError, FileNotFoundError):
            os.utime(f"{MEDIA}/{p}", ns=(m[1], m[1]))      # so that the next backup knows them without reading them
    extra = [p for p in files(MEDIA) if p not in media]      # sent after this backup: no message knows them any more
    for p in extra:
        os.remove(f"{MEDIA}/{p}")
    shutil.rmtree(STAGE)
    clean()
    print(f"media are back: {sum(os.path.exists(f'{MEDIA}/{p}') for p in media)} files, {moved} of them from the backup, {len(extra)} newer ones removed. Now: kubectl scale statefulset {os.environ['NAME']} --replicas=1")


{"clean": clean, "keep": keep, "fetch": fetch, "place": place}[sys.argv[1]]()
