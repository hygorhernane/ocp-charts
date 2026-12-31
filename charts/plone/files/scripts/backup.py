"""Backups of the database, which holds the whole site. clean, dump (pg_dump, by the chart), then keep: names the backup by its date, copies
it to the bucket, deletes the oldest. The way back: fetch, load (pg_restore, by the chart), then setup.py."""
import datetime
import hashlib
import json
import os
import re
import shutil
import sys
import time

import chart_lib as lib

ROOT, KEEP, STAY = '/backup', int(os.environ['KEEP']), os.environ['VOLUME'] == 'true'
os.umask(0o007)   # the database's own image may run as another user of the same group
NAME = re.compile(r'^\d{4}-\d\d-\d\dT\d{6}Z$')
DUMP = 'database.dump'


def bucket():
    if not os.environ.get('S3_BUCKET'):
        return None
    import s3
    return s3.S3()


def digest(file):
    with open(file, 'rb') as f:
        return hashlib.file_digest(f, 'sha256').hexdigest()


def here():
    return sorted(d for d in os.listdir(ROOT) if NAME.match(d) and os.path.exists(f'{ROOT}/{d}/list.json'))


def far(files):
    return sorted({k.split('/')[0] for k in files if NAME.match(k.split('/')[0]) and k.endswith('/list.json')})


def left_over():   # by a run that was stopped
    for d in ('new', 'restore'):
        shutil.rmtree(f'{ROOT}/{d}', ignore_errors=True)


def clean():
    left_over()
    s = lib.state(lib.connect('plone-backup'))
    if s['restoring'] or s['installing'] or not s['fits']:
        raise SystemExit('stopped: the site is being restored' if s['restoring'] else 'stopped: there is no finished site in the database yet')
    free = shutil.disk_usage(ROOT).free
    lib.say(f'{free >> 20} MiB free, the database has {lib.query(lib.connect("plone-backup"), "SELECT pg_database_size(current_database())")[0][0] >> 20} MiB')
    os.mkdir(f'{ROOT}/new')
    with open(f'{ROOT}/new/list.json', 'w', encoding='utf-8') as f:
        json.dump({'plone': s['version'], 'site': os.environ['CHART_URL']}, f)


def keep():
    new = f'{ROOT}/new'
    with open(f'{new}/list.json', encoding='utf-8') as f:
        what = json.load(f)
    size = os.path.getsize(f'{new}/{DUMP}')
    what['files'] = {DUMP: {'size': size, 'sha256': digest(f'{new}/{DUMP}')}}
    with open(f'{new}/list.json', 'w', encoding='utf-8') as f:
        json.dump(what, f)
    name = datetime.datetime.now(datetime.timezone.utc).strftime('%Y-%m-%dT%H%M%SZ')
    os.rename(new, f'{ROOT}/{name}')
    lib.say(f'backup {name} of Plone {what["plone"]}: {size} bytes')
    b = bucket()
    if b:
        for f in (DUMP, 'list.json'):   # the list last: a copy that broke off has none
            b.put(f'{name}/{f}', f'{ROOT}/{name}/{f}')
        there = b.list()
        if there.get(f'{name}/{DUMP}') != size or f'{name}/list.json' not in there:
            raise SystemExit('the copy in the bucket is not complete')
        lib.say(f'copied to the bucket: {b.bucket}/{b.prefix}/{name}')
        for old in far(there)[:-KEEP]:
            for k in sorted((k for k in there if k.startswith(old + '/')), key=lambda k: not k.endswith('list.json')):
                b.delete(k)
            lib.say('deleted in the bucket:', old)
    if STAY:
        for old in here()[:-KEEP]:
            shutil.rmtree(f'{ROOT}/{old}')
            lib.say('deleted on the volume:', old)


def fetch():
    c = lib.connect('plone-restore')
    if lib.query(c, "SELECT 1 FROM pg_stat_activity WHERE datname = current_database() AND application_name = 'plone-gate' AND state_change > now() - interval '15 s'"):
        raise SystemExit(f"stopped, nothing was changed: the site is running. First: kubectl scale deployment {os.environ['BACKEND']} --replicas=0")
    for n in range(20):   # a Job that was killed is gone after half a minute
        busy = [r[0] for r in lib.query(c, "SELECT DISTINCT application_name FROM pg_stat_activity WHERE datname = current_database() AND pid <> pg_backend_pid() "
                                           "AND (starts_with(application_name, 'plone-setup') OR application_name IN ('plone-pack', 'plone-restore', 'pg_dump', 'pg_restore', 'plone-load')) ORDER BY 1")]
        if not busy:
            break
        if n == 0:
            lib.say('waiting, another Job works with the database:', *busy)
        time.sleep(3)
    else:
        raise SystemExit('stopped, nothing was changed: another Job still works with the database')
    # What a backend pod left behind when it was killed together with its network.
    lib.query(c, "SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE datname = current_database() AND application_name IN ('plone', 'plone-gate') AND usename = current_user")
    left_over()
    want, b = os.environ['RESTORE'], bucket()
    there = b.list() if b else {}
    ok, away = here(), far(there)
    if want == 'latest':
        if not ok + away:
            raise SystemExit('there is no backup')
        want = max(ok + away)
    to = f'{ROOT}/restore'
    if want in ok:
        os.mkdir(to)
        for f in ('list.json', DUMP):
            os.link(f'{ROOT}/{want}/{f}', f'{to}/{f}')
        lib.say(f'restoring {want} from the volume')
    elif want in away:
        os.mkdir(to)
        for f in ('list.json', DUMP):
            b.get(f'{want}/{f}', f'{to}/{f}')
        lib.say(f'restoring {want} from the bucket')
    else:
        raise SystemExit(f"there is no backup {want}. There are: {' '.join(sorted(set(ok + away))[-20:])}")
    with open(f'{to}/list.json', encoding='utf-8') as f:
        what = json.load(f)
    if digest(f'{to}/{DUMP}') != what['files'][DUMP]['sha256']:
        raise SystemExit(f'{DUMP} is damaged: nothing was changed')
    if lib.number(what['plone']) > lib.number(lib.VERSION):
        raise SystemExit(f"the backup belongs to Plone {what['plone']}, newer than this image ({lib.VERSION}): nothing was changed")
    lib.say(f"complete and undamaged, of Plone {what['plone']}, site {what['site']}")


{'clean': clean, 'keep': keep, 'fetch': fetch}[sys.argv[1]]()
