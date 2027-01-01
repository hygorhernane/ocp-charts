"""Makes NetBox's tables in an empty database, or brings them up to this image; the first administrator; the rights of the groups. Also the last step
of a restore. While tables change, NetBox is closed: the pods look at the state in the database (chart_lib.py)."""
import os
import subprocess
import sys
import time

import chart_lib as lib
from chart_lib import CODE, say

os.environ['PART'] = 'netbox-setup'
S = lib.settings()
lib.on_stop()
lib.trust()


def fail(text):
    say(text)
    sys.exit(1)


def wait(what, get):
    n = 0
    while True:
        try:
            return get()
        except Exception as error:
            if n % 10 == 0:
                say(f'waiting for {what}: {error}'.strip().splitlines()[0])
        if lib.stopping:
            sys.exit(143)
        n += 1
        time.sleep(3)


def at_work():
    """Sessions of other pods that do something, and workers that have not finished."""
    return lib.rows(c, "SELECT application_name, count(*) FROM pg_stat_activity WHERE datname = current_database() AND usename = current_user AND "
                       "(application_name = 'netbox-worker' OR application_name = 'netbox-web' AND state <> 'idle') GROUP BY 1 ORDER BY 1")


c = wait('the database', lambda: lib.connect('netbox-setup-lock'))
if not lib.rows(c, "SELECT pg_try_advisory_lock(hashtext('netbox-chart-setup'))")[0][0]:      # the Job of an earlier helm upgrade may still work
    say('waiting for another setup Job')
    lib.rows(c, "SELECT pg_advisory_lock(hashtext('netbox-chart-setup'))")
# A Job that was killed can leave a session that still holds locks. Nobody else works now: this one has the lock.
lib.rows(c, "SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE datname = current_database() AND usename = current_user AND application_name = 'netbox-setup' AND pid <> pg_backend_pid()")
s = lib.state(c)
if s['restoring']:
    fail('a backup was being put back and that did not end: run the restore Job again')
tables = lib.rows(c, "SELECT count(*) FROM pg_tables WHERE schemaname = ANY (current_schemas(false)) AND tablename <> 'chart_state'")[0][0]
if s['fits'] and not tables:
    fail('the database lost its content but the state of the installation is still there. Put a backup back, or use an empty database')
if tables and not s['fits'] and not s['installing']:
    known = lib.rows(c, "SELECT to_regclass('django_migrations') IS NOT NULL AND to_regclass('dcim_device') IS NOT NULL")[0][0]
    if not S['adopt'] or not known:
        fail('the database has tables that this chart did not make. ' + ('It is the database of another NetBox: make a copy of it, then set netbox.adoptDatabase=true once' if known else 'Use an empty database'))
    say('taking over the database of another NetBox')
    s = lib.write(c, fits=['another NetBox'])
if not s['fits']:
    s = lib.write(c, installing=True, running=True)
    say('a new installation')
wait('the queue server', lambda: lib.cache().ping())

import django      # noqa: E402

sys.path.insert(0, '/opt/netbox/netbox')
os.environ['DJANGO_SETTINGS_MODULE'] = 'netbox.settings'
django.setup()
from django.conf import settings      # noqa: E402
from django.db import connection      # noqa: E402
from django.db.migrations.executor import MigrationExecutor      # noqa: E402

version = settings.RELEASE.full_version
x = MigrationExecutor(connection)
last = {app: name for app, name in x.loader.graph.leaf_nodes()}
newer = [f'{app}.{name}' for app, name in s['last'].items() if app in last and (app, name) not in x.loader.disk_migrations and (app, name) not in x.loader.graph.nodes]
if newer:
    fail(f"the database belongs to NetBox {s['version']}, which is newer: {version} cannot work with it ({newer[0]}). Going back needs the backup from before the update")
pending = x.migration_plan(x.loader.graph.leaf_nodes())
connection.close()
if s['running'] and CODE in s['fits'] and not pending:      # an update to another image broke off before it changed anything
    s = lib.write(c, running=False)
if pending:
    if not s['installing']:
        say(f"updating the database from {s['version'] or 'an unknown version'} to {version}: {len(pending)} changes. NetBox is closed until this is done")
        s = lib.write(c, running=True)
        time.sleep(5)      # the pods see it within a second
        until = time.monotonic() + int(os.environ['WORKER_SECONDS']) + 30
        while (busy := at_work()) and time.monotonic() < until and not lib.stopping:
            say('waiting for', *(f'{n} ({k})' for n, k in busy))
            time.sleep(5)
        lib.rows(c, "SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE datname = current_database() AND usename = current_user AND application_name IN ('netbox-worker', 'netbox-web')")
    r = subprocess.run([sys.executable, '/opt/netbox/netbox/manage.py', 'upgrade', '--no-input', '--skip-static'])
    if r.returncode:
        fail('the update did not end. NetBox stays closed. See the lines above, then run helm upgrade again, or go back to the image and the backup from before')

from users.models import User      # noqa: E402

if s['installing'] and not User.objects.filter(is_superuser=True).exists():
    User.objects.create_superuser(S['admin']['username'], S['admin']['email'], lib.secret('keys/admin-password'))
    say(f"the administrator is made: {S['admin']['username']}")
import access      # noqa: E402

access.apply()
if S['demo']:
    import demo
    if s['installing']:
        demo.fill()
    elif not demo.made():
        say('the example network is only made in a new installation; this one stays as it is')
lib.write(c, fits=[CODE] if pending or s['installing'] else [*(f for f in s['fits'] if f != CODE)][-4:] + [CODE], version=version, last=last, running=False, installing=False)
say(f'done: NetBox {version}')
if os.environ.get('AFTER_RESTORE'):
    say('the backup is back. Now:', os.environ['AFTER_RESTORE'])
