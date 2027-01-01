"""First step of every pod. Checks the keys of the Secret and puts Synapse's settings together with them, in memory, never on a disk. Then
compares server name and signing key with the ones of the database: with others, Synapse would be another server with the wrong people."""
import json
import os
import re
import shutil
import socket
import ssl
import sys
import time

import chart

OUT, KEYS = "/prepared", ("signing-key", "registration-shared-secret", "macaroon-secret-key", "form-secret")


def stop(*lines):
    print("chart: STOPPED. " + "\nchart: ".join(lines), flush=True)
    sys.exit(1)


def lay(name, text):
    with open(f"{OUT}/{name}", "w", encoding="utf-8") as f:
        f.write(text)
    os.chmod(f"{OUT}/{name}", 0o640)
    return f"{OUT}/{name}"


def identity(key):
    """The public half of the signing key, which every other server may know."""
    from signedjson.key import decode_signing_key_base64, encode_verify_key_base64
    try:
        kind, version, seed = key.split()
        return f"{kind}:{version} {encode_verify_key_base64(decode_signing_key_base64(kind, version, seed).verify_key)}"
    except Exception as e:      # noqa: BLE001 whatever is wrong with it, it is not a key
        stop(f"signing-key is not a key of Synapse ({type(e).__name__}). It is one line of three words: ed25519 a_XXXX and 43 characters.",
             "Make one with: python -m synapse._scripts.generate_signing_key")


def authorities():
    """The company's authorities besides the public ones, in one file."""
    if not os.path.isdir("/company-ca"):
        return
    shutil.copyfile("/etc/pki/ca-trust/extracted/pem/tls-ca-bundle.pem", f"{OUT}/ca.pem")
    names = [n for n in sorted(os.listdir("/company-ca")) if n.endswith((".crt", ".pem"))]
    if not names:
        stop("the ConfigMap of trustedCA.existingConfigMap has no key that ends in .crt or .pem")
    with open(f"{OUT}/ca.pem", "a", encoding="utf-8") as out:
        for n in names:
            with open(f"/company-ca/{n}", encoding="utf-8") as f:
                out.write("\n" + f.read() + "\n")
    ssl.create_default_context(cafile=f"{OUT}/ca.pem")
    print("chart: certificate authorities added:", ", ".join(names))


def fill(x, names):
    """$(NAME) in the values becomes the key NAME of synapse.variables.existingSecret."""
    if isinstance(x, dict):
        return {k: fill(v, names) for k, v in x.items()}
    if isinstance(x, list):
        return [fill(v, names) for v in x]
    if isinstance(x, str):
        for n in set(re.findall(r"\$\(([A-Za-z0-9_.-]+)\)", x)):
            if n not in names:
                stop(f"$({n}) is in synapse.config, but the Secret of synapse.variables.existingSecret has no key {n}")
            x = x.replace(f"$({n})", names[n])
    return x


def folder(path):
    out = {}
    if os.path.isdir(path):
        for n in os.listdir(path):
            if not n.startswith("."):
                with open(f"{path}/{n}", encoding="utf-8") as f:
                    out[n] = f.read().rstrip("\n")
    return out


def put_together():
    keys = folder("/secrets")
    missing = [k for k in KEYS if not keys.get(k, "").strip()]
    if missing:
        stop(f"the Secret {os.environ['SECRET']} has no {', '.join(missing)}")
    with open("/config/homeserver.json", encoding="utf-8") as f:
        c = fill(json.load(f), folder("/variables"))
    c["signing_key_path"] = lay("signing.key", keys["signing-key"].strip() + "\n")
    for k in KEYS[1:]:
        c[k.replace("-", "_") + "_path"] = lay(k, keys[k].strip())
    partners = c.pop("chart", {}).get("federation-networks")
    if partners:
        from netaddr import IPSet
        c["federation_ip_range_blacklist"] = [str(n) for n in (IPSet(c["federation_ip_range_blacklist"]) - IPSet(partners)).iter_cidrs()]
    for x in c["listeners"]:      # one address for IPv4 and IPv6 together, or only IPv4 where the node has no IPv6
        x["bind_addresses"] = ["::"] if socket.has_dualstack_ipv6() else ["0.0.0.0"]
    c["database"]["args"]["password"] = keys["db-password"]
    if "smtp-password" in keys:
        c["email"]["smtp_pass"] = keys["smtp-password"]
    if "turn-secret" in keys:
        c["turn_shared_secret_path"] = lay("turn", keys["turn-secret"].strip())
    if "oidc-client-secret" in keys:
        c["oidc_providers"][0]["client_secret_path"] = lay("oidc", keys["oidc-client-secret"].strip())
    lay("homeserver.yaml", json.dumps(c))
    return c["server_name"], identity(keys["signing-key"].strip())


def connect():
    import psycopg2
    for i in range(150):
        try:
            return chart.database()
        except psycopg2.OperationalError as e:
            why = str(e).strip().splitlines()[-1]
            if i % 10 == 0:
                print("chart: waiting for the database:", why, flush=True)
            time.sleep(2)
    stop(f"the database cannot be reached: {why}")


def empty(db):
    """A server that was used before must not start with an empty database: every app would be told that nobody is signed in any more, and would
    delete its keys for reading encrypted messages. The media volume remembers that it was used, and the database that it is the one."""
    mark, new = "/data/used", not chart.states(db).get("started")
    if new and os.path.exists(mark) and os.environ["ADOPT"] != "true":
        stop("the database is empty, but the media volume is the one of a server that was in use. Nothing was changed.",
             "Is it a new database, or did the old one lose its volume? Restore a backup first, then Synapse starts (README, Restore).",
             "If everything may start from nothing: delete the volume claim of the media, or set synapse.adoptDatabase=true once.")
    if new:
        chart.note(db, started="yes")
    with open(mark, "w", encoding="utf-8") as f:
        f.write("This volume belongs to a server that was in use. See prepare.py in the ConfigMap of the scripts.\n")


def guard(name, key):
    adopt, a = os.environ["ADOPT"] == "true", os.environ["SECRET"]
    db = connect()
    with db, db.cursor() as c:
        c.execute("select datcollate, datctype, pg_encoding_to_char(encoding), datname from pg_database where datname = current_database()")
        collate, ctype, encoding, base = c.fetchone()
    if (collate, ctype, encoding) != ("C", "C", "UTF8"):
        stop(f"the database {base} sorts by {collate}/{ctype} in {encoding}. Synapse needs C and UTF8, or it would damage its own indexes later.",
             "Make it again with: createdb --encoding=UTF8 --locale=C --template=template0 --owner=<user> <name>")
    s = chart.states(db)
    if not s:
        with db, db.cursor() as c:
            c.execute("select to_regclass('public.users') is not null")
            who = None
            if c.fetchone()[0]:
                c.execute("select name from public.users limit 1")
                who = c.fetchone()
        if who and not adopt:
            stop("this database was used by a Synapse that this chart did not install. Nothing was changed.",
                 f"Put that Synapse's keys into the Secret {a} and its name into synapse.serverName, then set synapse.adoptDatabase=true once.")
        if who and who[0].split(":", 1)[1] != name:
            stop(f"the people of this database belong to {who[0].split(':', 1)[1]}, and synapse.serverName is {name}. The name of a server can never change.")
        chart.note(db, server_name=name, signing_key=key)
        print("chart: name and public key of this server are written down")
        return db
    if s["server-name"] != name:
        stop(f"this database belongs to the server {s['server-name']}, and synapse.serverName is {name}. The name of a server can never change:",
             "every address and every message carries it. Set the old name again. Nothing was changed.")
    if s["signing-key"] != key:
        if not adopt:
            stop(f"the signing-key in the Secret {a} is not the one of this server. Nothing was changed.",
                 "With another key it could not prove to anybody any more that it is the same server. Put the old key back into the Secret, from your safe copy.",
                 "If it is lost, or changed on purpose: synapse.adoptDatabase=true, once.")
        chart.note(db, signing_key=key)
        print("chart: this server has another signing key from now on")
        return db
    print("chart: name and signing key are the ones of this database")
    return db


authorities()
who = put_together()
if os.path.exists("/data/restore/loading"):
    stop("a restore was not finished, so database and media may not fit together. Run the restore Job again, then start Synapse.")
base = guard(*who)
if sys.argv[1:] == ["server"]:
    empty(base)
