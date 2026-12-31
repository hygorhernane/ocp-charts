"""Init step of the backend pods: wait until the setup Job has made the database fit this image."""
import sys
import time

import chart_lib as lib

lib.on_stop()
told = c = None
while not lib.stopping:
    try:
        c = c or lib.connect()
        s = lib.state(c)
        if not lib.closed(s):
            lib.say('the site is ready')
            sys.exit(0)
        if not s['running'] and s['fits'] and lib.number(lib.VERSION) < lib.number(s['version']):
            lib.say(f"the database belongs to Plone {s['version']}, newer than this image")
            sys.exit(1)
        now = 'waiting for the restore Job; if it failed, run it again' if s['restoring'] else 'waiting for the setup Job'
    except lib.psycopg2.Error as error:
        c, now = None, f'waiting for the database: {error}'.strip()
    if now != told:
        lib.say(now)
        told = now
    time.sleep(2)
sys.exit(143)
