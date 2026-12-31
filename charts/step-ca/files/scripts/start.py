"""Before the server starts: puts its settings, the key for the password sign-in and the database password together, in memory only,
and takes over a database that the restore Job has laid ready."""
import json
import os
import shutil
import time
import urllib.parse

RUN, DATA = "/run/ca", "/data"
with open("/config/ca.json") as f:
    c = json.load(f)
if os.path.isdir("/provisioner"):
    with open("/provisioner/key.json") as f, open("/provisioner/encrypted-key") as e:
        c["authority"]["provisioners"].insert(0, {"type": "JWK", "name": os.environ["ADMIN"], "key": json.load(f), "encryptedKey": e.read().strip()})
if os.environ.get("DB_HOST"):
    e = os.environ
    who = f"{urllib.parse.quote(e['DB_USER'], safe='')}:{urllib.parse.quote(e['DB_PASSWORD'], safe='')}"
    tls = {"sslmode": e["DB_SSLMODE"]} | ({"sslrootcert": f"{RUN}/db-ca.pem"} if e["DB_SSLMODE"].startswith("verify") else {})
    if "sslrootcert" in tls:      # your authorities and the public ones
        import ssl
        with open(f"{RUN}/db-ca.pem", "w") as out:
            for d, _, files in os.walk("/company-ca"):
                out.writelines(open(os.path.join(d, f)).read() + "\n" for f in files if f.endswith((".crt", ".pem")))
            for der in ssl.create_default_context().get_ca_certs(binary_form=True):
                out.write(ssl.DER_cert_to_PEM_cert(der))
    c["db"] = {"type": "postgresql", "dataSource": f"postgresql://{who}@{e['DB_HOST']}:{e['DB_PORT']}/?{urllib.parse.urlencode(tls)}", "database": e["DB_NAME"]}
elif os.path.exists(f"{DATA}/restore.db"):
    if os.path.exists(f"{DATA}/ca.db"):
        old = f"{DATA}/before-restore.db"
        os.replace(f"{DATA}/ca.db", old)
        print("the database until now is kept as", old)
    os.replace(f"{DATA}/restore.db", f"{DATA}/ca.db")
    print("chart: the restored database is in place")
with open(f"{RUN}/ca.json", "w") as f:
    json.dump(c, f)
if os.path.exists("/ca/password"):
    shutil.copyfile("/ca/password", f"{RUN}/password")
else:
    open(f"{RUN}/password", "w").close()
print(time.strftime("%H:%M:%S"), "chart: settings are ready,", len(c["authority"]["provisioners"]), "ways to ask for a certificate")
