"""First process of the web pods and of the workers: run.py web | worker. It starts NetBox when the database fits this image, closes the door while
an update or a restore works, and answers on port 8081 for the kubelet and on port 9100 with numbers for Prometheus."""
import calendar
import http.server
import os
import secrets
import signal
import subprocess
import sys
import threading
import time

import chart_lib as lib

KIND = sys.argv[1]
S = lib.settings()
MANAGE = [sys.executable, '/opt/netbox/netbox/manage.py']
DOOR, NUMBERS = '/tmp/closed', '/tmp/numbers'
NAME = ''      # of the worker, a new one at every start: the old one stays known for minutes
no_queue = 0      # how many times in a row the queue server did not answer
DRAIN = 10      # seconds until the router no longer sends anything here
reason, away_since, opened, child = 'database', time.monotonic(), False, None      # reason: why the door is closed, '' when it is open
begun = answered = heard = time.monotonic()      # start, and the last sign of life of the web server or worker
alive = False      # has it ever answered?


def door(why):
    global reason, opened
    opened = opened or not why
    if why != reason:
        lib.say({'': 'open', 'update': 'closed: waiting for the setup Job', 'restore': 'closed: a backup is being put back; if that failed, run the restore Job again', 'database': 'closed: the database does not answer',
                 'queue': 'closed: the queue server does not answer'}[why])
    reason = why
    if why:
        with open(DOOR + '.new', 'w', encoding='ascii') as f:
            f.write(why)
        os.replace(DOOR + '.new', DOOR)
    elif os.path.exists(DOOR):
        os.remove(DOOR)


def watch():
    global away_since
    c, bad = None, 0
    while True:
        try:
            c = c or lib.connect('netbox-gate')
            why = lib.closed(lib.state(c))
            # NetBox saves a change and then fails when it cannot tell the workers. So a web pod takes no changes without the queue server.
            door(why or ('queue' if KIND == 'web' and opened and no_queue >= 2 else ''))
            away_since, bad = None, 0
        except Exception as error:      # a pause of a moment does not close NetBox
            bad += 1
            away_since = away_since or time.monotonic()
            if bad == 1 and not opened:
                lib.say('the database does not answer:', str(error).strip().splitlines()[0])
            if bad >= 3:
                door('database')
            try:
                c and c.close()
            except Exception:
                pass
            c = None
        time.sleep(1)


def watch_queue():
    global no_queue
    r = None
    while True:
        try:
            r = r or lib.cache(3)
            r.ping()
            no_queue = 0
        except Exception:
            r, no_queue = None, no_queue + 1
        time.sleep(1)


def listen():
    """Is NetBox itself alive? The web server must answer, the worker writes a sign of life into the queue server."""
    global answered, heard, alive
    import http.client
    r = None
    while True:
        time.sleep(10 if alive else 1)
        try:
            if KIND == 'web':
                h = http.client.HTTPConnection('127.0.0.1', 8080, timeout=8)
                h.request('GET', '/chart-health')
                if h.getresponse().status == 200:
                    answered, alive = time.monotonic(), True
                h.close()
            elif child:
                r = r or lib.cache()
                beat = r.hget(f'rq:worker:{NAME}', 'last_heartbeat')
                if beat and time.time() - calendar.timegm(time.strptime(beat.decode()[:19], '%Y-%m-%dT%H:%M:%S')) < 600:
                    heard, alive = time.monotonic(), True
        except Exception:
            if KIND == 'worker':      # the queue server is away: that is not the worker's fault
                r, heard = None, time.monotonic()


def healthy():
    if not child:
        return True
    if not alive:
        return time.monotonic() - begun < 600
    return time.monotonic() - (answered if KIND == 'web' else heard) < (120 if KIND == 'web' else 900)


def ready():
    """Once open, a web pod stays in the line while an update works: it has a page that says so. Not when its database is away for long."""
    if lib.stopping or not opened or not child or not alive:
        return False
    if away_since and time.monotonic() - away_since > 60:
        return False
    return KIND == 'worker' or time.monotonic() - answered < 40


class Answer(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        if self.server.server_port == 9100:
            import numbers_
            good, text = (True, numbers_.text(KIND, NUMBERS, reason)) if self.path == '/metrics' else (False, b'not here\n')
            code = 200 if good else 404
        else:
            good = ready() if self.path == '/ready' else healthy()
            code, text = (200, b'ok\n') if good else (503, (reason or 'no') .encode() + b'\n')
        self.send_response(code)
        self.send_header('Content-Type', 'text/plain; version=0.0.4; charset=utf-8')
        self.send_header('Content-Length', str(len(text)))
        self.end_headers()
        self.wfile.write(text)

    def log_message(self, *_):
        pass


def serve(port):
    s = http.server.ThreadingHTTPServer(('0.0.0.0', port), Answer)
    s.daemon_threads = True
    threading.Thread(target=s.serve_forever, daemon=True).start()


def start():
    global child, begun, answered, heard, alive, NAME
    NAME = f"{os.environ.get('HOSTNAME', 'netbox')}-{secrets.token_hex(3)}"
    env = {**os.environ, 'PART': f'netbox-{KIND}'}
    if KIND == 'web':
        if S['metrics']:
            os.makedirs(NUMBERS, exist_ok=True)
            for f in os.listdir(NUMBERS):
                os.remove(f'{NUMBERS}/{f}')
            env['PROMETHEUS_MULTIPROC_DIR'] = env['prometheus_multiproc_dir'] = NUMBERS
        what = ['granian', '--interface', 'wsgi', '--host', '0.0.0.0', '--port', '8080', '--workers', os.environ['WORKERS'], '--blocking-threads', os.environ['THREADS'],
                '--respawn-failed-workers', '--workers-kill-timeout', os.environ['STOP_SECONDS'], '--no-access-log', '--working-dir', '/opt/netbox/netbox', 'chart_wsgi:application']
    else:
        what = [*MANAGE, 'rqworker', '--name', NAME, *os.environ['QUEUES'].split()]
    alive, begun = False, time.monotonic()
    child = subprocess.Popen(what, env=env)
    answered = heard = time.monotonic()


def finish(seconds):
    """The web server answers what it has let in; the worker finishes its job and takes no other."""
    global child
    if not child:
        return
    child.send_signal(signal.SIGTERM)
    try:
        child.wait(seconds)
    except subprocess.TimeoutExpired:
        lib.say(f'not finished after {seconds} seconds: stopped')
        child.kill()
        child.wait()
    child = None


lib.on_stop()
lib.trust()
door('database')
reason = None      # so that the first answer of the database is written to the log
threading.Thread(target=watch, daemon=True).start()
threading.Thread(target=listen, daemon=True).start()
if KIND == 'web':
    threading.Thread(target=watch_queue, daemon=True).start()
serve(8081)
if S['metrics']:
    serve(9100)
told = 0.0
while not lib.stopping:
    ended = child and child.poll() is not None
    if ended or not child and reason == '':
        try:
            lib.cache().ping()
        except Exception as error:      # without the queue server a worker ends; that is not its fault
            child = None if ended else child
            if time.monotonic() - told > 30:
                told = time.monotonic()
                lib.say('waiting for the queue server:', str(error).strip().splitlines()[0])
            time.sleep(1)
            continue
        if ended:
            lib.say(f'the {KIND} ended by itself with {child.returncode}')
            sys.exit(child.returncode or 1)
        start()
    if child and KIND == 'worker' and reason in ('update', 'restore'):
        lib.say('the worker finishes its job and stops until NetBox is open again')
        finish(int(os.environ['STOP_SECONDS']))
    time.sleep(0.3)
lib.say('stopping')
if KIND == 'web' and child:
    time.sleep(DRAIN)
finish(int(os.environ['STOP_SECONDS']))
