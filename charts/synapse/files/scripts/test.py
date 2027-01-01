"""helm test: asks the running Synapse and Element Web through their Services. Changes nothing, except that the administrator signs in and out."""
import json
import os

import chart

E = os.environ
FEDERATION, REGISTRATION, ONLY = E["FEDERATION"] == "true", E["REGISTRATION"], E["OIDC_ONLY"] == "true"
V3, failed = "/_matrix/client/v3", 0


def check(what, good, more=""):
    global failed
    failed += not good
    print("ok    " if good else "FAILED", what, "" if good else more, flush=True)


chart.wait(120)
s, d = chart.call("GET", "/_matrix/client/versions")
check("Synapse answers", s == 200 and "versions" in d, d)
s, d = chart.call("GET", "/.well-known/matrix/client")
check(f"apps get the public address {E['PUBLIC_URL']}", s == 200 and d["m.homeserver"]["base_url"].rstrip("/") == E["PUBLIC_URL"] and "m.identity_server" not in d, d)
s, d = chart.call("GET", V3 + "/login")
kinds = {f["type"] for f in d.get("flows", [])} if s == 200 else set()
check("the ways to sign in are the ones of the values", ("m.login.password" in kinds) != ONLY and ("m.login.sso" in kinds) == (E["OIDC"] == "true"), kinds)
if E["OIDC"] == "true":
    home = E["PUBLIC_URL"]
    s, d = chart.call("GET", "/_matrix/client/v3/login/sso/redirect/oidc-company?redirectUrl=" + chart.q(home), headers={"Host": home.split("//")[1], "X-Forwarded-Proto": "https", "X-Forwarded-For": "127.0.0.1"})
    check("the button for the company sign-in leads to " + (str(d).split("?")[0] if s == 302 else "nowhere"), s == 302 and not d.startswith(home), f"{s} {d}")

for kind, path in (("a stranger", "/register"), ("a guest", "/register?kind=guest")):
    s, d = chart.call("POST", V3 + path, {} if "guest" in path else {"username": "stranger", "password": "a-long-password-1"})
    if "guest" in path or REGISTRATION == "none":
        check(f"{kind} cannot make an account", s == 403, f"{s} {d}")
    else:
        flows = [set(f["stages"]) for f in d.get("flows", [])] if s == 401 else []
        need = {"invite": "m.login.registration_token", "all": "m.login.email.identity"}[REGISTRATION]
        check(f"{kind} needs {'a code' if REGISTRATION == 'invite' else 'a confirmed mail address'} for an account", bool(flows) and all(need in f for f in flows), f"{s} {d}")
for what, path in (("rooms", V3 + "/publicRooms"), ("people", f"{V3}/profile/{chart.q('@' + E['ADMIN'] + ':' + E['SERVER_NAME'])}"), ("the administrator's interface", "/_synapse/admin/v2/users")):
    s, d = chart.call("GET", path)
    check(f"without signing in, {what} cannot be read", s == 401, f"{s} {d}")
for path in ("/_matrix/federation/v1/version", "/_matrix/key/v2/server"):
    s, d = chart.call("GET", path)
    check(f"{path} is {'there for' if FEDERATION else 'closed to'} other servers", s == (200 if FEDERATION else 404), f"{s} {d}")
if FEDERATION:
    s, d = chart.call("GET", "/_matrix/key/v2/server")
    check("other servers get name and public key", s == 200 and d.get("server_name") == E["SERVER_NAME"] and d.get("verify_keys"), d)


def person(name, password, what):
    s, d = chart.sign_in(name, chart.secret(password), "helm test")
    if s == 429:
        print(f"       {what} signed in often in the last minutes and is not tried")
    elif s == 403 and what == "the administrator":
        print("       the administrator has another password than the one in the Secret, so their part is not tried")
    else:
        check(f"{what} signs in", s == 200, f"{s} {chart.reason(d)}")
        return d.get("access_token") if s == 200 else None
    return None


if not ONLY:
    s, d = chart.call("POST", V3 + "/login", {"type": "m.login.password", "identifier": {"type": "m.id.user", "user": "nobody"}, "password": "wrong"})
    check("a wrong password is refused", s in (403, 429), f"{s} {d}")
    t = person(E["ADMIN"], "admin-password", "the administrator")
    if t:
        s, d = chart.call("GET", "/_synapse/admin/v1/server_version", token=t)
        check(f"the administrator's interface answers: Synapse {d.get('server_version') if s == 200 else ''}", s == 200, f"{s} {d}")
        chart.sign_out(t)
if E["DEMO"] == "true":
    t = person("demo", "demo-password", "the demo's person")
    if t:
        rooms = chart.must("GET", V3 + "/joined_rooms", token=t)["joined_rooms"]
        texts = []
        for r in rooms:
            got = chart.must("GET", f"{V3}/rooms/{chart.q(r)}/messages?dir=b&limit=30", token=t)["chunk"]
            texts += [m["content"].get("body", "") for m in got if m["type"] == "m.room.message"]
        check(f"the demo is there: {len(rooms)} rooms, {len(texts)} messages", any("corner stand" in x for x in texts), texts[:3])
        s, d = chart.call("GET", "/_synapse/admin/v2/users", token=t)
        check("an ordinary person does not administrate", s == 403, s)
        chart.sign_out(t)
if E.get("ELEMENT"):
    s, d = chart.call("GET", "/", server=E["ELEMENT"], headers={"Accept": "text/html"})
    check("Element Web is there", s == 200 and "<title>Element" in str(d), s)
    s, d = chart.call("GET", "/config.json", server=E["ELEMENT"])
    home = d.get("default_server_config", {}).get("m.homeserver", {}) if isinstance(d, dict) else {}
    check(f"it only knows this server: {home.get('base_url')}", home == {"base_url": E["PUBLIC_URL"], "server_name": E["SERVER_NAME"]} and d["disable_custom_urls"] is True, json.dumps(d)[:300])
raise SystemExit(f"{failed} checks failed" if failed else 0)
