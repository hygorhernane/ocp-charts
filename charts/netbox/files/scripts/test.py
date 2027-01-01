"""helm test: asks the running NetBox through its Service, and lets the worker do something. Changes nothing in the inventory."""
import http.client
import json
import os
import re
import sys
import time
import urllib.parse

import chart_lib as lib

lib.trust()
S, failed = lib.settings(), 0
HOST = S['hosts'][0]


def ask(path, port=8080, server=os.environ['SERVICE'], method='GET', body=None, host=HOST, **headers):
    c = http.client.HTTPConnection(server, port, timeout=30)
    c.request(method, path, body=body, headers={'Host': host, 'X-Forwarded-Proto': 'https', **{k.replace('_', '-'): v for k, v in headers.items()}})
    r = c.getresponse()
    text = r.read().decode(errors='replace')
    c.close()
    return r.status, text, r.headers


def check(what, good, more=''):
    global failed
    failed += not good
    print('ok    ' if good else 'FAILED', what, '' if good else str(more)[:300], flush=True)


for _ in range(40):
    try:
        if ask('/login/')[0] == 200:
            break
    except OSError:
        pass
    time.sleep(3)
s, t, h = ask('/login/')
check('the sign-in page is there', s == 200 and 'csrfmiddlewaretoken' in t and 'NetBox' in t, s)
check('its cookies are only for HTTPS', 'secure' in (h.get('Set-Cookie') or '').lower(), h.get('Set-Cookie'))
if S['auth']['type'] == 'oidc':
    check('it offers the company sign-in', '/oauth/begin/oidc/' in t, 'no link')
    form = {'csrfmiddlewaretoken': re.search(r'name="csrfmiddlewaretoken" value="([^"]+)"', t)[1]}
    s, _, h2 = ask('/oauth/begin/oidc/', method='POST', body=urllib.parse.urlencode(form), Content_Type='application/x-www-form-urlencoded', Referer=f'https://{HOST}/login/',
                   Cookie='; '.join(c.split(';')[0] for c in h.get_all('Set-Cookie')))
    to = h2.get('Location', '')
    check('which leads to the sign-in service, with the right way back', s == 302 and f'client_id={S["auth"]["clientId"]}' in to and f'redirect_uri=https://{HOST}/oauth/complete/oidc/' in urllib.parse.unquote(to), f'{s} {to[:200]}')
css = t.split('/static/', 1)[1].split('"')[0] if '/static/' in t else 'none'
s, _, _ = ask('/static/' + css)
check('its style files are there', s == 200, f'{s} {css}')
for p in ('/', '/dcim/devices/', '/ipam/prefixes/', '/media/image-attachments/x.png'):
    s, _, h = ask(p)
    check(f'without signing in {p} leads to the sign-in page', s in (301, 302) and '/login/' in h.get('Location', ''), f"{s} {h.get('Location')}")
for p in ('/api/', '/api/dcim/devices/', '/api/status/', '/api/users/users/', '/api/schema/'):
    s, _, _ = ask(p)
    check(f'without a token {p} is closed', s in (401, 403), s)
s, _, _ = ask('/api/dcim/devices/', Authorization='Token 0123456789abcdef0123456789abcdef01234567')
check('an invented token is refused', s in (401, 403), s)
s, _, _ = ask('/graphql/', method='POST', body='{"query":"{device_list{name}}"}', Content_Type='application/json')
check('GraphQL is closed, too', s in (401, 403) or s == 302, s)
s, _, _ = ask('/login/', host='somebody.example.net')
check('another name gets no answer', s == 400, s)
s, t, _ = ask('/metrics')
check('the numbers for Prometheus are not on the public port', s == 404 and 'netbox' not in t, s)

import django      # noqa: E402

sys.path.insert(0, '/opt/netbox/netbox')
os.environ.update(DJANGO_SETTINGS_MODULE='netbox.settings', PART='netbox-test')
django.setup()
if S['auth']['type'] == 'ldap':
    from chart_auth import Directory
    from django_auth_ldap.backend import _LDAPUser
    try:
        _LDAPUser(Directory(), username='nobody', request=None).connection      # signs in with bindDn
        check('the directory lets NetBox look people up', True)
    except Exception as error:
        check('the directory lets NetBox look people up', False, f'{type(error).__name__} {error}')
from core.models import Job      # noqa: E402
from django.core.files.base import ContentFile      # noqa: E402
from django.core.files.storage import storages      # noqa: E402
from django.core.management import call_command      # noqa: E402
from django_rq import get_queue      # noqa: E402
from utilities.rqworker import get_all_workers      # noqa: E402

try:
    call_command('migrate', check_unapplied=True, verbosity=0)
    check('the database fits this version', True)
except SystemExit:
    check('the database fits this version', False)
check('workers are there', len(get_all_workers()) >= int(os.environ['WORKERS_WANTED']), get_all_workers())
q = get_queue('low')
j = q.enqueue('platform.node', result_ttl=60, description='helm test')
for _ in range(60):
    if j.get_status(refresh=True).value in ('finished', 'failed'):
        break
    time.sleep(1)
check(f'a worker does a job ({j.return_value()})', j.get_status().value == 'finished', j.get_status())
where = 'bucket' if S['filesIn'] == 'bucket' else 'volume'
for kind in ('default', 'scripts'):
    f = storages[kind]
    try:
        n = f.save(f'chart-test-{os.environ.get("HOSTNAME", "x")}.txt', ContentFile(b'hello'))
        with f.open(n) as got:
            good = got.read() == b'hello'
        f.delete(n)
        check(f'files for {"pictures" if kind == "default" else "scripts"} can be written, read and deleted ({where})', good and not f.exists(n))
    except Exception as error:
        check(f'files can be written ({where})', False, repr(error))
bad = [x.name for x in Job.objects.filter(object_id__isnull=True, status='errored')[:5]]
check('no job of NetBox itself broke off', not bad, bad)
if S['metrics']:
    import socket
    pods = {a[4][0] for a in socket.getaddrinfo(os.environ['SERVICE'] + '-metrics', 9100, proto=socket.IPPROTO_TCP)}
    numbers = ''.join(ask('/metrics', 9100, p)[1] for p in pods)
    check('the web pods have numbers for Prometheus', 'django_http_requests_total' in numbers, pods)
    check('and the workers', 'netbox_queue_jobs{' in numbers, pods)
if S['demo']:
    from dcim.models import Device
    from django.contrib.auth import authenticate
    check('the example network is there', Device.objects.filter(tags__slug='example').count() >= 20)
    u = authenticate(None, username='demo', password=lib.secret('demo/demo-password'))
    check('the example person signs in and is no administrator', u and not u.is_superuser, u)
raise SystemExit(f'{failed} checks failed' if failed else 0)
