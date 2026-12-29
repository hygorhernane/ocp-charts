"""helm test: sign-in page, websocket port, closed database manager, no default password, modules current, scheduled actions ran."""
import http.client
import json
import os
import subprocess
import sys
import time

from lib import query, say
from urllib.parse import urlsplit

url, bad = urlsplit(os.environ['CHART_URL']), 0


def get(path, port, body=None, headers=None):
    c = http.client.HTTPConnection(os.environ['TEST_HOST'], port, timeout=60)
    c.request('POST' if body else 'GET', path, body, {'Host': url.netloc, 'X-Forwarded-Host': url.netloc, 'X-Forwarded-Proto': url.scheme, **(headers or {})})
    r = c.getresponse()
    return r.status, (b'' if r.status == 101 else r.read()).decode(errors='replace')


def check(what, ok, more=''):
    global bad
    bad += not ok
    say('ok    ' if ok else 'FAILED', what, f'({more})' if more else '')


web, ws = int(os.environ['TEST_PORT']), int(os.environ['TEST_WS_PORT'])
code, body = get('/web/login', web)
check('sign-in page', code == 200 and 'name="password"' in body, f'HTTP {code}')
code, body = get('/web/database/manager', web)
check('database manager is closed', code == 404, f'HTTP {code}')
code, _ = get('/websocket?version=1', ws, headers={
    'Connection': 'Upgrade', 'Upgrade': 'websocket', 'Sec-WebSocket-Version': '13', 'Sec-WebSocket-Key': 'dGhlIHNhbXBsZSBub25jZQ==', 'Origin': os.environ['CHART_URL']})
bus = query("SELECT count(*) FROM ir_module_module WHERE name = 'bus' AND state = 'installed'")[0][0]
check('websocket', code == 101 or not bus, f'HTTP {code}' if bus else 'the bus module is not installed')
rpc = json.dumps({'jsonrpc': '2.0', 'method': 'call', 'params': {'db': os.environ['PGDATABASE'], 'login': 'admin', 'password': 'admin'}})
code, body = get('/web/session/authenticate', web, rpc, {'Content-Type': 'application/json'})
check('no default password', code == 200 and '"error"' in body, f'HTTP {code}')
r = subprocess.run([sys.executable, os.path.dirname(os.path.abspath(__file__)) + '/plan.py'], stdout=subprocess.PIPE, text=True)
plan = json.loads(r.stdout.strip().split('\n')[-1]) if r.returncode == 0 else {'error': 1}
check('modules are current', not any(plan.values()), ', '.join(f'{k}: {v}' for k, v in plan.items() if v))
if os.environ['TEST_CRON'] == 'true':
    for _ in range(60):
        ran = query('SELECT count(*) FROM ir_cron WHERE lastcall IS NOT NULL')[0][0]
        if ran:
            break
        time.sleep(5)
    check('scheduled actions run', ran > 0, f'{ran} have run')
sys.exit(bool(bad))
