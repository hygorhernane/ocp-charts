# helm test: is pgAdmin closed to strangers, does the administrator get in, are the prepared servers there? With the demo it also asks the database.
import http.cookiejar, json, os, re, sys, urllib.error, urllib.parse, urllib.request
H, bad = os.environ["PGADMIN"], 0
def say(good, text):
    global bad
    print("ok" if good else "FAILED", text, flush=True); bad |= not good; return good
class Stay(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *a): return None
def browser():
    jar = http.cookiejar.CookieJar(policy=http.cookiejar.DefaultCookiePolicy(secure_protocols=("http", "https", "wss")))      # inside the cluster the page is not on https
    o = urllib.request.build_opener(urllib.request.HTTPCookieProcessor(jar), Stay)
    def call(path, form=None, body=None, method=None, **headers):
        data = urllib.parse.urlencode(form).encode() if form is not None else json.dumps(body).encode() if body is not None else None
        if body is not None: headers["Content-Type"] = "application/json"
        try: r = o.open(urllib.request.Request(H + path, data=data, headers={k.replace("_", "-"): v for k, v in headers.items()}, method=method), timeout=60)
        except urllib.error.HTTPError as e: r = e
        return r.status, r.read().decode("utf-8", "replace"), r.headers.get("Location", "")
    return call
def sign_in(email, password):
    call = browser(); _, page, _ = call("/login"); m = re.search(r'csrfToken"?:\s*"([^"]+)"', page)
    code, _, to = call("/authenticate/login", form={"csrf_token": m[1] if m else "", "email": email, "password": password, "internal_button": "Login"})
    return call, call("/browser/")[0]
code, _, to = browser()("/browser/")
say(code == 302 and "login" in to, f"closed to strangers ({code}, sent to the sign-in page)")
if os.environ["OIDC"] == "true": say("oauth2" in browser()("/login")[1].lower(), "the sign-in page offers the company sign-in")
# Not with the administrator's name: pgAdmin locks an account after three wrong passwords.
say(sign_in("nobody@example.com", "wrong-password-1")[1] != 200, "a stranger's password is refused")
call, code = sign_in(os.environ["ADMIN_EMAIL"], open("/secrets/admin-password", encoding="utf-8").read().strip())
if say(code == 200, f"the administrator signs in ({code}; not after a change of the password in pgAdmin)"):
    js = call("/browser/js/utils.js")[1] + call("/browser/")[1]; t = re.search(r"csrf_token'?\]?\s*[=:]\s*['\"]([^'\"]+)", js)[1]; h = {"X_pgA_CSRFToken": t}
    found = {}
    for g in json.loads(call("/browser/server_group/nodes/", **h)[1])["data"]:
        for s in json.loads(call(f"/browser/server/nodes/{g['_id']}/", **h)[1])["result"] or []: found[s["label"]] = (g["_id"], s["_id"])
    want = [s["Name"] for s in json.load(open("/settings/servers.json", encoding="utf-8"))["Servers"].values()]
    say(all(w in found for w in want), f"prepared servers: {', '.join(want) or 'none asked for'}")
    if os.environ["DEMO"] == "true" and "Example shop" in found:
        g, s = found["Example shop"]
        call(f"/browser/server/obj/{g}/{s}", body={"username": "shop"}, method="PUT", **h)      # each person says once with which database user
        code, text, _ = call(f"/browser/server/connect/{g}/{s}", form={"username": "shop", "password": open("/demo/db-password", encoding="utf-8").read().strip()}, **h)
        say(code == 200 and '"connected":true' in text.replace(" ", ""), f"connects to the example database ({code})")
        code, text, _ = call(f"/browser/database/nodes/{g}/{s}/", **h); say('"shop"' in text, f"and sees its content ({code})")
sys.exit(bad)
