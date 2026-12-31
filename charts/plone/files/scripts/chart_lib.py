"""Shared helpers. The chart keeps its state in the database itself, in a table of its own, so a pod needs no shared volume
and a restored backup brings the state that belongs to it."""
import importlib.metadata
import json
import os
import signal
import sys
import time

import psycopg2

CODE = os.environ['CHART_CODE']
VERSION = importlib.metadata.version('Products.CMFPlone')
SITE = 'Plone'
# fits: the images that may work with the database. running: the setup Job changes it, the site is closed.
# installing: the first install has not ended. restoring: a backup is being loaded, or that broke off.
EMPTY = {'fits': [], 'version': '0', 'running': False, 'installing': False, 'restoring': False}
stopping = False


def say(*text):
    print(time.strftime('%H:%M:%S'), *text, file=sys.stderr, flush=True)


def on_stop():
    def stop(*_):
        global stopping
        stopping = True
    signal.signal(signal.SIGTERM, stop)
    signal.signal(signal.SIGINT, stop)


def site():
    with open('/config/site.json') as f:
        return json.load(f)


def connect(name='plone-chart'):
    c = psycopg2.connect(connect_timeout=5, application_name=name)   # settings: the PG* variables
    c.autocommit = True
    # When this pod is killed with its network, the server notices after half a minute, not after hours, and gives its locks back.
    query(c, 'SET tcp_keepalives_idle = 15; SET tcp_keepalives_interval = 5; SET tcp_keepalives_count = 3')
    try:   # the same for an answer that was on its way
        query(c, 'SET tcp_user_timeout = 30000')
    except psycopg2.Error:   # only a server on Linux knows it
        pass
    return c


def query(c, sql, args=()):
    with c.cursor() as cr:
        cr.execute(sql, args)
        return cr.fetchall() if cr.description else []


def state(c):
    known, restoring = query(c, "SELECT to_regclass('chart_state') IS NOT NULL, to_regclass('chart_restore.running') IS NOT NULL")[0]
    if restoring or not known:
        return {**EMPTY, 'restoring': restoring}
    row = query(c, 'SELECT state FROM chart_state')
    return {**EMPTY, **(row[0][0] if row else {})}


def write(c, **changes):
    s = {**state(c), **changes}
    query(c, 'CREATE TABLE IF NOT EXISTS chart_state (id int PRIMARY KEY DEFAULT 1 CHECK (id = 1), state jsonb NOT NULL)')
    query(c, 'INSERT INTO chart_state (state) VALUES (%s) ON CONFLICT (id) DO UPDATE SET state = excluded.state', (json.dumps(s),))
    return s


def closed(s):
    return s['running'] or CODE not in s['fits']


def number(version):
    from packaging.version import Version
    return Version(version)
