"""helm test: asks the running Vaultwarden through its Service."""
import json
import os

import vault

ON = {k: os.environ[k] == "true" for k in ("REGISTRATION", "ADMIN", "DEMO")}
failed = 0


def check(what, good, more=""):
    global failed
    failed += not good
    print("ok    " if good else "FAILED", what, "" if good else more, flush=True)


vault.wait(120)
w = vault.Web()
s, d = w.call("/alive")
check("Vaultwarden answers and reaches its database", s == 200, d)
s, d = w.call("/", headers={"Accept": "text/html"})
check("the web page is there", s == 200 and "<app-root>" in d, s)
s, d = w.call("/api/config")
check("the apps get the public address " + os.environ["PUBLIC_URL"], s == 200 and d["environment"]["vault"] == os.environ["PUBLIC_URL"], d)
s, d = w.call("/identity/connect/token", form={"grant_type": "password", "username": "nobody@example.com", "password": "wrong", "scope": "api offline_access",
                                             "client_id": "web", "deviceType": 9, "deviceIdentifier": "helm-test", "deviceName": "helm test"})
check("a wrong password is refused", s == 400, s)
s, d = w.call("/api/sync")
check("without signing in nothing is shown", s == 401, s)
if not ON["REGISTRATION"]:
    s, d = w.call("/identity/accounts/register/send-verification-email", {"email": "stranger@example.net", "name": "Stranger"})
    check("a stranger cannot open an account", s == 400 and "not allowed" in vault.reason(d), f"{s} {d}")
if ON["ADMIN"]:
    s, _ = vault.admin("wrong")
    check("/admin refuses a wrong password", s in (401, 429), s)
    with open("/secrets/admin-token", encoding="utf-8") as f:
        token = f.read().strip()
    if token.startswith("$argon2"):
        print("       /admin is not tried: the Secret has only the hash of its password")
    else:
        s, page = vault.admin(token)
        if s == 429:
            print("       /admin has had too many tries in the last minutes and is not tried")
        else:
            check("/admin takes the password of the Secret", s == 200, s)
            s, people = page.call("/admin/users")
            check("the administrator sees the list of people, and no passwords", s == 200 and "assword\"" not in json.dumps([list(p) for p in people]), s)
else:
    s, d = w.call("/admin")
    check("/admin is off", s in (200, 404) and "disabled" in str(d).lower(), f"{s} {str(d)[:100]}")
if ON["DEMO"]:
    with open("/secrets/demo-password", encoding="utf-8") as f:
        me = vault.Safe("demo@example.com", f.read().strip())
    s, d = me.sign_in()
    check("the demo's person signs in", s == 200, f"{s} {vault.reason(d)}")
    if s == 200:
        got = me.entries()
        check(f"the demo's safe opens: {len(got)} entries", got.get("Example office Wi-Fi") == "Blue-Whale-Sings-42", list(got))
raise SystemExit(f"{failed} checks failed" if failed else 0)
