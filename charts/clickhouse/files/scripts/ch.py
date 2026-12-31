"""Speaks to ClickHouse over HTTP, with Python's own library only."""
import json
import os
import ssl
import urllib.error
import urllib.parse
import urllib.request

URL, SERVERS = os.environ["URL"], os.environ["SERVERS"].split()
WANTED = json.load(open("/config/wanted.json"))
TLS = ssl.create_default_context(cafile="/tls/ca.crt") if URL.startswith("https") else None
if TLS:
    TLS.verify_flags &= ~ssl.VERIFY_X509_STRICT      # certificates made by hand often lack an extension that Python insists on; ClickHouse does not


class Refused(Exception):
    """The server's answer. code: ClickHouse's number for the error, such as 516 for a wrong password and 497 for a missing right."""
    def __init__(self, code, why):
        super().__init__(why)
        self.code = int(code or 0)


def ask(sql, server=URL, user="admin", password=None, data=b"", timeout=300, **settings):
    """Runs one statement and gives the answer as text. data: rows for an INSERT."""
    ask_ = urllib.parse.urlencode({"query": sql, **settings})
    r = urllib.request.Request(f"{server}/?{ask_}", data=data, method="POST")
    r.add_header("X-ClickHouse-User", user)
    r.add_header("X-ClickHouse-Key", os.environ.get("ADMIN_PASSWORD", "") if password is None else password)
    try:
        with urllib.request.urlopen(r, timeout=timeout, context=TLS) as a:
            return a.read().decode().rstrip("\n")
    except urllib.error.HTTPError as e:
        raise Refused(e.headers.get("X-ClickHouse-Exception-Code"), e.read().decode(errors="replace").strip()[:600]) from None


def rows(sql, **more):
    return [json.loads(x) for x in ask(sql + " FORMAT JSONCompactEachRow", **more).splitlines()]


def text(value):
    """A value inside SQL."""
    return "'" + str(value).replace("\\", "\\\\").replace("'", "\\'") + "'"
