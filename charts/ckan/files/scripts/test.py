"""helm test: pages answer through the Service, search works, the site is installed and up to date."""
import json
import os
import re
import sys
import urllib.error
import urllib.parse
import urllib.request

import chart_lib as lib

bad = 0
base = f"http://{os.environ['TEST_HOST']}:{os.environ['TEST_PORT']}"
host = urllib.parse.urlsplit(os.environ['CHART_URL']).netloc


def check(what, ok, more=''):
    global bad
    lib.say(('ok    ' if ok else 'FAILED ') + what + (f' ({more})' if more != '' else ''))
    bad += not ok


class Stay(urllib.request.HTTPRedirectHandler):   # a redirect names the public address: only look at it
    def redirect_request(self, *_):
        return None


def get(path):
    try:
        with urllib.request.build_opener(Stay).open(urllib.request.Request(base + path, headers={'Host': host}), timeout=60) as r:
            return r.status, r.read().decode(errors='replace')
    except urllib.error.HTTPError as e:
        return e.code, ''


code, body = get('/')
check('front page', code == 200, code)
css = re.search(r'href="(?:https?://[^/"]+)?(/[^"]+\.css[^"]*)"', body)
check('page assets', bool(css) and get(css[1])[0] == 200, css and css[1])
code, body = get('/user/login')
check('sign-in page', code == 200 and 'type="password"' in body, code)
code, body = get('/api/3/action/package_search?rows=0')
check('search', code == 200 and json.loads(body)['success'], code)
code, body = get('/api/3/action/status_show')
check('version', code == 200 and json.loads(body)['result'].get('ckan_version', lib.VERSION) == lib.VERSION, lib.VERSION)
for path in ('/api/3/action/config_option_list', '/ckan-admin/', '/dashboard/'):
    code, body = get(path)
    check(f'closed: {path}', code in (302, 401, 403) or 'type="password"' in body, code)
check('the site is installed', lib.installed())
check('the database fits this version', not lib.closed())
sys.exit(bool(bad))
