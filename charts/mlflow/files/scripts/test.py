"""helm test: is it closed, and does it keep what programs send? Leaves nothing visible behind."""
import base64
import json
import os
import sys
import time
import urllib.error
import urllib.request

URL, ADMIN, PASSWORD = os.environ["SERVICE_URL"], os.environ["ADMIN_USER"], os.environ["ADMIN_PASSWORD"]
PROXY_URL, SITE_URL = os.environ.get("PROXY_URL"), os.environ.get("SITE_URL", "")
bad = 0


class Stay(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *a, **k):
        return None


OPENER = urllib.request.build_opener(Stay)


def call(path, body=None, login=(ADMIN, PASSWORD), method=None, headers=None, base=URL):
    h = dict(headers or {})
    if login:
        h["Authorization"] = "Basic " + base64.b64encode(":".join(login).encode()).decode()
    if isinstance(body, dict):
        body, h["Content-Type"] = json.dumps(body).encode(), "application/json"
    try:
        with OPENER.open(urllib.request.Request(base + path, body, h, method=method), timeout=30) as r:
            return r.status, r.read(), r.headers
    except urllib.error.HTTPError as e:
        return e.code, e.read(), e.headers
    except OSError as e:
        return 0, str(e).encode(), {}


def check(good, text, detail=b""):
    global bad
    bad += not good
    print("ok" if good else "FAILED", text, "" if good else detail[:300].decode(errors="replace"), flush=True)


def must(path, body=None, method=None):
    status, data, _ = call(path, body, method=method)
    if status != 200:
        check(False, f"{path} ({status})", data)
        sys.exit(1)
    return json.loads(data or b"{}")


for _ in range(60):
    s, d, _h = call("/health", login=None)
    if s == 200:
        break
    time.sleep(3)
check(s == 200, "MLflow is healthy", d)

SEARCH = "/api/2.0/mlflow/experiments/search?max_results=5"
s, d, _h = call(SEARCH, login=None)
check(s == 401, f"closed without sign-in ({s})", d)
s, d, _h = call(SEARCH, login=(ADMIN, "wrong-password-1"))
check(s == 401, "a wrong password is refused", d)
s, d, _h = call("/metrics", login=None)
check(s == 401, "its numbers are closed too", d)
s, d, _h = call(SEARCH, login=None, headers={"X-Forwarded-Email": ADMIN, "X-Forwarded-User": ADMIN, "X-Forwarded-Groups": "admins"})
check(s == 401, "invented headers with a name open nothing", d)
s, d, _h = call(SEARCH, headers={"Host": "another-name.example"})
check(s == 403, f"a name that is not its own is refused ({s})", d)
s, d, _h = call("/ajax-api/3.0/mlflow/assistant/config")
s2, d, _h = call("/ajax-api/3.0/mlflow/assistant/message", {"message": "hello"})
check(s == s2 == 403, f"the Assistant, which could run commands in the pod, is closed even for the administrator ({s}, {s2})", d)
s, d, _h = call("/ajax-api/3.0/mlflow/gateway/secrets/config")
check(s == 200 and not json.loads(d)["using_default_passphrase"], "stored keys of AI services are encrypted with a key of your own", d)

if PROXY_URL:
    host = {"Host": SITE_URL.split("://")[1], "X-Forwarded-Proto": SITE_URL.split("://")[0]}
    s, d, h = call("/", login=None, base=PROXY_URL, headers=host)
    check(s in (302, 307) and "redirect_uri=" in (h.get("Location") or ""), f"the page sends people to the company sign-in ({s})", d)
    s, d, _h = call("/ajax" + SEARCH.replace("/api", "-api", 1), login=None, base=PROXY_URL, headers=host)
    check(s == 401, f"and answers nothing without it ({s})", d)

NAME = "chart-test"
s, d, _h = call(f"/api/2.0/mlflow/experiments/get-by-name?experiment_name={NAME}")
if s == 200:
    found = json.loads(d)["experiment"]
    experiment = found["experiment_id"]
    if found["lifecycle_stage"] == "deleted":
        must("/api/2.0/mlflow/experiments/restore", {"experiment_id": experiment})
else:
    experiment = must("/api/2.0/mlflow/experiments/create", {"name": NAME})["experiment_id"]
now = int(time.time() * 1000)
run = must("/api/2.0/mlflow/runs/create", {"experiment_id": experiment, "start_time": now, "run_name": "helm test"})["run"]["info"]
must("/api/2.0/mlflow/runs/log-metric", {"run_id": run["run_id"], "key": "score", "value": 0.5, "timestamp": now})
got = must(f"/api/2.0/mlflow/runs/get?run_id={run['run_id']}")["run"]["data"]["metrics"]
check(got and got[0]["value"] == 0.5, "a run and its number are kept")
where = "/api/2.0/mlflow-artifacts/artifacts/" + run["artifact_uri"].split(":/", 1)[1].lstrip("/") + "/note.txt"
s, d, _h = call(where, b"kept", method="PUT", headers={"Content-Type": "text/plain"})
s2, d2, _h = call(where)
check(s == 200 and d2 == b"kept", f"a file is stored and read again ({os.environ['STORE']})", d + d2)
call(where, method="DELETE")
must("/api/2.0/mlflow/runs/delete", {"run_id": run["run_id"]})
must("/api/2.0/mlflow/experiments/delete", {"experiment_id": experiment})
sys.exit(1 if bad else 0)
