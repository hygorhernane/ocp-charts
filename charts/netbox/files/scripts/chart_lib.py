"""Shared by all pods. The chart keeps the state of the installation in the database itself, in a table of its own: a restored backup brings the
state that belongs to it, and old and new pods look at the same thing."""
import hashlib
import json
import logging
import os
import re
import shutil
import signal
import ssl
import sys
import time

CODE = os.environ.get('CHART_CODE', '')      # the image and the plugins
FILES = '/var/lib/netbox'
CA = '/tmp/ca.pem'      # the public certificate authorities and those of trustedCA
SYSTEM_CA = '/etc/pki/ca-trust/extracted/pem/tls-ca-bundle.pem'
# When the other side vanishes together with its network, both sides notice after half a minute, not after hours.
LIVELY = {'connect_timeout': 10, 'keepalives_idle': 15, 'keepalives_interval': 5, 'keepalives_count': 3, 'tcp_user_timeout': 30000}
# The same for the server, asked for at every connection, so that a database outside does it, too: it ends the session of a pod that vanished in the
# middle of a change and gives its locks back. Without it nobody could save anything for two hours.
SERVER = {'tcp_keepalives_idle': 5, 'tcp_keepalives_interval': 3, 'tcp_keepalives_count': 3, 'tcp_user_timeout': 15000}
# fits: the code that may work with the database. running: the setup Job changes it, NetBox is closed. installing: the first installation has not
# ended. restoring: a backup is being loaded, or that broke off. last: the newest database change of every part.
EMPTY = {'fits': [], 'version': '', 'last': {}, 'running': False, 'installing': False, 'restoring': False}
stopping = False


def say(*text):
    print(time.strftime('%H:%M:%S'), 'chart:', *text, file=sys.stderr, flush=True)


def settings():
    with open('/config/settings.json', encoding='utf-8') as f:
        return json.load(f)


def secret(name, needed=True):
    try:
        with open(f'/secrets/{name}', encoding='utf-8') as f:
            value = f.read().strip()
    except FileNotFoundError:
        value = ''
    if needed and not value:
        raise SystemExit(f'chart: the key {name.split("/")[1]} is missing in its Secret, or empty')
    return value


def peppers():
    """api-token-pepper is number 1; api-token-pepper-2 and so on are newer ones: new tokens use the highest."""
    found = {int((re.fullmatch(r'api-token-pepper(?:-(\d+))?', n) or [0, 0])[1] or 1): secret(f'keys/{n}')
             for n in os.listdir('/secrets/keys') if re.fullmatch(r'api-token-pepper(-\d+)?', n)}
    if not found:
        raise SystemExit('chart: the key api-token-pepper is missing in its Secret')
    return found


def fingerprint():
    """To notice other keys after a restore. Nobody gets from it to the keys."""
    return {str(n): hashlib.sha256(b'netbox chart: ' + p.encode()).hexdigest()[:16] for n, p in peppers().items()}


def trust():
    """One file with all certificate authorities, for every library that NetBox uses."""
    if not os.path.exists(CA):
        new = f'{CA}.{os.getpid()}'
        shutil.copyfile(SYSTEM_CA, new)
        if os.path.isdir('/company-ca'):
            names = sorted(n for n in os.listdir('/company-ca') if n.endswith(('.crt', '.pem')))
            if not names:
                raise SystemExit('chart: the ConfigMap of trustedCA.existingConfigMap has no key that ends in .crt or .pem')
            with open(new, 'a', encoding='utf-8') as out:
                for n in names:
                    with open(f'/company-ca/{n}', encoding='utf-8') as f:
                        out.write('\n' + f.read() + '\n')
            ssl.create_default_context(cafile=new)      # is it readable?
        os.chmod(new, 0o644)
        os.replace(new, CA)
    os.environ.update(SSL_CERT_FILE=CA, REQUESTS_CA_BUNDLE=CA, AWS_CA_BUNDLE=CA)


def accept_handmade():
    """Python 3.13 refuses certificates made by hand that lack an Authority Key Identifier. Authority and name are still checked."""
    import requests.adapters
    import urllib3.util.ssl_
    make = ssl.create_default_context
    if getattr(make, 'chart', False):
        return

    def create_default_context(*args, **kwargs):
        c = make(*args, **kwargs)
        c.verify_flags &= ~ssl.VERIFY_X509_STRICT
        return c
    create_default_context.chart = True
    ssl.create_default_context = create_default_context
    urllib3.util.ssl_.VERIFY_X509_STRICT = 0
    requests.adapters.DEFAULT_CA_BUNDLE_PATH = CA      # webhooks do not look at REQUESTS_CA_BUNDLE


class Json(logging.Formatter):
    def format(self, r):
        d = {'time': self.formatTime(r, '%Y-%m-%dT%H:%M:%S%z'), 'level': r.levelname, 'logger': r.name, 'message': r.getMessage()}
        if r.exc_info:
            d['error'] = self.formatException(r.exc_info)
        return json.dumps(d, ensure_ascii=False)


def on_stop():
    def stop(*_):
        global stopping
        stopping = True
    signal.signal(signal.SIGTERM, stop)
    signal.signal(signal.SIGINT, stop)


def connect(name):
    """The place and the account are in the PG* variables."""
    import psycopg
    c = psycopg.connect(autocommit=True, application_name=name, **LIVELY)
    for name, value in SERVER.items():
        c.execute(f'SET {name} = {value}')
    return c


def rows(c, sql, args=()):
    r = c.execute(sql, args)
    return r.fetchall() if r.description else []


def state(c):
    known, restoring = rows(c, "SELECT to_regclass('chart_state') IS NOT NULL, to_regclass('chart_restore.running') IS NOT NULL")[0]
    row = rows(c, 'SELECT state FROM chart_state') if known else []
    return {**EMPTY, **(row[0][0] if row else {}), 'restoring': restoring}


def write(c, **changes):
    s = {**state(c), **changes}
    rows(c, 'CREATE TABLE IF NOT EXISTS chart_state (id int PRIMARY KEY DEFAULT 1 CHECK (id = 1), state jsonb NOT NULL)')
    rows(c, 'INSERT INTO chart_state (state) VALUES (%s) ON CONFLICT (id) DO UPDATE SET state = excluded.state', (json.dumps(s),))
    return s


def closed(s):
    """Why NetBox may not work with this database now, or nothing."""
    if s['restoring']:
        return 'restore'
    if s['running'] or CODE not in s['fits']:
        return 'update'
    return ''


def cache(patience=5):
    import redis
    from redis.backoff import NoBackoff
    from redis.retry import Retry
    if settings()['cache']['tls']:
        accept_handmade()
    x = settings()['cache']
    return redis.Redis(host=x['host'], port=x['port'], db=x['database'], username=x['username'] or None, password=secret('cache/cache-password', needed=False) or None,
                       ssl=x['tls'], **({'ssl_ca_certs': CA} if x['tls'] else {}), socket_timeout=patience, socket_connect_timeout=patience, retry=Retry(NoBackoff(), 0), decode_responses=False)
