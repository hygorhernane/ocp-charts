"""helm test: asks every part through its Service, never through the public address."""
import json
import os
import sys
import urllib.error
import urllib.parse
import urllib.request

NAME, HOSTS = os.environ["RELEASE_FULLNAME"], {k: os.environ[f"HOST_{k.upper()}"] for k in ("lms", "studio", "pages")}
PORTS = {"lms": 8000, "studio": 8000, "pages": 8080}


class Stay(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *args):
        return None


ask = urllib.request.build_opener(Stay, urllib.request.ProxyHandler({}))


def get(site, path, data=None, headers=None):
    request = urllib.request.Request(f"http://{NAME}-{site}:{PORTS[site]}{path}", data=data, headers={"Host": HOSTS[site], "X-Forwarded-Proto": "https", **(headers or {})})
    try:
        with ask.open(request, timeout=30) as answer:
            return answer.status, answer.read().decode("utf-8", "replace"), answer.headers
    except urllib.error.HTTPError as problem:
        return problem.code, problem.read().decode("utf-8", "replace"), problem.headers


def check(text, good, detail=""):
    print(("ok      " if good else "FAILED  ") + text + ("" if good else f": {detail}"), flush=True)
    if not good:
        sys.exit(1)


for site in ("lms", "studio"):
    status, body, _ = get(site, "/heartbeat?extended")
    state = json.loads(body) if body.startswith("{") else {}
    bad = [f"{k}: {v.get('message')}" for k, v in state.items() if not v.get("status")]
    check(f"{site}: database, MongoDB, cache and a background job answer", status == 200 and state and not bad, f"{status} {bad or body[:200]}")

status, body, headers = get("lms", "/")
check("lms: sends visitors to the list of courses", status in (301, 302) and urllib.parse.urlsplit(headers.get("Location", "")).hostname == HOSTS["pages"], f"{status} {headers.get('Location')}")
status, body, _ = get("pages", "/catalog/")
check("pages: the list of courses", status == 200 and "<script" in body, status)
status, body, headers = get("studio", "/home/")
check("studio: asks strangers to sign in", status == 302 and "login" in headers.get("Location", ""), f"{status} {headers.get('Location')}")
status, body, _ = get("pages", "/api/mfe_config/v1?mfe=authn")
config = json.loads(body) if body.startswith("{") else {}
check("pages: learn their settings from the LMS", urllib.parse.urlsplit(config.get("LMS_BASE_URL", "")).hostname == HOSTS["lms"], f"{status} {body[:200]}")
status, body, _ = get("pages", "/authn/login")
check("pages: the sign-in page", status == 200 and "<script" in body, status)
status, body, _ = get("lms", "/admin/")
check("lms: the administration is closed to strangers", status == 302, status)
for site, path in (("lms", "/heartbeat"), ("studio", "/heartbeat"), ("pages", "/authn/login")):
    status, body, headers = get(site, path)
    check(f"{site}: browsers learn whom they may load from", "default-src 'self'" in headers.get("Content-Security-Policy", ""), headers.get("Content-Security-Policy"))
form = urllib.parse.urlencode({"email_or_username": os.environ["ADMIN_USER"], "password": "not-the-password"}).encode()
status, body, _ = get("lms", "/api/user/v2/account/login_session/", form, {"Content-Type": "application/x-www-form-urlencoded", "Referer": f"https://{HOSTS['lms']}/"})
check("lms: a wrong password is refused", status in (400, 403), status)
