# pgAdmin runs this for people who come in through the company sign-in. The answer is the key for the database passwords they save in pgAdmin:
# a different one for each person, made from a key that is only in the chart's Secret, never on the volume.
import hashlib, hmac, sys
with open("/oidc/encryption-key", "rb") as f:
    print(hmac.new(f.read().strip(), sys.argv[1].encode(), hashlib.sha256).hexdigest())
