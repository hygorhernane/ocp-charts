"""Install on an empty database, update when the code is newer, fill the search index when it misses datasets."""
import fcntl
import json
import os
import sys
import time
import urllib.parse
import urllib.request

import psycopg2

import chart_lib as lib
from chart_lib import CODE, DATA, INSTALLING, RUNNING, STATE, VERSION, run, say

RUN = [sys.executable, '/scripts/run.py']
PY = [sys.executable]


def fail(text):
    say(text)
    sys.exit(1)


def wait(what, ready):
    n = 0
    while True:
        try:
            return ready()
        except (psycopg2.OperationalError, OSError) as error:
            if n % 10 == 0:
                say(f'waiting for {what}' + (f': {error}'.strip() if n else ''))
        if lib.stopping:
            sys.exit(143)
        n += 1
        time.sleep(3)


def solr(path):
    with urllib.request.urlopen(o['solr_url'] + path, timeout=10) as r:
        return json.load(r)


lib.on_stop()
o = lib.options()
lock = open(f'{DATA}/.chart-setup.lock', 'w')   # a Job of an earlier helm upgrade may still work
try:
    fcntl.flock(lock, fcntl.LOCK_EX | fcntl.LOCK_NB)
except BlockingIOError:
    say('waiting for another setup Job')
    fcntl.flock(lock, fcntl.LOCK_EX)
count = wait('the database', lib.tables)
wait('the search', lambda: solr('/admin/ping?wt=json'))
db = f"{os.environ['PGHOST']}/{os.environ['PGDATABASE']}"
known = lib.state()
ours = os.path.exists(INSTALLING) and open(INSTALLING).read() == db   # an install of this chart, in this database
interrupted = os.path.exists(RUNNING)                                 # an earlier Job stopped while it worked
if not count and known['fits']:
    fail('the data volume belongs to an installed site, but the database is empty. Restore the database, or use a new data volume for a new site')
if count and not lib.installed() and not ours:
    fail('the database has tables but no complete CKAN site; use an empty database')
if known['fits'] and lib.number(VERSION) < lib.number(known['version']):
    fail(f"the database belongs to CKAN {known['version']}; {VERSION} cannot work with it. Going back needs the backup from before the update")

fits = known['fits']
fresh = False
if ours or not count:
    if len(os.environ['ADMIN_PASSWORD']) < 8:
        fail('admin-password needs 8 characters or more')
    open(RUNNING, 'w').close()
    lib.write(INSTALLING, db)
    say(f'installing CKAN {VERSION}')
    if run(*RUN, 'ckan', 'db', 'upgrade') or run(*RUN, *PY, '/scripts/admin.py') or not lib.installed():
        fail('install failed; the next try goes on from here')
    fits, fresh = [CODE], True
elif CODE not in fits:
    if interrupted or run(*RUN, *PY, '/scripts/pending.py'):
        open(RUNNING, 'w').close()
        say(f'updating the database for CKAN {VERSION}; the site answers 503 until it is done')
        time.sleep(5)   # requests that are being served may finish
        if run(*RUN, 'ckan', 'db', 'upgrade') or run(*RUN, *PY, '/scripts/pending.py'):
            fail('update failed; the site stays closed. See the lines above, restore the backup if needed, and run the update again')
        fits = [CODE]
    else:
        say(f'CKAN {VERSION} needs no change of the database')
        fits = fits + [CODE]

want = lib.query("SELECT count(*) FROM package WHERE state = 'active'")[0][0]
q = urllib.parse.urlencode({'q': '*:*', 'fq': f"+site_id:\"{o.get('ckan.site_id', 'default')}\" +entity_type:package +state:active", 'rows': 0, 'wt': 'json'})
have = solr('/select?' + q)['response']['numFound']
if have < want or (VERSION != known['version'] and want):
    say(f'search index: {have} of {want} datasets; making it again')
    if run(*RUN, 'ckan', 'search-index', 'rebuild'):
        fail('the search index failed')
lib.write(STATE, json.dumps({'version': VERSION, 'fits': fits}))
lib.remove(INSTALLING)
lib.remove(RUNNING)
say('done')
