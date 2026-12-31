"""Makes the keys of the authority once and never again. Runs between and after the calls of the step program:
root: takes the root key there is (yours, or an earlier one), else the new one. store: puts everything into Secrets, unless they exist.
Uses Python's own library and a service account that may create Secrets, and read only the three of this installation."""
import base64
import hashlib
import json
import os
import secrets
import shutil
import ssl
import string
import sys
import urllib.error
import urllib.request

WORK, SA = "/work", "/var/run/secrets/kubernetes.io/serviceaccount"
NAME, NS = os.environ["NAME"], open(f"{SA}/namespace").read().strip()
CA, ROOT, ADMIN = f"{NAME}-ca", f"{NAME}-root-key", f"{NAME}-provisioner"
LABELS = json.loads(os.environ["LABELS"])


def api(method, kind, name="", body=None):
    host = f"https://{os.environ['KUBERNETES_SERVICE_HOST']}:{os.environ['KUBERNETES_SERVICE_PORT']}"
    r = urllib.request.Request(f"{host}/api/v1/namespaces/{NS}/{kind}" + (f"/{name}" if name and method != "POST" else ""), method=method,
                               data=json.dumps(body).encode() if body else None,
                               headers={"Authorization": "Bearer " + open(f"{SA}/token").read().strip(), "Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(r, timeout=30, context=ssl.create_default_context(cafile=f"{SA}/ca.crt")) as a:
            return json.load(a)
    except urllib.error.HTTPError as e:
        if (method, e.code) in (("GET", 404), ("POST", 409)):
            return None
        raise SystemExit(f"Kubernetes: {method} {kind} {name} answered {e.code}: {e.read()[:300].decode(errors='replace')}")


def secret(name):
    s = api("GET", "secrets", name)
    return s and {k: base64.b64decode(v) for k, v in s["data"].items()}


def make(kind, name, data, note):
    meta = {"name": name, "labels": LABELS, "annotations": {"step-ca/about": note}}
    body = {"apiVersion": "v1", "metadata": meta}
    if kind == "secrets":
        body |= {"kind": "Secret", "type": "Opaque", "data": {k: base64.b64encode(v).decode() for k, v in data.items()}}
    else:
        body |= {"kind": "ConfigMap", "data": {k: v.decode() for k, v in data.items()}}
    made = api("POST", kind, name, body) is not None
    print(f"{'made' if made else 'was there'}: {body['kind']} {name}")
    return made


def read(path, default=None):
    if default is not None and not os.path.exists(path):
        return default
    with open(path, "rb") as f:
        return f.read()


def fingerprint(pem):
    der = ssl.PEM_cert_to_DER_cert(pem.decode()[pem.decode().index("-----BEGIN CERTIFICATE"):])
    return hashlib.sha256(der).hexdigest()


def passwords():
    os.mkdir(f"{WORK}/new-root")
    for f in ("root-password", "password", "admin-password"):
        with open(f"{WORK}/{f}", "x") as out:
            out.write("".join(secrets.choice(string.ascii_letters + string.digits) for _ in range(40)))


def root():
    own, old = "/own-root", secret(ROOT)
    if os.path.isdir(own):
        files, say = {k: read(f"{own}/{k}", b"" if k == "password" else None) for k in ("root_ca.crt", "root_ca_key", "password")}, "your root key"
    elif old:
        files, say = old, f"the root key of the Secret {ROOT}"
    else:
        new = f"{WORK}/new-root"
        files = {"root_ca.crt": read(f"{new}/root_ca.crt"), "root_ca_key": read(f"{new}/root_ca_key"), "password": read(f"{WORK}/root-password")}
        say = "a new root key"
    os.mkdir(f"{WORK}/root")
    for k, v in files.items():
        with open(f"{WORK}/root/{k}", "wb") as f:
            f.write(v)
    if not secret(CA):
        # The public certificate is there, its keys are not: they were lost, and a new authority is not what anybody wants without knowing.
        known = api("GET", "configmaps", f"{NAME}-root")
        if known and known["data"]["fingerprint"] != fingerprint(files["root_ca.crt"]):
            raise SystemExit(f"The keys of this authority are gone: there is no Secret {CA}, but the ConfigMap {NAME}-root has the certificate that "
                             f"your clients trust. Put the Secret back from your copy, or the root key as Secret {ROOT}. "
                             "Only to begin with a new authority that nobody trusts yet, delete the ConfigMap.")
        print("a new intermediate key will be signed by", say)


def store():
    if os.environ["OWN_CA"]:
        certificate = read("/own-ca/root_ca.crt")
    else:
        old = secret(CA)
        if not old:
            top = {k: read(f"{WORK}/root/{k}") for k in ("root_ca.crt", "root_ca_key", "password")}
            if not os.path.isdir("/own-root"):
                make("secrets", ROOT, top, "The root key. Nothing in the cluster needs it: keep a copy offline and delete this Secret")
                if secret(ROOT)["root_ca.crt"] != top["root_ca.crt"]:
                    raise SystemExit("another Job was faster. This one tries again")
            make("secrets", CA, {"root_ca.crt": top["root_ca.crt"], "intermediate_ca.crt": read(f"{WORK}/intermediate_ca.crt"),
                                 "intermediate_ca_key": read(f"{WORK}/intermediate_ca_key"), "password": read(f"{WORK}/password")},
                 "The keys of the authority. They are never made again: keep a copy")
            old = secret(CA)
        else:
            print("was there: Secret", CA)
        certificate = old["root_ca.crt"]
    if os.environ["ADMIN"]:
        k = json.loads(read(f"{WORK}/admin_key.json"))
        short = ".".join((k["protected"], k["encrypted_key"], k["iv"], k["ciphertext"], k["tag"]))
        make("secrets", ADMIN, {"password": read(f"{WORK}/admin-password"), "key.json": read(f"{WORK}/admin_pub.json"), "encrypted-key": short.encode()},
             "The password with which people and programs ask for certificates")
    body = {"ca.crt": certificate, "fingerprint": fingerprint(certificate).encode()}
    if not make("configmaps", f"{NAME}-root", body, "The certificate that clients trust. It is public"):
        now = api("GET", "configmaps", f"{NAME}-root")
        if now["data"] != {k: v.decode() for k, v in body.items()}:
            now["data"] = {k: v.decode() for k, v in body.items()}
            api("PUT", "configmaps", f"{NAME}-root", now)
            print("the ConfigMap has the new certificate")
    print("fingerprint of the root certificate:", fingerprint(certificate))
    shutil.rmtree(f"{WORK}/root", ignore_errors=True)


{"passwords": passwords, "root": root, "store": store}[sys.argv[1]]()
