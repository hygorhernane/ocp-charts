"""What the steps of this chart share: Synapse's settings, its database, and a small client for its interface."""
import hashlib
import hmac
import json
import os
import time
import urllib.error
import urllib.parse
import urllib.request

SERVER = os.environ.get("SERVER", "http://127.0.0.1:8008")
SETTINGS = "/prepared/homeserver.yaml"      # JSON, which is YAML too


def settings():
    with open(SETTINGS, encoding="utf-8") as f:
        return json.load(f)


def secret(name):
    with open(f"{os.environ.get('SECRETS', '/secrets')}/{name}", encoding="utf-8") as f:
        return f.read().strip()


# --- the database

def database(name="chart"):
    import psycopg2
    args = {k: v for k, v in settings()["database"]["args"].items() if not k.startswith("cp_")}
    return psycopg2.connect(**{**args, "application_name": name})


def states(db):
    """What the chart wrote down in the database: {name: value}."""
    with db, db.cursor() as c:
        c.execute("select to_regclass('chart.state') is not null")
        if not c.fetchone()[0]:
            return {}
        c.execute("select name, value from chart.state")
        return dict(c.fetchall())


def note(db, **what):
    with db, db.cursor() as c:
        c.execute("select pg_advisory_xact_lock(7303014)")      # two steps may come here at the same time
        c.execute("create schema if not exists chart")
        c.execute("create table if not exists chart.state (name text primary key, value text not null, since timestamptz not null default now())")
        for k, v in what.items():
            c.execute("insert into chart.state (name, value) values (%s, %s) on conflict (name) do update set value = excluded.value, since = now()", (k.replace("_", "-"), v))


# --- Synapse

class Stay(urllib.request.HTTPRedirectHandler):
    """Never follows to the public address, which may not be reachable from inside."""

    def redirect_request(self, *a):
        return None


OPEN = urllib.request.build_opener(Stay()).open


def call(method, path, body=None, token=None, headers=None, timeout=60, patience=0, server=None):
    """Answers (status, data). patience: how many seconds to wait in all when Synapse says that it was too much at once."""
    data = body if isinstance(body, bytes) else None if body is None else json.dumps(body).encode()
    h = {"Content-Type": "application/json", **({"Authorization": f"Bearer {token}"} if token else {}), **(headers or {})}
    while True:
        r = urllib.request.Request((server or SERVER) + path, data, h, method=method)
        try:
            with OPEN(r, timeout=timeout) as a:
                s, t = a.status, a.read()
        except urllib.error.HTTPError as e:
            s, t = e.code, e.read()
            if 300 <= s < 400:
                return s, e.headers.get("Location", "")
        except OSError as e:
            return 0, repr(e)
        try:
            d = json.loads(t)
        except ValueError:
            d = t.decode(errors="replace")
        pause = d.get("retry_after_ms", 1000) / 1000 + 0.1 if s == 429 and isinstance(d, dict) else 0
        if not pause or pause > patience:
            return s, d
        patience -= pause
        time.sleep(pause)


def reason(d):
    return (f"{d.get('errcode', '')} {d.get('error', '')}".strip() if isinstance(d, dict) else str(d))[:300]


def must(method, path, body=None, token=None, **more):
    s, d = call(method, path, body, token, patience=300, **more)
    if not 200 <= s < 300:
        raise SystemExit(f"chart: {path} answered {s}: {reason(d)}")
    return d


def q(x):
    return urllib.parse.quote(x, safe="")


def wait(seconds=900):
    end, d = time.time() + seconds, ""
    while time.time() < end:
        s, d = call("GET", "/health", timeout=5)
        if s == 200:
            return
        time.sleep(2)
    raise SystemExit(f"chart: Synapse does not answer: {reason(d)}")


def register(shared, name, password, admin=False, display=None):
    """Makes an account although nobody can sign up: whoever knows the registration-shared-secret may. Answers (status, data)."""
    path = "/_synapse/admin/v1/register"
    nonce = must("GET", path)["nonce"]
    mac = hmac.new(shared.encode(), "\0".join([nonce, name, password, "admin" if admin else "notadmin"]).encode(), hashlib.sha1).hexdigest()
    return call("POST", path, {"nonce": nonce, "username": name, "password": password, "admin": admin, "mac": mac, **({"displayname": display} if display else {})}, patience=300)


def sign_in(name, password, device="Helm chart", patience=0, **more):
    return call("POST", "/_matrix/client/v3/login", {"type": "m.login.password", "identifier": {"type": "m.id.user", "user": name}, "password": password,
                                                     "initial_device_display_name": device, **more}, patience=patience)


def sign_out(token):
    call("POST", "/_matrix/client/v3/logout", {}, token)
