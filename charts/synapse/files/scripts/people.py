"""Accounts, from inside the pod: python /scripts/people.py add ana --name "Ana Costa". Without a command it tells what it can do.
It signs in as the first administrator, with the password in the Secret, or asks for it if that was changed. The session is kept in the pod for
the next call, because Synapse slows down whoever signs in often."""
import argparse
import getpass
import os
import secrets
import sys
import time

import chart

p = argparse.ArgumentParser(prog="people.py", description="Accounts of this Matrix server")
p.add_argument("--as", dest="me", default=os.environ.get("ADMIN", "admin"), help="the administrator who does it")
sub = p.add_subparsers(dest="do", required=True)
a = sub.add_parser("add", help="make an account, with a password that is shown once")
a.add_argument("who")
a.add_argument("--name", help="the name that others see")
a.add_argument("--admin", action="store_true", help="may administrate the server")
sub.add_parser("list", help="show all accounts")
sub.add_parser("password", help="give somebody a new password, and sign them out everywhere").add_argument("who")
sub.add_parser("remove", help="close an account for good; its messages stay").add_argument("who")
a = sub.add_parser("invite", help="a code to make an account with; needs synapse.registration=invite")
a.add_argument("--uses", type=int, default=1)
a.add_argument("--days", type=int, default=7)
o = p.parse_args(sys.argv[1:] or ["--help"])

NAME = chart.settings()["server_name"]
API = "/_synapse/admin"


def full(who):
    return who if who.startswith("@") else f"@{who.lower()}:{NAME}"


def new_password():
    return "-".join(secrets.token_urlsafe(4).replace("-", "x").replace("_", "y") for _ in range(4))


def me():
    kept = f"/tmp/people-{o.me}"
    if os.path.exists(kept):
        with open(kept, encoding="utf-8") as f:
            token = f.read()
        if chart.call("GET", "/_matrix/client/v3/account/whoami", token=token)[0] == 200:
            return token
    s, d = chart.sign_in(o.me, os.environ.get("ADMIN_PASSWORD") or chart.secret("admin-password"), "people.py in the pod", device_id="HELM_PEOPLE")
    if s == 403 and sys.stdin.isatty():
        s, d = chart.sign_in(o.me, getpass.getpass(f"Password of {o.me}: "), "people.py in the pod", device_id="HELM_PEOPLE")
    if s != 200:
        raise SystemExit(f"{o.me} cannot sign in: {s} {chart.reason(d)}" + (". Start again with: kubectl exec -it, to type the password" if s == 403 else
                         f". Try again in {d.get('retry_after_ms', 0) // 1000 + 1} seconds" if s == 429 else ""))
    with open(os.open(kept, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600), "w", encoding="utf-8") as f:
        f.write(d["access_token"])
    return d["access_token"]


def run(t):
    if o.do == "list":
        at = 0
        while at is not None:
            d = chart.must("GET", f"{API}/v2/users?limit=200&deactivated=true&from={at}", token=t)
            for u in d["users"]:
                print(u["name"], *(["administrator"] if u["admin"] else []), *(["closed"] if u["deactivated"] else []), f"({u['displayname'] or '-'})")
            at = d.get("next_token")
        return
    if o.do == "invite":
        if not chart.settings().get("registration_requires_token"):
            raise SystemExit("codes need synapse.registration=invite")
        d = chart.must("POST", f"{API}/v1/registration_tokens/new", {"uses_allowed": o.uses, "expiry_time": int((time.time() + o.days * 86400) * 1000)}, t)
        print(f"code {d['token']}, for {o.uses} account(s), until {time.strftime('%Y-%m-%d %H:%M', time.gmtime(d['expiry_time'] / 1000))} UTC")
        return
    who = f"{API}/v2/users/{chart.q(full(o.who))}"
    s, d = chart.call("GET", who, token=t)
    if (s == 200) == (o.do == "add"):
        raise SystemExit(f"{full(o.who)} {'exists already' if s == 200 else 'does not exist'}")
    if o.do == "remove":
        chart.must("PUT", who, {"deactivated": True}, t)
        print(full(o.who), "is closed")
        return
    new = new_password()
    chart.must("PUT", who, {"password": new, "logout_devices": True, **({"admin": o.admin, **({"displayname": o.name} if o.name else {})} if o.do == "add" else {})}, t)
    print(f"{full(o.who)} signs in with the password {new}")


run(me())
