"""Removes old states of the content from the database, unless the site is closed for an update."""
import os
import runpy
import sys

import chart_lib as lib

if lib.closed(lib.state(lib.connect())):
    lib.say('the site is closed or being updated; next time')
    sys.exit(0)
os.environ['PGAPPNAME'] = 'plone-pack'
sys.argv = ['plone_image', 'pack']
runpy.run_module('plone_image', run_name='__main__')
