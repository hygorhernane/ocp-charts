"""Makes the passwords and the unseal key once, puts them into one Secret, and never changes them. Runs as a Job before the first start."""
import base64
import json
import os
import secrets
import ssl
import string
import urllib.error
import urllib.request

SA, E = "/var/run/secrets/kubernetes.io/serviceaccount", os.environ
NAME, NS = E["NAME"], open(f"{SA}/namespace").read().strip()
URL = f"https://{E['KUBERNETES_SERVICE_HOST']}:{E['KUBERNETES_SERVICE_PORT']}/api/v1/namespaces/{NS}/secrets"


def api(method, path="", body=None, kind="application/json"):
    r = urllib.request.Request(URL + path, method=method, data=json.dumps(body).encode() if body else None,
                               headers={"Authorization": "Bearer " + open(f"{SA}/token").read().strip(), "Content-Type": kind})
    try:
        with urllib.request.urlopen(r, timeout=30, context=ssl.create_default_context(cafile=f"{SA}/ca.crt")) as a:
            return json.load(a)
    except urllib.error.HTTPError as e:
        if (method, e.code) in (("GET", 404), ("POST", 409)):
            return None
        raise SystemExit(f"Kubernetes: {method} {NAME} answered {e.code}: {e.read()[:300].decode(errors='replace')}")


def word():
    return "".join(secrets.choice(string.ascii_letters + string.digits) for _ in range(40)).encode()


make = {k: secrets.token_bytes(32) if k == "unseal-key" else word() for k in E["WANTED"].split()}
make = {k: base64.b64encode(v).decode() for k, v in make.items()}
old = api("GET", f"/{NAME}")
if old is None:
    meta = {"name": NAME, "labels": json.loads(E["LABELS"]), "annotations": {"openbao/about": "Made once, never again. Keep a copy outside the cluster"}}
    if api("POST", body={"apiVersion": "v1", "kind": "Secret", "metadata": meta, "type": "Opaque", "data": make}) is None:
        raise SystemExit("another Job was faster. This one tries again")
    print("made: Secret", NAME, "with", *make)
else:
    new = {k: v for k, v in make.items() if k not in (old.get("data") or {})}
    if new:
        api("PATCH", f"/{NAME}", {"metadata": {"resourceVersion": old["metadata"]["resourceVersion"]}, "data": new}, "application/merge-patch+json")
    print("was there: Secret", NAME, *(["- added:"] + list(new) if new else []))
