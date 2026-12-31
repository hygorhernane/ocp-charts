"""The few calls of Qdrant's API that the demo, the backup and helm test need. Uses only Python's own library."""
import base64
import hashlib
import hmac
import json
import os
import ssl
import time
import urllib.error
import urllib.request

SERVER = os.environ["SERVER"]
PODS = os.environ["PODS"].split()
TLS = ssl.create_default_context(cafile="/tls/ca.crt")
TLS.verify_flags &= ~ssl.VERIFY_X509_STRICT      # certificates made by hand often lack an extension that Python insists on


def secret(name):
    with open("/secrets/" + name, encoding="utf-8") as f:
        return f.read().rstrip("\n")


def call(path, body=None, method=None, key=None, base=SERVER, timeout=60):
    """Answers (status, data). key: None is the api-key, "" is none at all."""
    key = secret("api-key") if key is None else key
    h = {"Content-Type": "application/json", **({"api-key": key} if key else {})}
    r = urllib.request.Request(base + path, None if body is None else json.dumps(body).encode(), h, method=method or ("GET" if body is None else "POST"))
    try:
        with urllib.request.urlopen(r, timeout=timeout, context=TLS if base.startswith("https") else None) as a:
            s, t = a.status, a.read()
    except urllib.error.HTTPError as e:
        s, t = e.code, e.read()
    except OSError as e:
        return 0, repr(e)
    try:
        return s, json.loads(t)
    except ValueError:
        return s, t.decode(errors="replace")


def must(path, *a, **k):
    s, d = call(path, *a, **k)
    if s != 200:
        raise SystemExit(f"chart: {path} answered {s}: {str(d)[:300]}")
    return d["result"]


def wait(seconds=300):
    """Until the server answers with our key."""
    for _ in range(seconds // 2):
        s, d = call("/collections")
        if s == 200:
            return
        time.sleep(2)
    raise SystemExit(f"chart: Qdrant does not answer: {s} {str(d)[:300]}")


def token(claims):
    """A token as programs get it: signed with the api-key."""
    b = lambda x: base64.urlsafe_b64encode(x).rstrip(b"=")
    t = b(b'{"alg":"HS256","typ":"JWT"}') + b"." + b(json.dumps(claims).encode())
    return (t + b"." + b(hmac.new(secret("api-key").encode(), t, hashlib.sha256).digest())).decode()
