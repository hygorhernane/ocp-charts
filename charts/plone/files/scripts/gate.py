"""The backend behind a gate: only code that fits the database may work with it.
Port 8080: Plone. Port 8081: is the site open? Answered by its own thread, so busy workers do not delay it.
When the site closes, port 8081 says so at once and port 8080 works a little longer: pages that nginx has let in still
need answers. The setup Job waits longer than that before it changes anything."""
import http.server
import threading
import time

import chart_lib as lib
import plone_image

open_ = False
serve_until = 0.0   # time.monotonic()
LONGER = 3


def watch():
    global open_, serve_until
    c, bad = None, 0
    while True:
        try:
            c = c or lib.connect('plone-gate')
            open_, bad = not lib.closed(lib.state(c)), 0
        except Exception as error:   # the database is away: a short pause does not close the site
            bad += 1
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


class Status(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        ok = open_ or self.path == '/health'
        body = b'ok\n' if self.path == '/health' else b'open\n' if open_ else b'closed\n'
        self.send_response(200 if ok else 403)
        self.send_header('Content-Type', 'text/plain')
        self.send_header('Content-Length', str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *_):
        pass


threading.Thread(target=watch, daemon=True).start()
status = http.server.ThreadingHTTPServer(('0.0.0.0', 8081), Status)
status.daemon_threads = True
threading.Thread(target=status.serve_forever, daemon=True).start()
plone = plone_image.wsgi()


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


plone_image.serve(application, 8080)
