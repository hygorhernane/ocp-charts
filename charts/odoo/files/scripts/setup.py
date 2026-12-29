"""Install on an empty database, update modules when the image brings newer ones, then the chart's settings."""
import fcntl
import json
import os
import shutil
import subprocess
import sys
import time

import psycopg2
from lib import (CODE, DATA, DB, FILESTORE, INSTALLING, ODOO, RUNNING, STATE, base_version, on_stop, query, remove, run, say, site,
                 state, write)
import lib
from odoo.release import series

HERE = os.path.dirname(os.path.abspath(__file__))


def python(name):
    return run(sys.executable, f'{HERE}/{name}')


def odoo(*args):
    return run(*ODOO, 'server', '-d', DB, '--stop-after-init', '--no-http', '--max-cron-threads=0', '--workers=0', '--limit-memory-soft=0', '--limit-memory-hard=0', *args)


on_stop()
s = site()
lock = open(f'{DATA}/.chart-setup.lock', 'w')   # a Job of an earlier helm upgrade may still work
try:
    fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
except BlockingIOError:
    say('waiting for another setup Job')
    fcntl.flock(lock, fcntl.LOCK_EX)

tries = 0
while True:
    try:
        base = base_version()
        break
    except psycopg2.Error as e:
        if lib.stopping:
            sys.exit(143)
        if tries == 0:
            say('waiting for the database')
        elif tries % 10 == 9:
            say('database:', str(e).strip())
        tries += 1
        time.sleep(3)

# A setup pod that was killed, or lost its node, may leave a session that still holds locks. We hold the setup lock: end it.
for _ in query("SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE datname = current_database() "   # filter first, then end
               "AND usename = current_user AND application_name = 'odoo-setup' AND pid <> pg_backend_pid()"):
    say('ended a session that a dead setup Job left in the database')

fits = state()['fits']
stage = open(INSTALLING).read() if os.path.exists(INSTALLING) else ''
if stage == 'modules' and base is not None:
    # The file is made only when the database was empty, and removed when the first install has ended.
    say('an earlier install stopped half way: starting it again')
    query('DROP SCHEMA public CASCADE')
    query('CREATE SCHEMA public')
    shutil.rmtree(FILESTORE, ignore_errors=True)
    base = None
if base is None:
    if os.path.isdir(FILESTORE) and os.listdir(FILESTORE) and not stage:
        sys.exit('the database is empty, but the data volume holds the files of an earlier site: restore the database, or empty the volume')
    write(RUNNING, CODE)
    write(INSTALLING, 'modules')
    for ext in ('unaccent', 'pg_trgm'):   # faster and accent-free search
        try:
            query(f'CREATE EXTENSION IF NOT EXISTS {ext}')
        except psycopg2.Error as e:
            say(f'without the PostgreSQL extension {ext}:', str(e).strip().split('\n')[0])
    try:   # as Odoo does for its own databases: indexes may then use it
        query('ALTER FUNCTION unaccent(text) IMMUTABLE')
    except psycopg2.Error:
        say('this database user may not change unaccent(): searches work, without its indexes')
    say('installing')
    if rc := odoo('-i', ','.join(['base', 'web', *s['modules']]), f"--load-language={s['language']}"):
        sys.exit(f'install failed ({rc})')
    if not base_version():
        sys.exit('install failed: base is not installed')
    write(INSTALLING, 'settings')
    fits = []
elif base == '':
    sys.exit('the database has Odoo tables but no finished install; empty it and start again')
elif not base.startswith(series + '.'):
    sys.exit(f'the database belongs to Odoo {".".join(base.split(".")[:2])} and this image is {series}: a major upgrade needs '
             'a migration of the database first (Odoo\'s upgrade service or OpenUpgrade)')
elif not os.path.isdir(FILESTORE):
    sys.exit(f'{FILESTORE} is missing: restore the data volume from your backup, or attachments are lost')

r = subprocess.run([sys.executable, f'{HERE}/plan.py'], stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, text=True)
if r.returncode:
    sys.exit('the modules could not be read')
plan = json.loads(r.stdout.strip().split('\n')[-1])
for key, text in (('gone', 'installed modules that are not in this image'), ('newer', 'modules that are newer in the database than in this image'),
                  ('unknown', 'odoo.modules has names this image does not know')):
    if plan[key]:
        sys.exit(f"{text}: {', '.join(plan[key])}")
if s['updateModules'] == 'all' and base is not None and not stage and CODE not in fits:
    plan['update'] = ['all']
changed = plan['update'] or plan['install']
if changed:
    say('; '.join(f"to {k}: {', '.join(plan[k])}" for k in ('update', 'install') if plan[k]))
    write(RUNNING, CODE)
    time.sleep(5)   # requests that are being served may finish
    args = [a for k, o in (('update', '-u'), ('install', '-i')) if plan[k] for a in (o, ','.join(plan[k]))]
    if rc := odoo(*args):
        sys.exit(f'update failed ({rc}); the site stays closed until an update succeeds, or helm rollback brings back an image that fits')
if rc := python('settings.py'):
    sys.exit(f'settings failed ({rc})')
# After an update only this image fits; without one, the images before it still do.
write(STATE, json.dumps({'fits': [CODE] if changed or base is None else [*(c for c in fits if c != CODE), CODE][-10:]}))
remove(INSTALLING)
remove(RUNNING)
say('done')
