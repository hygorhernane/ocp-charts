"""Invites the people of vaultwarden.invite, and makes the demo. Runs again after every change and leaves alone what is there."""
import json
import os

import vault


def secret(name):
    with open(f"/secrets/{name}", encoding="utf-8") as f:
        return f.read().strip()


def invite(page, mail):
    s, d = page.call("/admin/invite", {"email": mail})
    if s not in (200, 409):
        raise SystemExit(f"chart: the invitation of {mail} was refused with {s}: {vault.reason(d)}")
    print(f"chart: {mail}", "is invited" if s == 200 else "is known already")
    return s == 200


def demo(page):
    mail, password = "demo@example.com", secret("demo-password")
    invite(page, mail)
    me = vault.Safe(mail, password)
    s, d = me.sign_in()
    if s != 200:
        s, d = me.register("Demo Person")
        if s != 200:
            raise SystemExit(f"chart: the demo's account cannot be made: {s} {vault.reason(d)}")
        s, d = me.sign_in()
    if s != 200:
        raise SystemExit(f"chart: the demo's account cannot sign in: {s} {vault.reason(d)}")
    there = me.entries()
    work, home = None, None
    if not {f for f in there if f.startswith("Example")}:
        work, home = me.folder("Work"), me.folder("Home")
    team = next(iter(me.teams), None)
    box = me.must(f"/api/organizations/{team}/collections")["data"][0]["id"] if team else None
    if not team:
        team, box = me.organization("Example Ltd", "Office")
    for name, more in {
        "Example mail": dict(user="demo@example.com", password="Correct-Horse-7-Battery", address="https://mail.example.com", folder=work, favorite=True),
        "Example travel portal": dict(user="d.person", password="mV9#kq2!TrainToLisbon", address="https://travel.example.com", folder=work),
        "Example shop": dict(user="demo@example.com", password="8dK-oranges-and-lemons", address="https://shop.example.org", folder=home),
        "Example door code": dict(note="Building B, side entrance: 4711. Changes on the first Monday of the month.", folder=home),
        "Example office Wi-Fi": dict(user="office", password="Blue-Whale-Sings-42", team=team, collection=box),
        "Example printer": dict(user="admin", password="paper-jam-again-11", address="https://printer.example.com", team=team, collection=box),
        "Example alarm company": dict(note="Customer number 20417, telephone 555 0142. Password for calls: sunflower.", team=team, collection=box),
    }.items():
        if name not in there:
            me.login(name, **more)
    print(f"chart: demo ready: {mail} has {len(me.entries())} entries")


vault.wait()
state, page = vault.admin(secret("admin-token"))
if state != 200:
    raise SystemExit({401: "chart: Vaultwarden does not take the admin-token. If your Secret holds only its hash, invite people on the page /admin and leave vaultwarden.invite empty",
                      429: "chart: too many tries at /admin, trying again later"}.get(state, f"chart: /admin answered {state}"))
for m in json.loads(os.environ["INVITE"]):
    invite(page, m.lower())
if os.environ["DEMO"] == "true":
    demo(page)
