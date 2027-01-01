"""NetBox behind a door. While an update or a restore works on the database, or the database is away, visitors get a page that says so.
The numbers for Prometheus are never given out here: they have a port of their own (run.py)."""
import html
import json
import os
import sys
import time

import chart_lib as lib
from netbox.wsgi import application as netbox

from django.urls import get_resolver      # noqa: E402  needs what is above

WHY = {'update': 'NetBox is being updated.', 'restore': 'A backup of NetBox is being put back.', 'database': 'NetBox cannot reach its database.', 'queue': 'NetBox cannot reach its queue server.'}
PAGE = '''<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width"><meta http-equiv="refresh" content="15"><title>NetBox</title>
<body style="font:18px system-ui,sans-serif;margin:15vh auto;max-width:32em;padding:0 1em;color-scheme:light dark"><h1>Back soon</h1><p>%s This page tries again by itself.</p></body></html>'''
JSON_LOGS = lib.settings()['jsonLogs']

if lib.settings()['filesIn'] == 'bucket':
    import netbox.views.misc as misc
    import chart_storage
    assert callable(misc.serve)      # another NetBox may do this in another way: then do not start
    misc.serve = chart_storage.serve


def known(view):
    """NetBox shows the description of its API, with the names of all plugins, to everybody. Here only to people and tokens it knows."""
    def ask(request, *args, **kwargs):
        from django.http import JsonResponse
        from rest_framework.exceptions import APIException
        from rest_framework.request import Request
        from rest_framework.settings import api_settings
        try:
            good = Request(request, authenticators=[a() for a in api_settings.DEFAULT_AUTHENTICATION_CLASSES]).user.is_authenticated
        except APIException:
            good = False
        return view(request, *args, **kwargs) if good else JsonResponse({'detail': 'Authentication credentials were not provided.'}, status=403)
    return ask


def guard(patterns):
    n = 0
    for p in patterns:
        if hasattr(p, 'url_patterns'):
            n += guard(p.url_patterns)
        elif p.name in ('schema', 'api_docs', 'api_redocs'):
            p.callback = known(p.callback)
            n += 1
    return n


assert guard(get_resolver().url_patterns) == 3


def door():
    try:
        with open('/tmp/closed', encoding='ascii') as f:
            return f.read()
    except FileNotFoundError:
        return ''


def short(start_response, status, body, kind='text/plain; charset=utf-8', *more):
    body = body.encode()
    start_response(status, [('Content-Type', kind), ('Content-Length', str(len(body))), ('Cache-Control', 'no-store'), *more])
    return [body]


def application(environ, start_response):
    path = environ.get('PATH_INFO', '')
    if path == '/chart-health':
        return short(start_response, '200 OK', 'ok\n')
    begin, code = time.monotonic(), ['500']

    def start(status, *more):
        code[0] = status[:3]
        return start_response(status, *more)
    try:
        why = door()
        if why:
            again = ('Retry-After', '15')
            if path.startswith(('/api/', '/graphql')):
                return short(start, '503 Service Unavailable', json.dumps({'detail': WHY[why]}), 'application/json', again)
            return short(start, '503 Service Unavailable', PAGE % html.escape(WHY[why]), 'text/html; charset=utf-8', again)
        if path.rstrip('/') == '/metrics':
            return short(start, '404 Not Found', 'not here\n')
        return netbox(environ, start)
    finally:
        who, ms = environ.get('HTTP_X_FORWARDED_FOR', environ.get('REMOTE_ADDR', '-')), round((time.monotonic() - begin) * 1000)
        if JSON_LOGS:
            line = json.dumps({'time': time.strftime('%Y-%m-%dT%H:%M:%S%z'), 'level': 'INFO', 'logger': 'access', 'method': environ['REQUEST_METHOD'], 'path': path, 'status': int(code[0]), 'ms': ms, 'client': who})
        else:
            line = f"{time.strftime('%H:%M:%S')} {who} {environ['REQUEST_METHOD']} {json.dumps(path)[1:-1]} {code[0]} {ms}ms"
        sys.stdout.write(line + '\n')      # without what is behind the "?": it can hold secrets
        sys.stdout.flush()
