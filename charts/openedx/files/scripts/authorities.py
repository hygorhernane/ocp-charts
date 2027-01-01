"""Joins the public certificate authorities and your own (trustedCA) in the file /ca/all.pem."""
import pathlib
import ssl

PUBLIC = ("/etc/pki/ca-trust/extracted/pem/tls-ca-bundle.pem", "/etc/pki/tls/cert.pem", "/etc/ssl/certs/ca-certificates.crt")
public = next((pathlib.Path(p) for p in PUBLIC if pathlib.Path(p).is_file()), None)
if not public:
    raise SystemExit("this image has no public certificate authorities")
parts = [public.read_text()]
own = sorted(p for p in pathlib.Path("/ca-own").iterdir() if p.suffix in (".crt", ".pem"))
if not own:
    raise SystemExit("trustedCA.existingConfigMap has no key that ends in .crt or .pem")
parts += [p.read_text() for p in own]
target = pathlib.Path("/ca/all.pem")
target.write_text("\n".join(parts))
print(f"{len(ssl.create_default_context(cafile=str(target)).get_ca_certs())} authorities, {len(own)} file(s) of your own")
