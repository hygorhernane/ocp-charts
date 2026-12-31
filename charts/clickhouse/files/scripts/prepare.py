"""Before ClickHouse starts: writes the accounts, collects the certificate authorities, and gives a server that lost its volume its place back."""
import hashlib
import json
import os
import socket
import ssl
import struct
import sys
import time

import ch

NAME, SHARD = os.environ["POD_NAME"], os.environ.get("SHARD", "0")


def say(*a):
    print("chart:", *a, flush=True)


def write(file, content):
    with open(os.open(file, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o640), "w") as f:
        f.write(content)


def accounts():
    everywhere = {"networks": {"ip": "::/0"}, "profile": "default", "quota": "default"}
    everything = {"access_management": 1, "named_collection_control": 1, "show_named_collections": 1}

    def sha(p):
        return hashlib.sha256(p.encode()).hexdigest()

    users = {"default": {"@remove": "1"}, "admin": {"password_sha256_hex": sha(os.environ["ADMIN_PASSWORD"]), **everywhere, **everything}}
    for a in ch.WANTED["accounts"]:
        with open(f"/accounts/{a['name']}/password") as f:
            password = f.read().rstrip("\n")
        if len(password) < 8:
            sys.exit(f"chart: the password of the account {a['name']} has fewer than 8 characters")
        u = users[a["name"]] = {"password_sha256_hex": sha(password), **everywhere}
        if a["admin"]:
            u.update(everything)
            continue
        grants = [f"GRANT SELECT, SHOW, dictGet ON {d}.*" for d in {*a["read"], *a["write"]}]
        grants += [f"GRANT INSERT, ALTER, CREATE TABLE, CREATE VIEW, CREATE DICTIONARY, DROP TABLE, DROP VIEW, DROP DICTIONARY, TRUNCATE, OPTIMIZE ON {d}.*" for d in a["write"]]
        if a["write"] and ch.WANTED["shards"] > 1:
            grants.append("GRANT REMOTE ON *.*")      # for tables of the engine Distributed
        u["grants"] = {"query": sorted(grants)}
    write("/users/10-chart.yaml", json.dumps({"users": users, "profiles": {"default": ch.WANTED["profile"]}}))
    say(f"{len(users) - 1} accounts, and no user without a password")


def authorities():
    """Public ones, the company's, and that of the servers themselves."""
    found = [ssl.get_default_verify_paths().cafile or "/etc/pki/tls/certs/ca-bundle.crt", "/tls/ca.crt"]
    for d, _, files in os.walk("/company-ca"):
        found += [os.path.join(d, f) for f in files if f.endswith((".crt", ".pem")) and "/.." not in d]
    write("/run/ch/ca.pem", "\n".join(open(f).read() for f in found if os.path.exists(f)))


class Keeper:
    """Only one question: does this entry exist? The protocol is ZooKeeper's."""
    def __init__(self):
        tls = ssl.create_default_context(cafile="/tls/ca.crt")
        tls.verify_flags &= ~ssl.VERIFY_X509_STRICT      # see ch.py
        tls.load_cert_chain("/tls/tls.crt", "/tls/tls.key")
        for host in os.environ["KEEPERS"].split():
            try:
                self.s = tls.wrap_socket(socket.create_connection((host, 9281), 5), server_hostname=host)
                self.send(struct.pack(">iqiqi16s?", 0, 0, 10000, 0, 16, b"", False))
                self.read()
                return
            except (OSError, struct.error) as e:
                why = f"{host}: {e}"
        raise OSError(why)

    def send(self, b):
        self.s.sendall(struct.pack(">i", len(b)) + b)

    def read(self):
        def exactly(n):
            b = b""
            while len(b) < n:
                part = self.s.recv(n - len(b))
                if not part:
                    raise OSError("ClickHouse Keeper closed the connection: too few of its servers run")
                b += part
            return b
        return exactly(struct.unpack(">i", exactly(4))[0])

    def exists(self, path):
        p = path.encode()
        self.send(struct.pack(f">iii{len(p)}s?", 1, 3, len(p), p, False))
        error = struct.unpack(">iqi", self.read()[:16])[2]
        if error not in (0, -101):
            raise OSError(f"ClickHouse Keeper answered {error}")
        return error == 0


def place():
    """Waits until ClickHouse Keeper answers: without it, ClickHouse would only stop and start again, with longer and longer pauses.
    Then the volume. Empty, although Keeper knows this server: the volume was lost. A copy of the same shard takes the old entry away; then
    ClickHouse starts as a new copy and fetches everything from the others. Without a copy nothing is done: the rows are lost, see the README."""
    empty = not os.path.isdir("/data/store")
    last, mine = "", f"-s{SHARD}-"
    others = [s for s in ch.SERVERS if mine in s and f"/{NAME}." not in s]
    while True:
        try:
            keeper = Keeper()
            if not empty:
                keeper.exists("/")      # answers only while more than half of the Keepers run
                return
            known = [d for d in ch.WANTED["databases"] if keeper.exists(f"/clickhouse/databases/{d}/replicas/{SHARD}|{NAME}")]
            if not known:
                say("a new server")
                return
            why = "no other copy of this shard answers. If all are lost, see \"Restore\" in the README"
            for o in others:
                try:
                    have = [d for d, in ch.rows("SELECT name FROM system.databases", server=o, timeout=20)]
                    for d in known:
                        if d in have:
                            ch.ask(f"SYSTEM DROP DATABASE REPLICA {ch.text(NAME)} FROM SHARD {ch.text(SHARD)} FROM DATABASE {d}", server=o)
                    if any(d in have for d in known):
                        ch.ask(f"SYSTEM DROP REPLICA {ch.text(NAME)}", server=o)
                        say("the volume was lost: starting as a new copy, the rows come from", o)
                        return
                except (OSError, ch.Refused) as e:
                    why = f"{o}: {e}"
            now = "the volume is empty, but this server had data. " + why
        except OSError as e:
            now = f"waiting for ClickHouse Keeper: {e}"
        if now != last:
            say(now[:500])
            last = now
        time.sleep(3)


accounts()
authorities()
if ch.WANTED["cluster"]:
    place()
