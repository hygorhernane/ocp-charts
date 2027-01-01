"""Before every start of a server: writes what differs between servers, and decides whether this one may begin a new, empty OpenBao.
Only the first server may, and only when its own volume is empty and every other server says that it has nothing either. A first server
that lost its volume must come back to the others, never begin again beside them."""
import hashlib
import http.client
import json
import os
import ssl
import sys
import time

DATA, OUT = "/openbao/data", "/run/bao/server.json"
POD, DOMAIN, N = os.environ["POD_NAME"], os.environ["DOMAIN"], int(os.environ["REPLICAS"])
BASE, ME = POD.rsplit("-", 1)[0], int(POD.rsplit("-", 1)[1])
HOSTS = [f"{BASE}-{i}.{DOMAIN}" for i in range(N) if i != ME]


def say(*a):
    print(*a, flush=True)


def begun(host):
    """True or False as the other server says; None if it does not answer."""
    try:
        c = http.client.HTTPSConnection(host, 8200, timeout=5, context=ssl.create_default_context(cafile="/tls/ca.crt"))
        c.request("GET", "/v1/sys/health")
        return json.load(c.getresponse())["initialized"]
    except (OSError, ValueError, KeyError, http.client.HTTPException):
        return None


def may_begin():
    if ME:
        return False
    used, start, told = os.path.exists(f"{DATA}/vault.db"), time.time(), 0
    while HOSTS:
        states = {h: begun(h) for h in HOSTS}
        if True in states.values():
            say("the other servers have the data: this one belongs to them")
            return False
        if None not in states.values():
            break
        if used and time.time() - start > 60:
            say("the others do not answer. This server has data of its own and starts with it")
            return False
        if time.time() - told > 30:
            say("waiting for an answer of", *(h.split(".")[0] for h, s in states.items() if s is None))
            told = time.time()
        time.sleep(3)
    return True


def seal():
    mode = os.environ["MODE"]
    if mode == "external":
        return json.load(open("/config/seal.json"))
    if mode != "auto":
        return None
    key = open("/unseal/unseal-key", "rb").read()
    if len(key) != 32:
        sys.exit(f"the unseal key must have exactly 32 bytes, and has {len(key)}")
    # The name of the key comes from the key. So a different key is noticed here, with words, and not as a riddle in the log.
    name, mark = hashlib.sha256(b"openbao unseal key" + key).hexdigest()[:16], f"{DATA}/unseal-key-name"
    if os.path.exists(mark):
        if open(mark).read() != name:
            sys.exit("The data of this server was locked with another unseal key. Put the Secret with the old key back from your copy.")
    else:
        with open(mark + ".new", "w") as f:
            f.write(name)
        os.replace(mark + ".new", mark)
    return {"static": {"current_key_id": name, "current_key": "file:///unseal/unseal-key"}}


raft, out = {"path": DATA, "node_id": POD}, {}
if s := seal():
    out["seal"] = s
if s and may_begin():
    out["initialize"] = json.load(open("/config/initialize.json"))
elif HOSTS:
    raft["retry_join"] = [{"leader_api_addr": f"https://{h}:8200", "leader_ca_cert_file": "/tls/ca.crt"} for h in HOSTS]
out["storage"] = {"raft": raft}
with open(OUT, "w") as f:
    json.dump(out, f, indent=1)
say(f"{POD}:", "may begin a new OpenBao if its volume is empty" if "initialize" in out else "starts with its data, or joins the others")
