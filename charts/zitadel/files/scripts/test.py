"""helm test: asks the running ZITADEL through its Service."""
import json
import os
import time

import zitadel as z

RULES, SMTP, failed = json.loads(os.environ["RULES"]), json.loads(os.environ["SMTP"]), 0


def check(what, good, more=""):
    global failed
    failed += not good
    print("ok    " if good else "FAILED", what, "" if good else str(more)[:300], flush=True)


z.wait(120)
s, d = z.call("GET", "/debug/ready", auth=False)
check("ZITADEL answers and reaches its database", s == 200, d)
s, d = z.call("GET", "/.well-known/openid-configuration", auth=False)
check(f"applications get the public address {z.PUBLIC}", s == 200 and d["issuer"] == z.PUBLIC and all(d[k].startswith(z.PUBLIC + "/") for k in ("token_endpoint", "authorization_endpoint", "jwks_uri")), d)
s, d = z.call("GET", "/oauth/v2/keys", auth=False)
check("the keys that prove a sign-in are there", s == 200 and len(d.get("keys", [])) > 0, f"{s} {d}")
s, d = z.call("GET", "/ui/console/", auth=False)
check("the administration page is there", s == 200 and "<html" in d, s)
s, d = z.call("GET", "/ui/console/assets/environment.json", auth=False)
check("the administration page talks to the public address", s == 200 and d.get("api") == z.PUBLIC and d.get("issuer") == z.PUBLIC, d)
s, d = z.call("GET", "/ui/login/loginname", auth=False)
check("the sign-in page is there", s == 200 and "<form" in d, s)
s, d = z.call("GET", "/.well-known/openid-configuration", auth=False, host="somebody.example.net")
check("another name gets no answer", s == 404, s)
s, d = z.call("POST", "/v2/users", {}, auth=False)
check("without signing in nothing is shown", s in (401, 403), s)
s, d = z.call("POST", "/v2/users", {}, auth="wrong")
check("a wrong token is refused", s in (401, 403), s)
p = z.must("GET", "/admin/v1/policies/login")["policy"]
lock = z.must("GET", "/admin/v1/policies/lockout")["policy"]
got = {"registration": p.get("allowRegister", False), "requireMfa": p.get("forceMfa", False), "hideUnknownUsers": p.get("ignoreUnknownUsernames", False),
       "lockAfter": int(lock.get("maxPasswordAttempts", 0))}
check("the rules are as in the values: " + ", ".join(f"{k}={json.dumps(v)}" for k, v in RULES.items()), got == RULES, got)
s, d = z.call("GET", "/debug/metrics", auth=False)
check("the numbers for Prometheus are " + ("there" if os.environ["METRICS"] == "true" else "off"), s == (200 if os.environ["METRICS"] == "true" else 404), s)
if SMTP["enabled"]:
    on = [x for x in z.must("POST", "/admin/v1/email/_search", {}).get("result", []) if x.get("state") == "EMAIL_PROVIDER_ACTIVE"]
    check(f"mail goes through {SMTP['host']}:{SMTP['port']}", on and on[0]["smtp"]["host"] == f"{SMTP['host']}:{SMTP['port']}", on)
if os.environ["DEMO"] == "true":
    s, d = z.session("demo@example.com", z.secret("demo-password"))
    check("the demo's person signs in", s in (200, 201), f"{s} {z.reason(d)}")
    s, d = z.session("ana@example.com", "wrong-" + str(time.time()))
    check("a wrong password is refused", s == 400, f"{s} {z.reason(d)}")
    z.session("ana@example.com", z.secret("demo-password"))      # a right one, so that repeated tests never lock Ana
raise SystemExit(f"{failed} checks failed" if failed else 0)
