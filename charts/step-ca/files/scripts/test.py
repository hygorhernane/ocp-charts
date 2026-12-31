"""helm test: the certificate that step got just before is good, the authority shows the right root, ACME answers, strangers get nothing."""
import hashlib
import json
import os
import ssl
import urllib.error
import urllib.request

URL, bad = os.environ["URL"], 0
trust = ssl.create_default_context(cafile="/root-ca/ca.crt")


def check(what, ok, more=""):
    global bad
    bad += not ok
    print("ok    " if ok else "WRONG ", what, more)


def get(path, data=None):
    try:
        with urllib.request.urlopen(urllib.request.Request(URL + path, data=data, headers={"Content-Type": "application/json"}), timeout=20, context=trust) as r:
            return r.status, r.read()
    except urllib.error.HTTPError as e:
        return e.code, e.read()


check("the authority answers, with a certificate of its own root", b"ok" in get("/health")[1])
pem = json.loads(get("/roots")[1])["crts"][0]
mark = hashlib.sha256(ssl.PEM_cert_to_DER_cert(pem)).hexdigest()
check("it shows the root that is in the ConfigMap", mark == open("/root-ca/fingerprint").read().strip(), mark[:16] + "...")
if os.environ["ACME"]:
    code, body = get(f"/acme/{os.environ['ACME']}/directory")
    check("ACME directory", code == 200 and URL.split("//")[1].split(":")[0] in json.loads(body)["newOrder"], json.loads(body).get("newOrder", ""))
code, _ = get("/1.0/sign", json.dumps({"csr": "", "ott": "nonsense"}).encode())
check("no certificate without permission", code in (400, 401, 403), f"answer {code}")
if os.path.exists("/work/test.crt"):
    c = ssl.create_default_context(cafile="/root-ca/ca.crt")
    c.load_cert_chain("/work/test.crt", "/work/test.key")      # fails if the key does not belong to it
    check("a certificate with the password sign-in, checked against the root by step", True)
raise SystemExit(1 if bad else 0)
