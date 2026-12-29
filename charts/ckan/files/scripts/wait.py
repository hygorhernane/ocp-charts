"""Init step of the web and worker pods: wait until the setup Job has made the database fit this image."""
import os
import subprocess
import sys
import time

import chart_lib as lib

lib.on_stop()
told = False
while not lib.stopping:
    if not lib.closed():
        # Style sheets and scripts are built when a page first needs them, in that pod only. With more pods the browser
        # may ask another one for the file, so every pod builds all of them first.
        subprocess.run([sys.executable, '/scripts/run.py', 'ckan', 'asset', 'build'], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        lib.say('the site is ready')
        sys.exit(0)
    s = lib.state()
    if not os.path.exists(lib.RUNNING) and s['fits'] and lib.number(lib.VERSION) < lib.number(s['version']):
        lib.say(f"the database belongs to CKAN {s['version']}, newer than this image")
        sys.exit(1)
    if not told:
        lib.say('waiting for the setup Job')
        told = True
    time.sleep(2)
sys.exit(143)
