"""A snapshot of every collection on every server; keeps the newest ones and deletes the others."""
import os
import sys
import time

from q import PODS, call, wait

keep, bad = int(os.environ["KEEP"]), 0
wait(120)
for pod in PODS:
    name = pod.split("//")[1].split(".")[0]
    s, d = call("/collections", base=pod)
    if s != 200:
        bad += 1
        print(f"chart: {name} does not answer: {s} {str(d)[:200]}")
        continue
    for c in sorted(x["name"] for x in d["result"]["collections"]):
        t = time.time()
        s, d = call(f"/collections/{c}/snapshots?wait=true", {}, base=pod, timeout=3600)
        if s != 200:
            bad += 1
            print(f"chart: {name} {c}: no snapshot: {s} {str(d)[:300]}")
            continue
        r = d["result"]
        print(f"chart: {name} {c}: {r['name']}, {r['size'] / 1048576:.1f} MiB, {time.time() - t:.1f}s")
        s, d = call(f"/collections/{c}/snapshots", base=pod)
        old = sorted((x for x in d["result"] if x.get("creation_time")), key=lambda x: x["creation_time"], reverse=True)[keep:] if s == 200 else []
        for x in old:
            s, d = call(f"/collections/{c}/snapshots/{x['name']}?wait=true", method="DELETE", base=pod)
            print(f"chart: {name} {c}: old one {x['name']} {'deleted' if s == 200 else f'not deleted: {s}'}")
print("chart: backup", "FAILED" if bad else "complete")
sys.exit(1 if bad else 0)
