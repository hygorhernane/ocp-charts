"""CKAN behind a gate: only code that fits the database may work with it. uWSGI loads this file."""
import os
import sys
import time

sys.path[:0] = ['/scripts', '/opt/ckan']
from chart_lib import closed   # noqa: E402
from wsgi import application as ckan   # noqa: E402  (the image's own entry point)

PAGE = (b'<!DOCTYPE html><html lang="en"><meta charset="utf-8"><meta http-equiv="refresh" content="15"><title>Maintenance</title>'
        b'<body style="font:1.1rem system-ui,sans-serif;margin:15vh auto;max-width:32rem;padding:0 1rem"><h1>This site is being updated</h1>'
        b'<p>It will be back in a few minutes. This page reloads by itself.</p></body></html>')
seen = [0.0, True]


def application(environ, start_response):
    path = environ.get('PATH_INFO', '')
    if path == '/chart-health':
        start_response('200 OK', [('Content-Type', 'text/plain')])
        return [b'ok\n']
    if time.monotonic() - seen[0] > 1:
        seen[:] = [time.monotonic(), closed()]
    if path == '/chart-ready':   # during an update the pod stays in the Service, to show the page below
        if seen[1]:
            start_response('200 OK', [('Content-Type', 'text/plain')])
            return [b'closed\n']
        environ['PATH_INFO'] = '/api/3/action/status_show'
        environ['REQUEST_URI'] = environ['PATH_INFO']
    elif seen[1]:
        start_response('503 Service Unavailable', [('Content-Type', 'text/html; charset=utf-8'), ('Retry-After', '30'), ('Cache-Control', 'no-store')])
        return [PAGE]
    return ckan(environ, start_response)
