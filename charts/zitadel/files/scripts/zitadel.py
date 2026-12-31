"""A small client for ZITADEL's interface. The chart signs in with its own key, whose public half ZITADEL knows from its settings."""
import base64
import json
import os
import time
import urllib.error
import urllib.request

import keys

SERVER, HOST, SECRETS = os.environ["SERVER"], os.environ["HOST"], os.environ.get("SECRETS", "/secrets")
PUBLIC = "https://" + HOST


def secret(name):
    with open(f"{SECRETS}/{name}", encoding="utf-8") as f:
        return f.read().strip()


def b64(x):
    return base64.urlsafe_b64encode(x).decode().rstrip("=")


def token():
    now = int(time.time())
    text = ".".join(b64(json.dumps(x).encode()) for x in ({"alg": "RS256", "typ": "JWT"}, {"iss": "chart", "sub": "chart", "aud": PUBLIC, "iat": now - 5, "exp": now + 300}))
    return text + "." + b64(keys.sign(secret("system-key").encode(), text.encode()))


class Stay(urllib.request.HTTPRedirectHandler):
    """Never follows to the public address, which may not be reachable from inside."""

    def redirect_request(self, *a):
        return None


OPEN = urllib.request.build_opener(Stay()).open


def call(method, path, body=None, org=None, auth=True, host=HOST, timeout=30):
    """Answers (status, data)."""
    h = {"Host": host, "Content-Type": "application/json", "Accept": "application/json, text/html"}
    if auth:
        h["Authorization"] = "Bearer " + (auth if isinstance(auth, str) else token())
    if org:
        h["x-zitadel-orgid"] = org
    r = urllib.request.Request(SERVER + path, None if body is None else json.dumps(body).encode(), h, method=method)
    try:
        with OPEN(r, timeout=timeout) as a:
            s, t = a.status, a.read()
    except urllib.error.HTTPError as e:
        s, t = e.code, e.read()
    except OSError as e:
        return 0, repr(e)
    try:
        return s, json.loads(t)
    except ValueError:
        return s, t.decode(errors="replace")


def reason(d):
    return str(d.get("message", d) if isinstance(d, dict) else d)[:300]


def must(method, path, body=None, org=None, fine=()):
    """Answers the data, or None for a status in fine. 409 and "no changes" are never an error: the thing is as wanted."""
    s, d = call(method, path, body, org)
    if 200 <= s < 300:
        return d
    if s in fine or s == 409 or any(x in reason(d) for x in ("NotChanged", "No changes", "not been changed")):
        return None
    raise SystemExit(f"chart: {path} answered {s}: {reason(d)}")


def wait(seconds=600):
    end, d = time.time() + seconds, ""
    while time.time() < end:
        s, d = call("GET", "/admin/v1/policies/login", timeout=5)
        if s == 200:
            return
        if s in (401, 403):
            raise SystemExit(f"chart: ZITADEL does not accept the system-key of the Secret: {reason(d)}. After a change of the key, the pods must be started again")
        time.sleep(2)
    raise SystemExit(f"chart: ZITADEL does not answer: {reason(d)}")


def person(name, org=None):
    """The person with this name for signing in, or None."""
    found = must("POST", "/v2/users", {"queries": [{"loginNameQuery": {"loginName": name}}]}).get("result", [])
    return found[0] if found else None


def session(name, password):
    """Tries a password. Answers (status, data): 200 or 201 when it is right."""
    return call("POST", "/v2/sessions", {"checks": {"user": {"loginName": name}, "password": {"password": password}}})
