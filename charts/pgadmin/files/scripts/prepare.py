"""Before every start: pgAdmin's own database, the administrator, and the list of servers that everybody sees."""
import contextlib, glob, io, json, os, secrets, sys

os.umask(0o007)
APP, DB, OWNER = "/opt/venv/pgadmin4", "/var/lib/pgadmin/pgadmin4.db", "servers@chart.example.com"

if os.path.isdir("/ca-sources"):
    with open("/config/ca.pem", "w", encoding="utf-8") as out:
        for f in ["/etc/pki/ca-trust/extracted/pem/tls-ca-bundle.pem", *sorted(glob.glob("/ca-sources/*.crt") + glob.glob("/ca-sources/*.pem"))]:
            out.write(open(f, encoding="utf-8").read() + "\n")

first = not os.path.exists(DB)
os.environ.update(PGADMIN_SETUP_EMAIL=os.environ["ADMIN_EMAIL"], PGADMIN_SETUP_PASSWORD=open("/secrets/admin-password", encoding="utf-8").read().strip())
os.chdir(APP); sys.path.insert(0, APP)
import setup      # pgAdmin's own command line, used from here so that the program is loaded only once

def pgadmin(*args):
    out = io.StringIO()
    try:
        with contextlib.redirect_stdout(out): setup.app(list(args), standalone_mode=False)
    except BaseException as e:
        sys.exit(f"chart: {args[0]} failed: {e!r}\n{out.getvalue()[-1500:]}")
    return out.getvalue()

pgadmin("setup-db")
print("chart: database made, with the administrator" if first else "chart: database up to date", flush=True)

# The shared servers belong to an account that nobody can use: it is switched off and its password is thrown away.
if OWNER not in pgadmin("get-users", "--json"):
    pgadmin("add-user", OWNER, secrets.token_urlsafe(40), "--admin", "--inactive")
# Loaded only when the list changed: loading makes new entries, and each person would have to enter their database user again.
text, mark = open("/settings/servers.json", encoding="utf-8").read(), "/var/lib/pgadmin/.servers-loaded"
if os.path.exists(mark) and open(mark, encoding="utf-8").read() == text:
    print("chart: servers: no change")
else:
    said, want = pgadmin("load-servers", "/settings/servers.json", "--user", OWNER, "--replace").strip().splitlines()[-1], len(json.loads(text)["Servers"])
    if f"and {want} Server(s)" not in said: sys.exit(f"chart: the list of servers could not be loaded: {said}")
    open(mark, "w", encoding="utf-8").write(text); print("chart: servers:", said)
