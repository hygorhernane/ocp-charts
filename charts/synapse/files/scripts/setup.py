"""Makes the first administrator, and the demo in a new installation. Runs again after every change and leaves alone what is there."""
import os
import struct
import time
import zlib

import chart

V3, CLIENT = "/_matrix/client/v3", "/_matrix/client"
NAME = chart.settings()["server_name"]


def administrator(db, s):
    if "administrator" in s:
        print(f"chart: the first administrator {s['administrator']} was made before")
        return
    name = os.environ["ADMIN"]
    st, d = chart.register(chart.secret("registration-shared-secret"), name, chart.secret("admin-password"), admin=True)
    if st != 200 and d.get("errcode") != "M_USER_IN_USE":
        raise SystemExit(f"chart: the first administrator cannot be made: {st} {chart.reason(d)}")
    if st == 200:
        chart.sign_out(d["access_token"])
    chart.note(db, administrator=name)
    print(f"chart: administrator @{name}:{NAME}", "made" if st == 200 else "is there already")


def picture():
    """A small plan of a stand, so that a picture is in the demo: PNG by hand, without a library."""
    w, h = 320, 180

    def dot(x, y):
        for x0, y0, x1, y1, c in ((24, 100, 104, 150, b"\x1f\x4d\x4a"), (216, 100, 296, 150, b"\x1f\x4d\x4a"), (120, 40, 200, 70, b"\xff\xc8\x57"), (148, 110, 172, 134, b"\xe0\x7a\x5f")):
            if x0 <= x < x1 and y0 <= y < y1:
                return c
        return b"\x9a\xa5\xa3" if min(x, y, w - 1 - x, h - 1 - y) < 6 else b"\xf4\xf1\xea"

    def part(kind, data):
        return struct.pack(">I", len(data)) + kind + data + struct.pack(">I", zlib.crc32(kind + data))

    rows = b"".join(b"\0" + b"".join(dot(x, y) for x in range(w)) for y in range(h))
    return b"\x89PNG\r\n\x1a\n" + part(b"IHDR", struct.pack(">IIBBBBB", w, h, 8, 2, 0, 0, 0)) + part(b"IDAT", zlib.compress(rows, 9)) + part(b"IEND", b""), w, h


def demo(db):
    password, who = chart.secret("demo-password"), {}
    for n, display in (("demo", "Dana Demo"), ("ana", "Ana Costa"), ("bruno", "Bruno Lima")):
        s, d = chart.register(chart.secret("registration-shared-secret"), n, password, display=display)
        if s != 200:
            s, d = chart.sign_in(n, password, patience=600)      # from a setup that was stopped half-way
        if s != 200:
            raise SystemExit(f"chart: the example person {n} cannot sign in: {s} {chart.reason(d)}")
        who[n] = d["access_token"]
    dana, everybody = who["demo"], [f"@{n}:{NAME}" for n in who]

    def room(alias, name, topic, **more):
        """Answers (room, True if it is new)."""
        s, d = chart.call("GET", f"{V3}/directory/room/{chart.q(f'#{alias}:{NAME}')}", token=dana)
        if s == 200:
            return d["room_id"], False
        r = chart.must("POST", V3 + "/createRoom", {"preset": "public_chat", "visibility": "public", "room_alias_name": alias, "name": name, "topic": topic, **more}, dana)["room_id"]
        return r, True

    count = iter(range(1000))

    def say(n, r, text=None, kind="m.room.message", **more):
        body = {"msgtype": "m.text", "body": text, **more} if kind == "m.room.message" else more
        return chart.must("PUT", f"{V3}/rooms/{chart.q(r)}/send/{kind}/demo{next(count)}-{int(time.time())}", body, who[n])["event_id"]

    space, _ = room("example", "Example Ltd", "All rooms of Example Ltd", creation_content={"type": "m.space"}, power_level_content_override={"events_default": 100})
    rooms = [("general", "General", "For everybody"), ("spring-fair", "Spring fair", "Our stand in April: who does what"), ("kitchen", "Kitchen", "Coffee, cake and the dishwasher")]
    for alias, name, topic in rooms:
        r, new = room(alias, name, topic)
        chart.must("PUT", f"{V3}/rooms/{chart.q(space)}/state/m.space.child/{chart.q(r)}", {"via": [NAME], "suggested": True}, dana)
        for n in ("ana", "bruno"):
            for x in (space, r):
                chart.must("POST", f"{V3}/join/{chart.q(x)}", {}, who[n])
        if not new:
            continue
        if alias == "general":
            say("demo", r, "Good morning! This is our new chat. Everything stays on our own server.")
            hello = say("ana", r, "Nice, it even works in the browser. Good morning!")
            say("bruno", r, kind="m.reaction", **{"m.relates_to": {"rel_type": "m.annotation", "event_id": hello, "key": "👋"}})
            say("bruno", r, "Can people from outside read this?")
            say("demo", r, "No. Nobody can sign up, and other servers cannot reach us.")
        elif alias == "spring-fair":
            plan = say("ana", r, "The fair is on 14 April. We have the corner stand, 6 by 3 metres.")
            png, w, h = picture()
            uri = chart.must("POST", "/_matrix/media/v3/upload?filename=stand.png", png, who["ana"], headers={"Content-Type": "image/png"})["content_uri"]
            say("ana", r, "stand.png", msgtype="m.image", url=uri, info={"mimetype": "image/png", "size": len(png), "w": w, "h": h})
            thread = {"rel_type": "m.thread", "event_id": plan, "is_falling_back": True, "m.in_reply_to": {"event_id": plan}}
            say("bruno", r, "I bring the screen and two cables this time.", **{"m.relates_to": thread})
            say("demo", r, "And I order the brochures. Deadline is Friday.", **{"m.relates_to": thread})
        else:
            say("bruno", r, "There is apple cake. First come, first served.")
            say("ana", r, "Coming!")
    dm = [r for rs in (chart.call("GET", f"{V3}/user/{chart.q(everybody[0])}/account_data/m.direct", token=dana)[1] or {}).values() if isinstance(rs, list) for r in rs]
    if not dm:
        r = chart.must("POST", V3 + "/createRoom", {"preset": "trusted_private_chat", "is_direct": True, "invite": [everybody[1]]}, dana)["room_id"]
        chart.must("POST", f"{V3}/join/{chart.q(r)}", {}, who["ana"])
        for n, other in (("demo", everybody[1]), ("ana", everybody[0])):
            chart.must("PUT", f"{V3}/user/{chart.q(f'@{n}:{NAME}')}/account_data/m.direct", {other: [r]}, who[n])
        say("ana", r, "Do you have a minute for the brochure text?")
        say("demo", r, "Sure, after lunch.")
    for t in who.values():
        chart.sign_out(t)
    chart.note(db, demo="done")
    print(f"chart: demo ready: {', '.join(everybody)}, a space with {len(rooms)} rooms")


base = chart.database()
known = chart.states(base)
want = os.environ["DEMO"] == "true"
if want and "administrator" not in known and "demo" not in known:
    with base, base.cursor() as c:
        c.execute("select to_regclass('public.users') is not null")
        used = c.fetchone()[0]
        if used:
            c.execute("select count(*) from public.users")
            used = c.fetchone()[0]
    if not used:
        chart.note(base, demo="wanted")      # written down first: a setup that is stopped half-way goes on later
chart.wait()
administrator(base, known)
if want:
    demo_is = chart.states(base).get("demo")
    if demo_is == "wanted":
        demo(base)
    else:
        print("chart: the demo was made before" if demo_is else "chart: this installation is not new, so demo.enabled adds nothing to it")
