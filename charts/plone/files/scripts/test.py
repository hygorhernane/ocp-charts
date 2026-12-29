"""helm test: pages, scripts, sign-in and search answer through the Service, the site is installed and up to date."""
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


def get(path, data=None):
    headers = {'Host': host, 'Accept': 'application/json' if '++api++' in path else 'text/html'}
    if data is not None:
        data, headers['Content-Type'] = json.dumps(data).encode(), 'application/json'
    try:
        with urllib.request.build_opener(Stay).open(urllib.request.Request(base + path, data=data, headers=headers), timeout=60) as r:
            return r.status, r.read().decode(errors='replace')
    except urllib.error.HTTPError as e:
        return e.code, e.read().decode(errors='replace')


code, body = get('/')
check('front page', code == 200 and 'id="main"' in body, code)
js = re.search(r'src="(?:https?://[^/"]+)?(/static/js/[^"]+\.js)"', body)
check('page scripts', bool(js) and get(js[1])[0] == 200, js and js[1])
code, body = get('/login')
check('sign-in page', code == 200 and 'type="password"' in body, code)
code, body = get('/++api++/@site')
check('API with the public address', code == 200 and os.environ['CHART_URL'] in body, code)
code, body = get('/++api++/@search?SearchableText=plone&b_size=1')
check('search', code == 200 and 'items_total' in json.loads(body), code)
code, body = get('/++api++/@login', {'login': 'nobody', 'password': 'wrong'})
check('a wrong password is refused', code == 401, code)
for path in ('/++api++/@users', '/++api++/@registry', '/++api++/@controlpanels'):
    code, body = get(path)
    check(f'closed: {path}', code in (401, 403), code)
for path in ('/manage_main', '/++api++/manage_main'):
    code, body = get(path)
    check(f'not there: {path}', code == 404, code)
s = lib.state(lib.connect())
check('the site is installed', s['fits'] and not s['installing'])
check('the database fits this version', not lib.closed(s), s['version'])
sys.exit(bool(bad))
