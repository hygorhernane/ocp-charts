"""helm test: is it closed to strangers, does writing and asking work, are the rights of accounts kept? Cleans up behind itself."""
import base64
import os
import time

import ifx


def check(what, ok, got=""):
    print("ok:" if ok else "WRONG:", what, "" if ok else f"({str(got)[:300]})")
    if not ok:
        raise SystemExit(1)


org = ifx.wait(60)
s, d, _ = ifx.call("/api/v2/setup", auth="")
check("nobody can make themselves administrator", s == 200 and d["allowed"] is False, d)
for path in ("/api/v2/buckets", "/api/v2/users", "/query?q=show+databases"):
    s, d, _ = ifx.call(path, auth="")
    check(f"{path} is closed without a token", s == 401, s)
s, d, _ = ifx.call("/debug/pprof/", auth="")
check("no insight into the program itself", s in (403, 404), s)
s, d, _ = ifx.call("/metrics", auth="")
check("the numbers for Prometheus are " + ("on" if os.environ["METRICS"] == "true" else "off"), (s == 200) == (os.environ["METRICS"] == "true"), s)
basic = lambda u, p: "Basic " + base64.b64encode(f"{u}:{p}".encode()).decode()
s, d, _ = ifx.call("/api/v2/signin", b"", auth=basic(ifx.ADMIN, "wrong-Password-1"))
check("a wrong password is refused", s == 401, s)
s, d, h = ifx.call("/api/v2/signin", b"", auth=basic(ifx.ADMIN, ifx.secret("admin-password")))
print("ok: the administrator's password of the Secret works" if s == 204 else "note: the administrator's password was changed on the web page")

name = "helm-test-" + os.urandom(4).hex()
b = ifx.must("/api/v2/buckets", {"orgID": org, "name": name, "retentionRules": [{"type": "expire", "everySeconds": 3600}]})
made = []
try:
    now = time.time_ns()
    s, d, _ = ifx.write(name, [f"test,n=a value={i} {now - i * 10**9}" for i in range(100)])
    check("writing 100 values", s == 204, d)
    s, d = ifx.flux(f'from(bucket: "{name}") |> range(start: -1h) |> count()')
    check("asking in Flux finds them all", s == 200 and ",100," in d, d)
    p = {"action": "read", "resource": {"type": "buckets", "id": b["id"], "orgID": org}}
    a = ifx.must("/api/v2/authorizations", {"orgID": org, "description": name, "permissions": [p]})
    made.append("/api/v2/authorizations/" + a["id"])
    reader = "Token " + a["token"]
    s, d = ifx.flux(f'from(bucket: "{name}") |> range(start: -1h) |> count()', auth=reader)
    check("a token for reading reads", s == 200 and ",100," in d, d)
    s, d, _ = ifx.write(name, ["test value=1"], auth=reader)
    check("and cannot write", s in (401, 403, 404), s)
    s, d, _ = ifx.call("/api/v2/buckets" + ifx.q(name=ifx.BUCKET), auth=reader)
    check("and does not see other buckets", not (isinstance(d, dict) and d.get("buckets")), d)
    a = ifx.must("/private/legacy/authorizations", {"token": name, "orgID": org, "status": "active", "description": name, "permissions": [{**p, "action": "write"}]})
    made.append("/private/legacy/authorizations/" + a["id"])
    ifx.must(made[-1] + "/password", {"password": "Test-" + name})
    who = basic(name, "Test-" + name)
    s, d, _ = ifx.call("/write" + ifx.q(db=name), "test,n=b value=1", auth=who, kind="text/plain")
    check("an account with name and password writes", s == 204, d)
    s, d, _ = ifx.call("/query" + ifx.q(db=name, q="select count(value) from test"), auth=who)
    check("and cannot read", s != 200 or not d["results"][0].get("series"), d)
finally:
    for path in made + ["/api/v2/buckets/" + b["id"]]:
        ifx.call(path, method="DELETE")
print("all fine")
