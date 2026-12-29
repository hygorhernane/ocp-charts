"""Shared helpers. The image has no shell; child processes start directly."""
import json
import os
import signal
import subprocess
import sys
import time

import psycopg2

DATA = '/var/lib/odoo'
DB = os.environ['PGDATABASE']
CODE = os.environ['CHART_CODE']
FILESTORE = f'{DATA}/filestore/{DB}'
# RUNNING: the setup Job changes the database; web pods answer 503 (gate) and new pods wait.
# INSTALLING: the first install has not ended; it says 'settings' when only the settings are missing. STATE: the images that fit the database.
RUNNING, INSTALLING, STATE = (f'{DATA}/.chart-{n}' for n in ('running', 'installing', 'state.json'))
ODOO = [sys.executable, '/opt/odoo/src/odoo-bin']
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


def state():
    try:
        with open(STATE) as f:
            return json.load(f)
    except (OSError, ValueError):
        return {'fits': []}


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
        return cr.fetchall() if cr.description else []


def base_version():
    """None: no Odoo in the database. '': tables, but base is not installed. Otherwise the version of base."""
    if not query("SELECT to_regclass('public.ir_module_module')")[0][0]:
        return None
    r = query("SELECT latest_version FROM ir_module_module WHERE name = 'base' AND state IN ('installed', 'to upgrade')")
    return (r and r[0][0]) or ''


def run(*cmd):
    return subprocess.run(cmd, stdin=subprocess.DEVNULL).returncode


def environment():
    """Odoo's ORM as superuser, for the scripts that need it."""
    import contextlib
    import odoo
    from odoo.modules.registry import Registry
    from odoo.tools import config
    config.parse_config(['--no-http', '--max-cron-threads=0', '--log-level=warn'], setup_logging=True)

    @contextlib.contextmanager
    def cm():
        registry = Registry(DB)
        with registry.cursor() as cr:
            yield odoo.api.Environment(cr, odoo.api.SUPERUSER_ID, {})   # the commit also tells running pods what changed
    return cm()
