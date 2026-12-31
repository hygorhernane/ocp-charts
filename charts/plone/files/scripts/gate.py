"""The backend behind a gate: only code that fits the database may work with it.
Port 8080: Plone. Port 8081: is the site open? Answered by its own thread, so busy workers do not delay it. Port 9180: numbers
for Prometheus, when METRICS is true.
When the site closes, port 8081 says so at once and port 8080 works a little longer: pages that nginx has let in still
need answers. The setup Job waits longer than that before it changes anything."""
import collections
import http.server
import os
import threading
import time

import waitress.server

import chart_lib as lib
import plone_image

open_ = False
serve_until = 0.0   # time.monotonic()
LONGER = 3
METRICS = os.environ.get('METRICS') == 'true'
STEPS = (0.1, 0.25, 0.5, 1, 2.5, 5, 10, 30)
lock = threading.Lock()
answers, times, seconds = collections.Counter(), [0] * (len(STEPS) + 1), 0.0
database_answers, database_size = 0, None
waitress_server = None


def watch():
    global open_, serve_until, database_answers, database_size
    c, bad, next_size = None, 0, 0.0
    while True:
        try:
            c = c or lib.connect('plone-gate')
            open_, bad, database_answers = not lib.closed(lib.state(c)), 0, 1
            if METRICS and time.monotonic() > next_size:
                next_size = time.monotonic() + 300
                database_size = lib.query(c, 'SELECT pg_database_size(current_database())')[0][0]
        except Exception as error:   # the database is away: a short pause does not close the site
            bad += 1
            database_answers = 0
            if bad == 3:
                open_ = False
                lib.say('the database does not answer:', str(error).strip())
            try:
                c and c.close()
            except Exception:
                pass
            c = None
        if open_:
            serve_until = time.monotonic() + LONGER
        time.sleep(1)


class Quiet(http.server.BaseHTTPRequestHandler):
    def answer(self, code, body, kind='text/plain'):
        self.send_response(code)
        self.send_header('Content-Type', kind)
        self.send_header('Content-Length', str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *_):
        pass


class Status(Quiet):
    def do_GET(self):
        if self.path == '/health':
            self.answer(200, b'ok\n')
        else:
            self.answer(*((200, b'open\n') if open_ else (403, b'closed\n')))


def numbers():
    with lock:
        codes, buckets, total = sorted(answers.items()), list(times), seconds
    work = waitress_server and waitress_server.task_dispatcher
    out = []

    def add(name, kind, text, values):
        out.extend([f'# HELP {name} {text}', f'# TYPE {name} {kind}', *(f'{name}{labels} {value}' for labels, value in values)])

    add('plone_info', 'gauge', 'The version of Plone.', [(f'{{version="{lib.VERSION}"}}', 1)])
    add('plone_site_open', 'gauge', '1: visitors get pages. 0: the site is closed for an update, a restore, or because the database is away.', [('', int(open_))])
    add('plone_database_up', 'gauge', '1: the database answered a second ago.', [('', database_answers)])
    if database_size is not None:
        add('plone_database_size_bytes', 'gauge', 'Size of the database with all pages and files.', [('', database_size)])
    if work:
        add('plone_threads', 'gauge', 'Requests this pod can serve at the same time.', [('', len(work.threads))])
        add('plone_threads_busy', 'gauge', 'Requests it is serving now.', [('', work.active_count)])
        add('plone_requests_waiting', 'gauge', 'Requests that wait for a free thread.', [('', len(work.queue))])
    add('plone_http_requests_total', 'counter', 'Answers by status code.', [(f'{{code="{c}"}}', n) for c, n in codes])
    sums, rows = 0, []
    for step, n in zip((*STEPS, '+Inf'), buckets):
        sums += n
        rows.append((f'_bucket{{le="{step}"}}', sums))
    add('plone_http_request_duration_seconds', 'histogram', 'Time until the answer was ready.', [*rows, ('_sum', round(total, 6)), ('_count', sums)])
    return ('\n'.join(out) + '\n').encode()


class Numbers(Quiet):
    def do_GET(self):
        if self.path == '/metrics':
            self.answer(200, numbers(), 'text/plain; version=0.0.4; charset=utf-8')
        else:
            self.answer(404, b'not here\n')


def answer(port, handler):
    server = http.server.ThreadingHTTPServer(('0.0.0.0', port), handler)
    server.daemon_threads = True
    threading.Thread(target=server.serve_forever, daemon=True).start()


threading.Thread(target=watch, daemon=True).start()
answer(8081, Status)
if METRICS:
    answer(9180, Numbers)
    make = waitress.server.create_server

    def create_server(*args, **kwargs):   # to read its queue
        global waitress_server
        waitress_server = make(*args, **kwargs)
        return waitress_server
    waitress.server.create_server = create_server
plone = plone_image.wsgi()


def counted(environ, start_response):
    global seconds
    begin, code = time.monotonic(), ['500']

    def start(status, *more):
        code[0] = status[:3]
        return start_response(status, *more)
    try:
        return plone(environ, start)
    finally:
        took = time.monotonic() - begin
        with lock:
            answers[code[0]] += 1
            times[next((i for i, step in enumerate(STEPS) if took <= step), len(STEPS))] += 1
            seconds += took


served = counted if METRICS else plone


def application(environ, start_response):
    path = environ.get('PATH_INFO', '')
    if path == '/chart-health':
        start_response('200 OK', [('Content-Type', 'text/plain'), ('Content-Length', '3')])
        return [b'ok\n']
    if time.monotonic() > serve_until:
        start_response('503 Service Unavailable', [('Content-Type', 'text/plain'), ('Content-Length', '7'), ('Retry-After', '30'), ('Cache-Control', 'no-store')])
        return [b'closed\n']
    if path == '/chart-ready':
        environ['PATH_INFO'] = '/ok'
        return plone(environ, start_response)
    return served(environ, start_response)


plone_image.serve(application, 8080)
