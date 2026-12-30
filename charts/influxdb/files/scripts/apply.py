"""Makes the buckets and accounts of the values, and keeps them that way. Never deletes a bucket."""
import json

import ifx

MARK = "made by the Helm chart: "
OLD = "/private/legacy/authorizations"
org = ifx.wait()
with open("/wanted/wanted.json", encoding="utf-8") as f:
    want = json.load(f)
have = ifx.buckets(org)
for b in want["buckets"]:
    rules = [{"type": "expire", "everySeconds": b["seconds"]}] if b["seconds"] else []
    old = have.get(b["name"])
    if not old:
        have[b["name"]] = ifx.must("/api/v2/buckets", {"orgID": org, "name": b["name"], "description": b["description"], "retentionRules": rules})
        print("bucket made:", b["name"])
    elif (sum(r["everySeconds"] for r in old["retentionRules"]), old.get("description", "")) != (b["seconds"], b["description"]):
        ifx.must("/api/v2/buckets/" + old["id"], {"description": b["description"], "retentionRules": rules or [{"type": "expire", "everySeconds": 0}]}, "PATCH")
        print("bucket changed:", b["name"])

there = {a["token"]: a for a in ifx.must(OLD + ifx.q(orgID=org))["authorizations"] or []}
for a in want["accounts"]:
    missing = [n for n in a["read"] + a["write"] if n not in have]
    if missing:
        raise SystemExit(f"chart: account {a['name']}: there is no bucket {missing}")
    rights = [{"action": x, "resource": {"type": "buckets", "id": have[n]["id"], "orgID": org}} for x in ("read", "write") for n in a[x]]
    old = there.pop(a["name"], None)
    if old and not old["description"].startswith(MARK):
        raise SystemExit(f"chart: the account {a['name']} exists and was not made by this chart; delete it or use another name")
    key = lambda p: (p["action"], p["resource"].get("id"))
    if old and sorted(map(key, old["permissions"])) != sorted(map(key, rights)):
        ifx.must(f"{OLD}/{old['id']}", method="DELETE")
        old = None
    if not old:
        old = ifx.must(OLD, {"token": a["name"], "orgID": org, "status": "active", "description": MARK + a["name"], "permissions": rights})
        print("account made:", a["name"])
    s, d, _ = ifx.call(f"{OLD}/{old['id']}/password", {"password": ifx.secret("password", "/accounts/" + a["name"])})
    if s != 204:
        raise SystemExit(f"chart: the password of account {a['name']} was refused: {d.get('message', d) if isinstance(d, dict) else d}")
for a in there.values():
    if a["description"].startswith(MARK):
        ifx.must(f"{OLD}/{a['id']}", method="DELETE")
        print("account deleted, it is no longer in the values:", a["token"])
print("buckets and accounts are as wanted")
