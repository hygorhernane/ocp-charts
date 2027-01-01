"""Numbers for Prometheus. Web pods: requests, database and cache, as NetBox counts them. Workers: the queues and jobs, the same from every worker."""
import calendar
import os
import threading
import time

import chart_lib as lib

COUNTED = {'site': 'dcim_site', 'rack': 'dcim_rack', 'device': 'dcim_device', 'cable': 'dcim_cable', 'prefix': 'ipam_prefix', 'address': 'ipam_ipaddress', 'vlan': 'ipam_vlan', 'vm': 'virtualization_virtualmachine'}
lock, kept, kept_at = threading.Lock(), [], 0.0


def text(kind, folder, reason):
    out = [f'# TYPE netbox_open gauge\nnetbox_open {int(reason == "")}\n'.encode()]
    if kind == 'web' and not os.path.isdir(folder):      # not open yet
        return b''.join(out)
    if kind == 'web':
        from prometheus_client import CollectorRegistry, generate_latest
        from prometheus_client.multiprocess import MultiProcessCollector
        r = CollectorRegistry()
        MultiProcessCollector(r, path=folder)
        out.append(generate_latest(r))
    else:
        out.append(work().encode())
    return b''.join(out)


def objects():
    """Counting takes a moment in a large database: every 5 minutes."""
    global kept, kept_at
    with lock:
        if time.monotonic() - kept_at > 300 or not kept_at:
            with lib.connect('netbox-numbers') as c:
                kept = [(n, lib.rows(c, f'SELECT count(*) FROM {t}')[0][0]) for n, t in COUNTED.items()]
                kept.append(('', lib.rows(c, 'SELECT pg_database_size(current_database())')[0][0]))
            kept_at = time.monotonic()
        return kept


def work():
    out = []

    def add(name, about, values):
        out.append(f'# HELP {name} {about}\n# TYPE {name} gauge')
        out.extend(f'{name}{labels} {v}' for labels, v in values)
    try:
        r, queues = lib.cache(), ('high', 'default', 'low')
        add('netbox_queue_jobs', 'Jobs that wait for a worker.', [(f'{{queue="{q}"}}', r.llen(f'rq:queue:{q}')) for q in queues])
        add('netbox_queue_failed', 'Jobs that failed and are still kept in the queue server.', [(f'{{queue="{q}"}}', r.zcard(f'rq:failed:{q}')) for q in queues])
        oldest = 0.0
        for q in queues:
            first = r.lindex(f'rq:queue:{q}', 0)
            at = first and r.hget(b'rq:job:' + first, 'enqueued_at')
            if at:
                oldest = max(oldest, time.time() - calendar.timegm(time.strptime(at.decode()[:19], '%Y-%m-%dT%H:%M:%S')))
        add('netbox_queue_oldest_seconds', 'How long the oldest job waits.', [('', round(oldest, 1))])
        alive = [r.hget(k, 'state') for k in r.smembers('rq:workers')]
        add('netbox_workers', 'Workers that gave a sign of life in the last minutes.', [(f'{{state="{s}"}}', sum(1 for a in alive if a and (a == b"busy") == (s == "busy"))) for s in ('busy', 'idle')])
        add('netbox_cache_up', '1: the queue server answers.', [('', 1)])
    except Exception:
        add('netbox_cache_up', '1: the queue server answers.', [('', 0)])
    try:
        with lib.connect('netbox-numbers') as c:
            got = dict(lib.rows(c, "SELECT status, count(*) FROM core_job WHERE completed IS NULL OR completed > now() - interval '1 hour' GROUP BY 1"))
        add('netbox_jobs', 'Scripts and other jobs that people see in NetBox: open ones, and those that ended in the last hour.',
            [(f'{{status="{s}"}}', got.get(s, 0)) for s in ('pending', 'scheduled', 'running', 'completed', 'errored', 'failed')])
        o = objects()
        add('netbox_objects', 'What is in the inventory.', [(f'{{type="{n}"}}', v) for n, v in o if n])
        add('netbox_database_size_bytes', 'Size of the database.', [('', v) for n, v in o if not n])
        add('netbox_database_up', '1: the database answers.', [('', 1)])
    except Exception:
        add('netbox_database_up', '1: the database answers.', [('', 0)])
    return '\n'.join(out) + '\n'
