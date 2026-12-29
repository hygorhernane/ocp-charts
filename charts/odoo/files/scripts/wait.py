"""Init step of the web and cron pods: wait until the setup Job has made the database fit this image."""
import os
import sys
import time

import psycopg2
from lib import CODE, INSTALLING, RUNNING, base_version, on_stop, say, state
import lib

on_stop()
last = None
while not lib.stopping:
    try:
        why = ('waiting for the setup Job' if os.path.exists(RUNNING) or os.path.exists(INSTALLING) or CODE not in state()['fits']
               else '' if base_version() else 'waiting for the install')
    except psycopg2.Error:
        why = 'waiting for the database'
    if not why:
        say('the site is ready')
        sys.exit(0)
    if why != last:
        say(why)
        last = why
    time.sleep(2)
sys.exit(143)
