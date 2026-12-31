"""Before Vaultwarden starts: turns the password of /admin into its Argon2 hash, and adds the company's certificate authorities to the public ones."""
import os
import shutil
import ssl

import crypto

OUT = "/prepared"
if os.path.exists("/secrets/admin-token"):
    with open("/secrets/admin-token", encoding="utf-8") as f:
        token = f.read().strip()
    if not token.startswith("$argon2"):
        if len(token) < 20:
            raise SystemExit("chart: admin-token is too short: it opens the page /admin to everybody who guesses it. Use 20 characters or more")
        made = crypto.argon2id(token)
        print("chart: the password of /admin is given to Vaultwarden", "as an Argon2 hash" if made else "as it is: this cluster has no Argon2")
        token = made or token
    with open(f"{OUT}/admin-token", "w", encoding="utf-8") as f:
        f.write(token)
    os.chmod(f"{OUT}/admin-token", 0o640)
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
