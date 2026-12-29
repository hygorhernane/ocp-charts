"""Answers 503 while the setup Job changes the database, and in pods whose code no longer fits it.
Also hides the database manager (one site, one database) and marks the session cookie Secure behind HTTPS."""
import json
import os

from odoo.http.router import Application

DATA = '/var/lib/odoo'
CODE = os.environ.get('CHART_CODE', '')
PAGE = b'''<!DOCTYPE html><html lang="en"><meta charset="utf-8"><meta http-equiv="refresh" content="15"><title>Maintenance</title>
<body style="font:1.1rem system-ui,sans-serif;margin:15vh auto;max-width:32rem;padding:0 1rem"><h1>Odoo is being updated</h1>
<p>It will be back in a few minutes. This page reloads by itself.</p></body></html>'''
_seen = [None, True]


def fits():
    """The state file lists the images that fit the database; read again only when it changes."""
    try:
        changed = os.stat(f'{DATA}/.chart-state.json').st_mtime_ns
        if changed != _seen[0]:
            with open(f'{DATA}/.chart-state.json') as f:
                _seen[:] = [changed, CODE in json.load(f)['fits']]
    except (OSError, ValueError, KeyError):
        return True
    return _seen[1]


_call = Application.__call__


def call(self, environ, start_response):
    path = environ.get('PATH_INFO', '')
    if path.startswith('/web/database'):
        start_response('404 Not Found', [('Content-Type', 'text/plain'), ('Content-Length', '10')])
        return [b'Not Found\n']
    if os.path.exists(f'{DATA}/.chart-running') or not fits():
        # The health check needs the database, which an update locks: answer it here, so that visitors get this page.
        up = path == '/web/health'
        page = b'{"status": "updating"}' if up else PAGE
        start_response('200 OK' if up else '503 Service Unavailable', [
            ('Content-Type', 'application/json' if up else 'text/html; charset=utf-8'), ('Content-Length', str(len(page))),
            ('Retry-After', '30'), ('Cache-Control', 'no-store')])
        return [page]

    def start(status, headers, *more):
        if environ.get('wsgi.url_scheme') == 'https' or environ.get('HTTP_X_FORWARDED_PROTO') == 'https':
            headers = [(k, f'{v}; Secure' if k.lower() == 'set-cookie' and v.startswith('session_id=') and 'secure' not in v.lower() else v)
                       for k, v in headers]
        return start_response(status, headers, *more)
    return _call(self, environ, start)


Application.__call__ = call
