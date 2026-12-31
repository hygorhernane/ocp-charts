"""First step of every pod: checks the keys of the Secret and lays out what the others need. Nothing of it is written to a disk."""
import hashlib
import os
import shutil
import ssl

import keys

OUT = "/prepared"


def secret(name):
    with open(f"/secrets/{name}", encoding="utf-8") as f:
        return f.read().strip()


def lay(name, text):
    with open(f"{OUT}/{name}", "w", encoding="utf-8") as f:
        f.write(text)
    os.chmod(f"{OUT}/{name}", 0o640)


master = secret("masterkey")
if len(master.encode()) != 32:
    raise SystemExit(f"chart: masterkey has {len(master.encode())} characters: ZITADEL needs exactly 32")
lay("masterkey", master)
# Not the key itself, and nobody can get from it to the key: only enough to notice another key.
lay("fingerprint", hashlib.sha256(b"zitadel chart, fingerprint of the master key: " + master.encode()).hexdigest())
try:
    lay("system.pem", keys.public_pem(secret("system-key").encode()).decode())
except ValueError as e:
    raise SystemExit(f"chart: system-key is {e}. Make one with: openssl genrsa 4096") from None
if os.path.isdir("/company-ca"):
    shutil.copyfile(os.path.realpath(ssl.get_default_verify_paths().cafile or "/etc/pki/ca-trust/extracted/pem/tls-ca-bundle.pem"), f"{OUT}/ca.pem")
    names = [n for n in sorted(os.listdir("/company-ca")) if n.endswith((".crt", ".pem"))]
    if not names:
        raise SystemExit("chart: the ConfigMap of trustedCA.existingConfigMap has no key that ends in .crt or .pem")
    with open(f"{OUT}/ca.pem", "a", encoding="utf-8") as out:
        for n in names:
            with open(f"/company-ca/{n}", encoding="utf-8") as f:
                out.write("\n" + f.read() + "\n")
    ssl.create_default_context(cafile=f"{OUT}/ca.pem")
    print("chart: certificate authorities added:", ", ".join(names))
print("chart: the keys are in order")
