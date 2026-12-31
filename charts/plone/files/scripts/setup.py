"""Makes the site in an empty database, updates it when the code is newer, applies add-ons, settings and mail. Also the last step of a restore."""
import os
import sys
import time

import chart_lib as lib
from chart_lib import CODE, SITE, VERSION, say

os.environ['PGAPPNAME'] = 'plone-setup'
want = lib.site()


def fail(text):
    say(text)
    sys.exit(1)


def database():
    n = 0
    while True:
        try:
            return lib.connect('plone-setup-lock')
        except lib.psycopg2.OperationalError as error:
            if n % 10 == 0:
                say(f'waiting for the database: {error}'.strip())
        if lib.stopping:
            sys.exit(143)
        n += 1
        time.sleep(3)


lib.on_stop()
c = database()
if not lib.query(c, "SELECT pg_try_advisory_lock(hashtext('plone-chart-setup'))")[0][0]:   # a Job of an earlier helm upgrade may still work
    say('waiting for another setup Job')
    lib.query(c, "SELECT pg_advisory_lock(hashtext('plone-chart-setup'))")
# A Job that was killed can leave a session that still holds locks. Nobody else works now: this one has the lock.
lib.query(c, "SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE datname = current_database() AND usename = current_user "
             "AND application_name = 'plone-setup' AND pid <> pg_backend_pid()")
s = lib.state(c)
if s['restoring']:
    fail('a backup was being loaded and that did not end: run the restore Job again')
tables = lib.query(c, "SELECT count(*) FROM pg_tables WHERE schemaname = ANY (current_schemas(false)) AND tablename <> 'chart_state'")[0][0]
if s['fits'] and not tables:
    fail('the database lost its content but the state of the site is still there. Restore the backup, or use an empty database for a new site')
if tables and not s['fits'] and not s['installing']:
    fail('the database has tables that this chart did not make; use an empty database')
if s['fits'] and lib.number(VERSION) < lib.number(s['version']):
    fail(f"the database belongs to Plone {s['version']}; {VERSION} cannot work with it. Going back needs the backup from before the update")
if not s['fits'] and len(os.environ['ADMIN_PASSWORD']) < 8:
    fail('admin-password needs 8 characters or more')
if s['running'] and CODE in s['fits']:   # an update to another image broke off, or the backup is from that moment. An update changes everything in one step or nothing
    s = lib.write(c, running=False)
if not s['fits']:
    s = lib.write(c, installing=True, running=True)
    say(f'installing Plone {VERSION}')

import transaction   # noqa: E402
from ZODB.POSException import ConflictError   # noqa: E402
from zope.component.hooks import setSite   # noqa: E402
import demo   # noqa: E402
import plone_image   # noqa: E402
import settings   # noqa: E402

app = plone_image.database()
if not s['fits'] and SITE not in app.objectIds():
    plone_image.create_site(app, {
        'site_id': SITE, 'title': want['title'], 'description': want['description'], 'default_language': want['language'],
        'portal_timezone': want['timezone'], 'setup_content': want['exampleContent'] and not want['demo'],
    }, 'volto', want['adminUser'], os.environ['ADMIN_PASSWORD'], want['adminEmail'])
    transaction.commit()
    say('the site is made')
site = app[SITE]
setSite(site)
if want['demo'] and not demo.made(site):
    if s['fits']:
        say('the example portal is only made together with a new site; this site stays as it is')
    else:
        demo.fill(site, want['timezone'], bool(want['smtp']))
        transaction.commit()
        say('the example portal is filled')

if s['fits'] and CODE not in s['fits']:
    if s['running'] or plone_image.pending(site):   # running: an earlier Job stopped while it worked
        say(f'updating the site for Plone {VERSION}; it is closed until this is done')
        s = lib.write(c, running=True)
        transaction.abort()
        time.sleep(6)   # the backend pods see it within a second and finish what they serve (gate.py)
        app._p_jar.sync()
        try:
            plone_image.upgrade_site(site)
            transaction.commit()
        except Exception:
            transaction.abort()
            import traceback
            traceback.print_exc()
            fail('update failed, nothing was changed; the site stays closed. See the lines above and run the update again, or go back to the image from before')
        s = lib.write(c, fits=[CODE], version=VERSION, running=False)
    else:
        say(f'Plone {VERSION} needs no change of the content')
        s = lib.write(c, fits=s['fits'] + [CODE], version=VERSION)

for attempt in range(1, 6):   # people may be changing the same objects
    try:
        app._p_jar.sync()
        settings.apply(site, want)
        transaction.commit()
        break
    except ConflictError:
        transaction.abort()
        say('somebody changed the same settings; trying again')
        time.sleep(attempt)
    except settings.Wrong as error:
        transaction.abort()
        fail(f'{error}. Correct the values and run helm upgrade again')
else:
    fail('the settings could not be written')
if s['installing'] or not s['fits']:
    lib.write(c, fits=[CODE], version=VERSION, running=False, installing=False)
say('done')
if os.environ.get('AFTER_RESTORE'):
    say('the backup is back. Now: kubectl', os.environ['AFTER_RESTORE'])
