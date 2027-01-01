"""Backups: the database and the uploaded files. clean, dump (pg_dump, by the chart), keep: names the backup by its date, copies it to the bucket, deletes the
oldest. The way back: fetch, load.sh, files, then setup.py. Keys are never in a backup."""
import datetime
import hashlib
import json
import os
import re
import shutil
import sys
import tarfile
import time

import chart_lib as lib

S, ROOT = lib.settings(), '/backup'
KEEP, STAY = int(os.environ['KEEP']), os.environ['VOLUME'] == 'true'
NAME = re.compile(r'^\d{4}-\d\d-\d\dT\d{6}Z$')
PARTS = ('database.dump', 'files.tar')
FOLDERS = ('media', 'scripts')
os.umask(0o007)      # the database's own image may run as another user of the same group


def version():
    with open('/opt/netbox/netbox/release.yaml', encoding='utf-8') as f:
        return re.search(r'^version:\s*"?([^"\s]+)', f.read(), re.M)[1]


def number(v):
    return tuple(int(n) for n in re.findall(r'\d+', v)[:3])


def bucket(folder='', prefix=''):
    if not S['bucket']:
        return None
    import chart_bucket
    return chart_bucket.Bucket(folder, prefix)


def digest(file):
    with open(file, 'rb') as f:
        return hashlib.file_digest(f, 'sha256').hexdigest()


def here():
    return sorted(d for d in os.listdir(ROOT) if NAME.match(d) and os.path.exists(f'{ROOT}/{d}/list.json'))


def far(files):
    return sorted({k.split('/')[0] for k in files if NAME.match(k.split('/')[0]) and k.endswith('/list.json')})


def db(name):
    for n in range(20):
        try:
            return lib.connect(name)
        except Exception as error:
            why = str(error).strip().splitlines()[0]
            time.sleep(3)
    raise SystemExit(f'chart: stopped, nothing was changed: {why}')


def left_over():      # by a run that was stopped
    for d in ('new', 'restore', 'work'):
        shutil.rmtree(f'{ROOT}/{d}', ignore_errors=True)


def clean():
    left_over()
    c = db('netbox-backup')
    s = lib.state(c)
    if s['restoring'] or s['running'] or not s['fits']:
        raise SystemExit('chart: stopped: a backup is being put back' if s['restoring'] else 'chart: stopped: the setup Job works on the database, or has not ended')
    lib.say(f"{shutil.disk_usage(ROOT).free >> 20} MiB free, the database has {lib.rows(c, 'SELECT pg_database_size(current_database())')[0][0] >> 20} MiB")
    os.mkdir(f'{ROOT}/new')
    with open(f'{ROOT}/new/list.json', 'w', encoding='utf-8') as f:
        json.dump({'netbox': s['version'], 'address': S['hosts'][0], 'peppers': lib.fingerprint()}, f)


def pack(to):
    n = 0
    with tarfile.open(to, 'w') as tar:
        for folder in FOLDERS:
            if S['filesIn'] == 'bucket':
                b = bucket(f'live/{folder}')
                os.makedirs(f'{ROOT}/work', exist_ok=True)
                for k in sorted(b.list()):
                    b.get(k, f'{ROOT}/work/file')
                    tar.add(f'{ROOT}/work/file', f'{folder}/{k}')
                    n += 1
                shutil.rmtree(f'{ROOT}/work', ignore_errors=True)
                continue
            for d, _, files in os.walk(f'{lib.FILES}/{folder}'):
                for f in files:
                    try:
                        tar.add(f'{d}/{f}', os.path.relpath(f'{d}/{f}', lib.FILES))
                        n += 1
                    except FileNotFoundError:      # deleted just now
                        pass
    return n


def keep():
    new = f'{ROOT}/new'
    n = pack(f'{new}/files.tar')      # after the database: a file too many does no harm, one too few would
    with open(f'{new}/list.json', encoding='utf-8') as f:
        what = json.load(f)
    if os.path.getsize(f'{new}/database.dump') < 10000:
        raise SystemExit('chart: the copy of the database is empty')
    what['files'] = {f: {'size': os.path.getsize(f'{new}/{f}'), 'sha256': digest(f'{new}/{f}')} for f in PARTS}
    with open(f'{new}/list.json', 'w', encoding='utf-8') as f:
        json.dump(what, f)
    name = datetime.datetime.now(datetime.timezone.utc).strftime('%Y-%m-%dT%H%M%SZ')
    os.rename(new, f'{ROOT}/{name}')
    lib.say(f"backup {name} of NetBox {what['netbox']}: database {what['files']['database.dump']['size']} bytes, {n} uploaded files")
    b = bucket()
    if b:
        for f in (*PARTS, 'list.json'):      # the list last: a copy that broke off has none
            b.put(f'{name}/{f}', f'{ROOT}/{name}/{f}')
        there = b.list()
        wrong = [f for f, x in what['files'].items() if there.get(f'{name}/{f}') != x['size']]
        if wrong or f'{name}/list.json' not in there:
            raise SystemExit(f'chart: the copy in the bucket is not complete: {wrong}')
        lib.say(f'copied to the bucket: {b.name}/{b.folder}{name}')
        for old in far(there)[:-KEEP]:
            for k in sorted((k for k in there if k.startswith(old + '/')), key=lambda k: not k.endswith('list.json')):
                b.delete(k)
            lib.say('deleted in the bucket:', old)
    if STAY:
        for old in here()[:-KEEP]:
            shutil.rmtree(f'{ROOT}/{old}')
            lib.say('deleted on the volume:', old)


def fetch():
    c = db('netbox-restore')
    if lib.rows(c, "SELECT 1 FROM pg_stat_activity WHERE datname = current_database() AND application_name = 'netbox-gate' AND state_change > now() - interval '15 s'"):
        raise SystemExit(f"chart: stopped, nothing was changed: NetBox is running. First: {os.environ['STOP']}")
    for n in range(20):      # a Job that was killed is gone after half a minute
        busy = [r[0] for r in lib.rows(c, "SELECT DISTINCT application_name FROM pg_stat_activity WHERE datname = current_database() AND usename = current_user AND pid <> pg_backend_pid() "
                                          "AND application_name IN ('netbox-setup', 'netbox-setup-lock', 'netbox-restore', 'netbox-load', 'netbox-backup', 'pg_dump') ORDER BY 1")]
        if not busy:
            break
        if n == 0:
            lib.say('waiting, another Job works with the database:', *busy)
        time.sleep(3)
    else:
        raise SystemExit('chart: stopped, nothing was changed: another Job still works with the database')
    # What a pod left behind when it was killed together with its network.
    lib.rows(c, "SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE datname = current_database() AND usename = current_user AND application_name LIKE 'netbox-%%' AND pid <> pg_backend_pid()")
    left_over()
    want, b = os.environ['RESTORE'], bucket(prefix=os.environ['RESTORE_PREFIX'])
    there = b.list() if b else {}
    ok, away = [] if os.environ['RESTORE_PREFIX'] else here(), far(there)      # with restorePrefix only that folder counts
    if want == 'latest':
        if not ok + away:
            raise SystemExit('chart: there is no backup')
        want = max(ok + away)
    to = f'{ROOT}/restore'
    if want in ok:
        os.mkdir(to)
        for f in (*PARTS, 'list.json'):
            os.link(f'{ROOT}/{want}/{f}', f'{to}/{f}')
        lib.say(f'taking {want} from the volume')
    elif want in away:
        os.mkdir(to)
        for f in (*PARTS, 'list.json'):
            b.get(f'{want}/{f}', f'{to}/{f}')
        lib.say(f'taking {want} from the bucket, folder {b.folder}')
    else:
        raise SystemExit(f"chart: there is no backup {want}. There are: {' '.join(sorted(set(ok + away))[-20:])}")
    with open(f'{to}/list.json', encoding='utf-8') as f:
        what = json.load(f)
    for f in PARTS:
        if digest(f'{to}/{f}') != what['files'][f]['sha256']:
            raise SystemExit(f'chart: {f} is damaged: nothing was changed')
    if number(what['netbox']) > number(version()):
        raise SystemExit(f"chart: the backup belongs to NetBox {what['netbox']}, newer than this one ({version()}): nothing was changed")
    lib.say(f"complete and undamaged, of NetBox {what['netbox']}, {what['address']}")
    if not set(what['peppers'].items()) & set(lib.fingerprint().items()):
        lib.say('ATTENTION: the backup comes from an installation with another api-token-pepper. Everything comes back, but its API tokens will not work here. '
                'Put the old key into the Secret, also later, or make new tokens')


def files():
    n, tar_file = 0, f'{ROOT}/restore/files.tar'
    with tarfile.open(tar_file) as tar:
        if S['filesIn'] == 'bucket':
            os.makedirs(f'{ROOT}/work', exist_ok=True)
            for folder in FOLDERS:
                b, mine = bucket(f'live/{folder}'), set()
                old = b.list()
                for m in tar:
                    if m.isfile() and m.name.startswith(folder + '/'):
                        with open(f'{ROOT}/work/file', 'wb') as out:
                            shutil.copyfileobj(tar.extractfile(m), out)
                        k = m.name[len(folder) + 1:]
                        b.put(k, f'{ROOT}/work/file')
                        mine.add(k)
                        n += 1
                for k in set(old) - mine:
                    b.delete(k)
        else:
            new = f'{lib.FILES}/.new'
            shutil.rmtree(new, ignore_errors=True)
            os.makedirs(new)
            tar.extractall(new, filter='data')
            for folder in FOLDERS:
                os.makedirs(f'{new}/{folder}', exist_ok=True)
                n += sum(len(f) for _, _, f in os.walk(f'{new}/{folder}'))
                shutil.rmtree(f'{lib.FILES}/{folder}', ignore_errors=True)
                os.rename(f'{new}/{folder}', f'{lib.FILES}/{folder}')
            shutil.rmtree(new)
    lib.say(f'{n} uploaded files are back')
    c = db('netbox-restore')
    c.execute('SET client_min_messages = error')
    c.execute('DROP SCHEMA IF EXISTS chart_restore CASCADE')
    left_over()


lib.trust()
{'clean': clean, 'keep': keep, 'fetch': fetch, 'files': files}[sys.argv[1]]()
