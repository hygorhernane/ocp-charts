"""Once a day: do the certificates of the authority itself still last long enough, and does it answer? Ends with an error if not."""
import datetime
import os
import ssl
import sys
import urllib.request

days, bad = int(os.environ["DAYS"]), []
for f in ("root_ca.crt", "intermediate_ca.crt"):
    c = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
    c.load_verify_locations(f"/ca/{f}")
    for x in c.get_ca_certs():
        end = datetime.datetime.fromtimestamp(ssl.cert_time_to_seconds(x["notAfter"]), datetime.timezone.utc)
        left, name = (end - datetime.datetime.now(datetime.timezone.utc)).days, dict(p[0] for p in x["subject"]).get("commonName", f)
        print(f"{name}: valid until {end:%Y-%m-%d}, {left} days")
        if left < days:
            bad.append(f"{name} ends in {left} days, fewer than {days}: see \"New intermediate\" in the README")
with urllib.request.urlopen(os.environ["URL"] + "/health", timeout=20, context=ssl.create_default_context(cafile="/ca/root_ca.crt")) as r:
    print("the authority answers:", r.read().decode().strip())
sys.exit("\n".join(bad) or 0)
