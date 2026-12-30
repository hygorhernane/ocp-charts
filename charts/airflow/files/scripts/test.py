# helm test: do all parts work, is Airflow closed to strangers, does the administrator get in? With the demo it also runs it.
import json, os, sys, time, urllib.error, urllib.request

base, bad = f"http://{os.environ['SERVICE']}:{os.environ['PORT']}", False


def say(good, text):
    global bad
    bad |= not good
    print("ok" if good else "FAILED", text, flush=True)
    return good


def call(path, data=None, token=None, method=None):
    h = {"Content-Type": "application/json", "Accept": "application/json"}
    if token:
        h["Authorization"] = "Bearer " + token
    r = urllib.request.Request(base + path, None if data is None else json.dumps(data).encode(), h, method=method)
    try:
        with urllib.request.urlopen(r, timeout=30) as a:
            t = a.read().decode()
            return a.status, json.loads(t) if t[:1] in "{[" else t
    except urllib.error.HTTPError as e:
        return e.code, e.read().decode()[:300]
    except OSError as e:
        return 0, str(e)


parts = ["metadatabase", "scheduler", "dag_processor"] + (["triggerer"] if os.environ["TRIGGERER"] == "true" else [])
for _ in range(30):
    _, health = call("/api/v2/monitor/health")
    state = {p: (health.get(p) or {}).get("status") for p in parts} if isinstance(health, dict) else {"answer": health}
    if all(s == "healthy" for s in state.values()):
        break
    time.sleep(4)
say(all(s == "healthy" for s in state.values()), "all parts report: " + ", ".join(f"{k} {v}" for k, v in state.items()))
c, _ = call("/api/v2/dags")
say(c == 401, f"closed to strangers ({c})")
c, _ = call("/auth/token", {"username": "admin", "password": "wrong-password"})
say(c in (400, 401, 403), f"a wrong password is refused ({c})")
if os.path.exists("/secrets/admin-password"):
    c, a = call("/auth/token", {"username": os.environ["ADMIN_USER"], "password": open("/secrets/admin-password").read().strip()})
    if say(c in (200, 201) and "access_token" in a, f"the administrator signs in ({c})"):
        token = a["access_token"]
        c, a = call("/api/v2/importErrors", token=token)
        say(c == 200, f"workflow files with errors: {a['total_entries'] if c == 200 else a}")
        if os.environ["DEMO"] == "true":
            for _ in range(30):
                c, a = call("/api/v2/dags/shop_report", token=token)
                if c == 200:
                    break
                time.sleep(3)
            say(c == 200, "the demo workflow was found")
            c, a = call("/api/v2/dags/shop_report/dagRuns", {"logical_date": None}, token)
            say(c == 200, f"start it ({c if c == 200 else a})")
            run, state = a["dag_run_id"] if c == 200 else "", ""
            for _ in range(80):
                c, a = call(f"/api/v2/dags/shop_report/dagRuns/{run}", token=token)
                state = a.get("state") if c == 200 else a
                if state in ("success", "failed"):
                    break
                time.sleep(3)
            _, a = call(f"/api/v2/dags/shop_report/dagRuns/{run}/taskInstances", token=token)
            tasks = a.get("task_instances", []) if isinstance(a, dict) else []
            say(state == "success", f"it ran: {state}, " + ", ".join(sorted(f"{t['task_id']} {t['state']}" for t in tasks)))
            for _ in range(5):
                _, a = call(f"/api/v2/dags/shop_report/dagRuns/{run}/taskInstances/report/logs/1?full_content=true", token=token)
                if "orders" in json.dumps(a):
                    break
                time.sleep(4)
            say("Portugal" in json.dumps(a), "its log can be read" if "Portugal" in json.dumps(a) else f"its log: {json.dumps(a)[:900]}")
sys.exit(bad)
