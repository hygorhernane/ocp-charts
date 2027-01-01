"""helm test: OpenBao answers with its own certificate, is unlocked, keeps strangers out; and, if the chart set it up, a secret can be written and read."""
import os
import secrets
import time

import bao

bad, E = 0, os.environ


def check(what, ok, more=""):
    global bad
    bad += not ok
    print("ok    " if ok else "WRONG ", what, more, flush=True)


def refused(*a, **k):
    try:
        bao.call(*a, **k)
    except bao.Refused as e:
        return e.status in (400, 403)
    return False


h = bao.call("GET", "sys/health")
check("it answers, with a certificate of the right authority", True, h["version"])
check("it has been started for the first time", h["initialized"])
check("it is unlocked", not h["sealed"])
if h["initialized"] and not h["sealed"]:
    check("there is a leader", bool(bao.leader()), bao.leader())
    check("without a sign-in, nothing can be read", refused("GET", "sys/mounts"))
    check("nobody gets in with an invented token", refused("GET", "sys/mounts", token="s.invented"))
if E["SETUP"] and not bad:
    check("a wrong password is refused", refused("POST", f"auth/userpass/login/{E['ADMIN']}", {"password": "wrong"}))
    try:
        t = bao.call("POST", f"auth/userpass/login/{E['ADMIN']}", {"password": open("/keys/admin-password").read()})["auth"]["client_token"]
    except bao.Refused as e:
        t = ""
        print("skip   the rest: the password of the Secret is no longer the administrator's:", e)
    if t:
        word, path = secrets.token_hex(8), "secret/data/chart-test-" + secrets.token_hex(4)
        bao.call("POST", path, {"data": {"word": word}}, token=t)
        check("a secret is written and read", bao.call("GET", path, token=t)["data"]["data"]["word"] == word)
        bao.call("DELETE", path.replace("/data/", "/metadata/"), token=t)
        n = bao.call("GET", "sys/storage/raft/configuration", token=t)["data"]["config"]["servers"]
        check("all servers belong together", len(n) == int(E["REPLICAS"]), " ".join(s["node_id"] for s in n))
        for _ in range(20):      # shortly after a start or an update, a server may still be catching up
            healthy = bao.call("GET", "sys/storage/raft/autopilot/state", token=t)["data"]["healthy"]
            if healthy:
                break
            time.sleep(3)
        check("every server is healthy", healthy)
        if E["DEMO"]:
            d = bao.call("POST", "auth/userpass/login/demo", {"password": open("/keys/demo-password").read()})["auth"]["client_token"]
            check("demo: the example can be read", "username" in bao.call("GET", "secret/data/demo", token=d)["data"]["data"])
            check("demo: and nothing else", refused("GET", "sys/mounts", token=d) and refused("POST", "secret/data/demo", {"data": {}}, token=d))
        bao.call("POST", "auth/token/revoke-self", {}, token=t)
raise SystemExit(1 if bad else 0)
