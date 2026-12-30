# Prints a connection address with its password, read from a file: address.py database | queue
import os, sys
from urllib.parse import quote

e, what = os.environ, sys.argv[1]
secret = lambda name: quote(open("/secrets/" + name).read().strip(), safe="")
if what == "database":
    user, name = quote(e["DB_USER"], safe=""), quote(e["DB_NAME"], safe="")
    print(f"postgresql+psycopg2://{user}:{secret('db-password')}@{e['DB_HOST']}:{e['DB_PORT']}/{name}?sslmode={e['DB_SSLMODE']}")
elif e["QUEUE_TLS"] == "true":
    print(f"rediss://:{secret('cache-password')}@{e['QUEUE_HOST']}:{e['QUEUE_PORT']}/0?ssl_cert_reqs=required")
else:
    print(f"redis://:{secret('cache-password')}@{e['QUEUE_HOST']}:{e['QUEUE_PORT']}/0")
