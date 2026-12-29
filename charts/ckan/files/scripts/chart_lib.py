"""Shared helpers."""
import importlib.metadata
import json
import os
import signal
import subprocess
import sys
import time

import psycopg2

DATA = '/var/lib/ckan'
CODE = os.environ['CHART_CODE']
VERSION = importlib.metadata.version('ckan')
INI = '/tmp/ckan/ckan.ini'
# RUNNING: the setup Job changes the database; web pods answer 503 (gate.py) and new pods wait.
# INSTALLING: the first install has not ended; it names the database. STATE: the code that fits the database.
RUNNING, INSTALLING, STATE = (f'{DATA}/.chart-{n}' for n in ('running', 'installing', 'state.json'))
stopping = False


def say(*text):
    print(time.strftime('%H:%M:%S'), *text, file=sys.stderr, flush=True)


def on_stop():
    def stop(*_):
        global stopping
        stopping = True
    signal.signal(signal.SIGTERM, stop)
    signal.signal(signal.SIGINT, stop)


def options():
    with open('/config/ckan.json') as f:
        return json.load(f)


def site():
    with open('/config/site.json') as f:
        return json.load(f)


def state():
    try:
        with open(STATE) as f:
            return json.load(f)
    except (OSError, ValueError):
        return {'fits': [], 'version': '0'}


def closed():
    return os.path.exists(RUNNING) or CODE not in state()['fits']


def write(path, text):
    with open(path + '.new', 'w') as f:
        f.write(text)
        f.flush()
        os.fsync(f.fileno())
    os.replace(path + '.new', path)


def remove(path):
    if os.path.exists(path):
        os.unlink(path)


def query(sql, args=()):
    with psycopg2.connect(connect_timeout=5) as c, c.cursor() as cr:   # settings: the PG* variables
        cr.execute(sql, args)
        return cr.fetchall()


def tables():
    return query("SELECT count(*) FROM pg_tables WHERE schemaname = 'public'")[0][0]


def installed():
    """CKAN's tables and an administrator of our own (CKAN makes one more by itself, named like the site id)."""
    if not query("SELECT to_regclass('public.alembic_version') IS NOT NULL AND to_regclass('public.\"user\"') IS NOT NULL")[0][0]:
        return False
    return query('SELECT count(*) FROM "user" WHERE sysadmin AND state = %s AND name <> %s', ('active', options().get('ckan.site_id', 'default')))[0][0] > 0


def run(*cmd):
    return subprocess.run(cmd, stdin=subprocess.DEVNULL).returncode


def number(version):
    from packaging.version import Version
    return Version(version)
