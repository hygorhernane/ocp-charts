"""helm test: the server answers, is closed, keeps rights apart, and finds what was stored. Uses a collection of its own."""
import os
import sys
import time

from q import PODS, SERVER, call, must, secret, token, wait

NAME = "chart_test"
failed = 0


def check(ok, text, detail=""):
    global failed
    failed += not ok
    print("ok" if ok else "NOT OK", text, "" if ok else str(detail)[:300])


wait(120)
check(True, "Qdrant answers")
s, d = call("/collections", key="")
check(s == 401, f"closed without a key ({s})", d)
s, d = call("/collections", key="wrong-key")
check(s == 401, f"a wrong key is refused ({s})", d)
s, d = call("/metrics", key="")
check(s == 401, f"its numbers are closed on this port too ({s})", d)
call(f"/collections/{NAME}?timeout=120", method="DELETE", timeout=130)
try:
    must(f"/collections/{NAME}?timeout=120", {"vectors": {"size": 3, "distance": "Cosine"}, "shard_number": 1}, "PUT", timeout=130)
    must(f"/collections/{NAME}/points?wait=true", {"points": [{"id": 1, "vector": [1, 0, 0], "payload": {"city": "Lisbon"}}, {"id": 2, "vector": [0, 1, 0], "payload": {"city": "Porto"}}]}, "PUT")
    ask = {"query": [0.9, 0.1, 0], "limit": 1, "with_payload": True}
    r = must(f"/collections/{NAME}/points/query", ask)["points"]
    check(r and r[0]["payload"]["city"] == "Lisbon", "stores points and finds the nearest", r)
    ro = secret("read-only-api-key")
    s, d = call(f"/collections/{NAME}/points/query", ask, key=ro)
    check(s == 200, f"the read-only key reads ({s})", d)
    s, d = call(f"/collections/{NAME}/points/delete", {"points": [1]}, key=ro)
    check(s == 403, f"and cannot delete ({s})", d)
    if os.environ["TOKENS"] == "true":
        soon = int(time.time()) + 300
        t = token({"exp": soon, "access": [{"collection": NAME, "access": "r"}]})
        s, d = call(f"/collections/{NAME}/points/query", ask, key=t)
        check(s == 200, f"a token for one collection reads it ({s})", d)
        s, d = call("/collections/another/points/query", ask, key=t)
        check(s == 403, f"and no other one ({s})", d)
        s, d = call(f"/collections/{NAME}/points/delete", {"points": [1]}, key=t)
        check(s == 403, f"and cannot delete ({s})", d)
        s, d = call("/collections", key=token({"exp": soon}))
        check(s in (401, 403), f"a token that names no rights has none ({s})", d)
        s, d = call(f"/collections/{NAME}", key=token({"exp": soon - 900, "access": "m"}))
        check(s in (401, 403), f"an old token is refused ({s})", d)
    if os.environ["RECOVER_FROM_URL"] != "true":
        s, d = call(f"/collections/{NAME}/snapshots/recover", {"location": SERVER + "/healthz"}, "PUT")
        check(s in (400, 403), f"fetches no backup from other addresses ({s})", d)
    c = must("/cluster")
    n = len(c["peers"])
    check(n == len(PODS) and c["raft_info"]["leader"], f"{n} server(s) in the group, one leads", c)
    if len(PODS) > 1:
        shards = must(f"/collections/{NAME}/cluster")
        have = len({shards["peer_id"], *(x["peer_id"] for x in shards["remote_shards"])}) if shards["local_shards"] else len({x["peer_id"] for x in shards["remote_shards"]})
        check(have >= int(os.environ["COPIES"]), f"new collections are spread over {have} servers", shards)
        for p in PODS:
            s, d = call(f"/collections/{NAME}/points/count", {"exact": True}, base=p)
            check(s == 200 and d["result"]["count"] == 2, f"{p.split('//')[1].split('.')[0]} knows both points", d)
finally:
    call(f"/collections/{NAME}?timeout=120", method="DELETE", timeout=130)
sys.exit(1 if failed else 0)
