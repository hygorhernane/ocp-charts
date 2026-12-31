"""A small client of Vaultwarden. It encrypts as the Bitwarden apps do, so the server never sees a password."""
import base64
import hashlib
import hmac
import http.cookiejar
import json
import os
import ssl
import time
import urllib.error
import urllib.parse
import urllib.request
import uuid

import crypto

SERVER = os.environ.get("SERVER", "")
ROUNDS = 600000
CA = os.environ.get("CA_FILE") or None


def b64(x):
    return base64.b64encode(x).decode()


class Web:
    """Remembers cookies, as a browser does."""

    def __init__(self):
        self.tls = ssl.create_default_context(cafile=CA)
        self.tls.verify_flags &= ~ssl.VERIFY_X509_STRICT      # certificates made by hand often lack an extension that Python insists on
        self.jar = http.cookiejar.CookieJar()
        self.open = urllib.request.build_opener(urllib.request.HTTPCookieProcessor(self.jar), urllib.request.HTTPSHandler(context=self.tls), Stay()).open
        self.token = ""

    def call(self, path, body=None, form=None, method=None, headers=None, timeout=60):
        """Answers (status, data). body: sent as JSON; form: as a web form."""
        h = {"Accept": "application/json", "Bitwarden-Client-Name": "web", "Bitwarden-Client-Version": "2026.11.0", **(headers or {})}
        data = None
        if form is not None:
            data, h["Content-Type"] = urllib.parse.urlencode(form).encode(), "application/x-www-form-urlencoded"
        elif body is not None:
            data, h["Content-Type"] = json.dumps(body).encode(), "application/json"
        if self.token:
            h["Authorization"] = "Bearer " + self.token
        r = urllib.request.Request(SERVER + path, data, h, method=method or ("GET" if data is None else "POST"))
        try:
            with self.open(r, timeout=timeout) as a:
                s, t = a.status, a.read()
        except urllib.error.HTTPError as e:
            s, t = e.code, e.read()
        except OSError as e:
            return 0, repr(e)
        try:
            return s, json.loads(t)
        except ValueError:
            return s, t.decode(errors="replace")

    def must(self, path, *a, **k):
        s, d = self.call(path, *a, **k)
        if not 200 <= s < 300:
            raise SystemExit(f"chart: {path} answered {s}: {reason(d)}")
        return d


class Stay(urllib.request.HTTPRedirectHandler):
    """Never follows to another address: the public one may not be reachable from inside."""

    def redirect_request(self, *a):
        return None


def reason(d):
    return str((d.get("errorModel") or d).get("message", d) if isinstance(d, dict) else d)[:300]


def wait(seconds=600):
    for _ in range(seconds // 2):
        s, _d = Web().call("/alive", timeout=5)
        if s == 200:
            return
        time.sleep(2)
    raise SystemExit("chart: Vaultwarden does not answer")


def admin(token):
    """The administration page's session. Answers (status, session): 200 signed in, 401 wrong, 429 too many tries."""
    w = Web()
    s, _d = w.call("/admin", form={"token": token})
    if s == 200 and not any(c.name == "VW_ADMIN" for c in w.jar):
        s = 500              # the page came back with a message instead of a session
    for c in w.jar:
        c.secure = False      # inside the cluster we talk to the pod without the router's HTTPS
    return s, w


class Safe(Web):
    """One person's safe."""

    def __init__(self, mail, password):
        super().__init__()
        self.mail, self.password = mail.lower(), password
        master = hashlib.pbkdf2_hmac("sha256", password.encode(), self.mail.encode(), ROUNDS)
        self.proof = b64(hashlib.pbkdf2_hmac("sha256", master, password.encode(), 1))
        self.wrap = b"".join(hmac.new(master, x + b"\x01", hashlib.sha256).digest() for x in (b"enc", b"mac"))
        self.key = self.private = None
        self.teams = {}

    def register(self, name, invitation=None):
        """invitation: (id, token) from the mail, or nothing where no mail is set."""
        key, (public, private) = os.urandom(64), crypto.rsa_pair()
        want = {"email": self.mail, "masterPasswordHash": self.proof, "masterPasswordHint": None, "kdf": 0, "kdfIterations": ROUNDS,
                "userSymmetricKey": crypto.seal(self.wrap, key), "userAsymmetricKeys": {"publicKey": b64(public), "encryptedPrivateKey": crypto.seal(key, private)}}
        if invitation:
            want.update(organizationUserId=invitation[0], orgInviteToken=invitation[1])
        else:
            s, token = self.call("/identity/accounts/register/send-verification-email", {"email": self.mail, "name": name})
            if s != 200:
                return s, token
            want["emailVerificationToken"] = token
        return self.call("/identity/accounts/register/finish", want)

    def sign_in(self):
        s, d = self.call("/identity/connect/token", form={
            "grant_type": "password", "username": self.mail, "password": self.proof, "scope": "api offline_access", "client_id": "web",
            "deviceType": 9, "deviceIdentifier": str(uuid.uuid5(uuid.NAMESPACE_DNS, self.mail)), "deviceName": "chart"})
        if s == 200:
            self.token = d["access_token"]
            self.key = crypto.unseal(self.wrap, d["Key"])
            self.private = crypto.unseal(self.key, d["PrivateKey"])
        return s, d

    def sync(self):
        d = self.must("/api/sync?excludeDomains=true")
        self.teams = {o["id"]: crypto.rsa_unseal(self.private, o["key"]) for o in d["profile"]["organizations"]}
        return d

    def read(self, entry, text):
        return crypto.unseal(self.teams[entry["organizationId"]] if entry.get("organizationId") else self.key, text).decode()

    def entries(self):
        """All logins and notes, readable: {name: password or note}."""
        found = {}
        for e in self.sync()["ciphers"]:
            what = (e.get("login") or {}).get("password") or e.get("notes")
            found[self.read(e, e["name"])] = self.read(e, what) if what else ""
        return found

    def organization(self, name, collection):
        key, (public, private) = os.urandom(64), crypto.rsa_pair()
        mine = self.must("/api/accounts/profile")
        d = self.must("/api/organizations", {
            "name": name, "billingEmail": self.mail, "collectionName": crypto.seal(key, collection), "planType": 0,
            "key": crypto.rsa_seal(base64.b64decode(self.must(f"/api/users/{mine['id']}/public-key")["publicKey"]), key),
            "keys": {"publicKey": b64(public), "encryptedPrivateKey": crypto.seal(key, private)}})
        self.sync()
        return d["id"], self.must(f"/api/organizations/{d['id']}/collections")["data"][0]["id"]

    def folder(self, name):
        return self.must("/api/folders", {"name": crypto.seal(self.key, name)})["id"]

    def login(self, name, user="", password="", address="", note="", folder=None, team=None, collection=None, favorite=False):
        k = self.teams[team] if team else self.key
        e = lambda x: crypto.seal(k, x) if x else None      # noqa: E731
        what = {"type": 1, "name": e(name), "notes": e(note), "favorite": favorite, "folderId": folder, "organizationId": team, "reprompt": 0,
                "login": {"username": e(user), "password": e(password), "totp": None, "uris": [{"uri": e(address), "match": None}] if address else []}}
        if not user and not password:
            what.update(type=2, login=None, secureNote={"type": 0})
        if team:
            return self.must("/api/ciphers/create", {"cipher": what, "collectionIds": [collection]})["id"]
        return self.must("/api/ciphers", what)["id"]
