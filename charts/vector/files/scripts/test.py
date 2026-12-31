"""helm test: sends one event to every open input and checks Vector's own numbers. Uses only Python's own library."""
import base64
import json
import os
import re
import socket
import ssl
import sys
import time
import urllib.error
import urllib.request

SERVICE = os.environ["SERVICE"]
PODS = os.environ["PODS"].split()
PORTS = json.loads(os.environ["PORTS"])
USER = os.environ.get("HTTP_USER", "")
TLS = os.environ["TLS"] == "true"
VERIFY = os.environ["TLS_VERIFY"] == "true"
failed = 0


def check(ok, text, detail=""):
    global failed
    failed += not ok
    print("ok" if ok else "NOT OK", text, "" if ok else str(detail)[:300], flush=True)


def secret(name):
    with open("/secrets/inputs/" + name, encoding="utf-8") as f:
        return f.read().rstrip()


def tls(certificate=True):
    c = ssl.create_default_context(cafile="/tls/ca.crt" if os.path.exists("/tls/ca.crt") else None)
    c.verify_flags &= ~ssl.VERIFY_X509_STRICT      # certificates made by hand often lack an extension that Python insists on
    if VERIFY and certificate:
        c.load_cert_chain("/tls/tls.crt", "/tls/tls.key")
    return c


def call(port, path, data, headers=None, certificate=True):
    url = f"{'https' if TLS else 'http'}://{SERVICE}:{port}{path}"
    body = json.dumps(data).encode()
    req = urllib.request.Request(url, body, {"Content-Type": "application/json", **(headers or {})})
    try:
        with urllib.request.urlopen(req, timeout=15, context=tls(certificate) if TLS else None) as r:
            return r.status, r.read().decode()
    except urllib.error.HTTPError as e:
        return e.code, e.read().decode()
    except OSError as e:
        return 0, e


def line(port, text=None):
    with socket.create_connection((SERVICE, port), 10) as s:
        if TLS:
            s = tls().wrap_socket(s, server_hostname=SERVICE)
        if text:
            s.sendall(text.encode())
        time.sleep(0.3)
        s.close()


def numbers():
    """Events by input, and events that were lost, over all pods."""
    seen, lost = {}, 0
    for pod in PODS:
        with urllib.request.urlopen(f"http://{pod}:9598/metrics", timeout=10) as r:
            for l in r.read().decode().splitlines():
                m = re.match(r'vector_component_(received|discarded)_events_total\{(.*)\} ([0-9.e+]+)', l)
                if not m:
                    continue
                labels = dict(re.findall(r'(\w+)="([^"]*)"', m[2]))
                if m[1] == "received":
                    seen[labels["component_id"]] = seen.get(labels["component_id"], 0) + float(m[3])
                elif labels.get("intentional") == "false":
                    lost += float(m[3])
    return seen, lost


before, _ = numbers()
check(True, f"{len(PODS)} pod(s) of Vector answer")
event = {"message": "helm test of the chart, please ignore", "chart_test": True, "password": "must-not-be-seen"}
now = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())
expected = []
for p in PORTS:
    name, port = p["name"], p["port"]
    try:
        if name == "http":
            s, d = call(port, "/", event)
            check(s == 401, f"http: closed without a password ({s})", d)
            s, d = call(port, "/", event, {"Authorization": "Basic " + base64.b64encode(f"{USER}:wrong".encode()).decode()})
            check(s == 401, f"http: a wrong password is refused ({s})", d)
            login = base64.b64encode(f"{USER}:{secret('http-password')}".encode()).decode()
            s, d = call(port, "/", event, {"Authorization": "Basic " + login})
            check(s == 200, f"http: takes an event ({s})", d)
        elif name == "splunk":
            s, d = call(port, "/services/collector/event", {"event": event})
            check(s == 401, f"splunk: closed without a token ({s})", d)
            s, d = call(port, "/services/collector/event", {"event": event}, {"Authorization": "Splunk " + secret("splunk-token"), "X-Splunk-Request-Channel": "11111111-1111-4111-8111-111111111111"})
            check(s == 200, f"splunk: takes an event ({s})", d)
        elif name == "datadog":
            s, d = call(port, "/api/v2/logs", [{"message": event["message"], "ddsource": "chart", "status": "info", "timestamp": int(time.time() * 1000), "hostname": "helm-test", "service": "test", "ddtags": ""}])
            check(s in (200, 202), f"datadog: takes an event ({s})", d)
        elif name == "syslog":
            line(port, f"<14>1 {now} helm-test chart 1 - - {event['message']} password=must-not-be-seen\n")
            check(True, "syslog: takes a line")
        else:
            line(port)
            check(True, f"{name}: answers")
            continue
        expected.append(name)
    except OSError as e:
        check(False, f"{name}: answers", repr(e))
if VERIFY and PORTS:
    s, d = call(PORTS[0]["port"], "/", event, certificate=False)
    check(s == 0, "without a certificate nobody is let in", (s, d))
for _ in range(20):
    after, lost = numbers()
    missing = [n for n in expected if after.get(n, 0) <= before.get(n, 0)]
    if not missing:
        break
    time.sleep(1)
check(not missing, "every event was counted", missing)
check(after.get("events", 0) > before.get("events", 0) or not expected, "and went through the masking", after)
print(f"events lost since the start: {lost:g}", flush=True)
sys.exit(1 if failed else 0)
