"""The few calls of InfluxDB's API that this chart needs. Uses only Python's own library."""
import json
import os
import ssl
import time
import urllib.error
import urllib.parse
import urllib.request

SERVER = os.environ["SERVER"]
ORG = os.environ["ORG"]
BUCKET = os.environ["BUCKET"]
ADMIN = os.environ["ADMIN"]
TLS = ssl.create_default_context(cafile="/ca/ca.crt") if SERVER.startswith("https") else None
if TLS:
    TLS.verify_flags &= ~ssl.VERIFY_X509_STRICT      # certificates made by hand often lack an extension that Python insists on


def secret(name, folder="/secrets"):
    with open(f"{folder}/{name}", encoding="utf-8") as f:
        return f.read().rstrip("\n")


def call(path, body=None, method=None, auth=None, kind="application/json", timeout=60):
    """Answers (status, data, headers). auth: None is the administrator's token, "" is nobody."""
    auth = "Token " + secret("admin-token") if auth is None else auth
    if body is not None and not isinstance(body, bytes):
        body = body.encode() if isinstance(body, str) else json.dumps(body).encode()
    h = {"Content-Type": kind, **({"Authorization": auth} if auth else {})}
    r = urllib.request.Request(SERVER + path, body, h, method=method or ("GET" if body is None else "POST"))
    try:
        with urllib.request.urlopen(r, timeout=timeout, context=TLS) as a:
            s, t, head = a.status, a.read(), a.headers
    except urllib.error.HTTPError as e:
        s, t, head = e.code, e.read(), e.headers
    except OSError as e:
        return 0, repr(e), {}
    try:
        return s, json.loads(t), head
    except ValueError:
        return s, t.decode(errors="replace"), head


def must(path, body=None, method=None, **k):
    s, d, _ = call(path, body, method, **k)
    if not 200 <= s < 300:
        raise SystemExit(f"chart: {method or ''} {path} answered {s}: {str(d)[:300]}")
    return d


def q(**k):
    return "?" + urllib.parse.urlencode(k)


def wait(seconds=600):
    """Until the server answers our token."""
    for _ in range(seconds // 2):
        s, d, _ = call("/api/v2/orgs" + q(org=ORG))
        if s == 200:
            return d["orgs"][0]["id"]
        if s == 401:
            raise SystemExit("chart: InfluxDB does not know the admin-token of the Secret")
        time.sleep(2)
    raise SystemExit(f"chart: InfluxDB does not answer: {s} {str(d)[:300]}")


def buckets(org):
    return {b["name"]: b for b in must("/api/v2/buckets" + q(orgID=org, limit=100))["buckets"]} if org else {}


def write(bucket, lines, auth=None):
    return call("/api/v2/write" + q(org=ORG, bucket=bucket), "\n".join(lines), auth=auth, kind="text/plain; charset=utf-8")


def flux(text, auth=None):
    """A question in Flux; answers (status, CSV)."""
    s, d, _ = call("/api/v2/query" + q(org=ORG), text, auth=auth, kind="application/vnd.flux")
    return s, d
