"""helm test: signs in, writes and reads through the Service and on every server, and tries what must not work."""
import os
import sys
import time

import ch

wrong = 0


def check(what, good, more=""):
    global wrong
    wrong += not good
    print("ok    " if good else "WRONG ", what, more, flush=True)


def refused(**who):
    try:
        ch.ask("SELECT 1", **who)
    except ch.Refused as e:
        return e.code in (194, 516)
    return False


check("admin signs in", ch.ask("SELECT 1") == "1", ch.ask("SELECT version()"))
check("no password, no entry", refused(user="admin", password="") and refused(user="default", password=""))
for s in ch.SERVERS:
    have = {d for d, in ch.rows("SELECT name FROM system.databases", server=s)}
    check(f"{s.split('//')[1].split('.')[0]} has the databases", set(ch.WANTED["databases"]) <= have, " ".join(sorted(ch.WANTED["databases"])))
for a in ch.WANTED["accounts"]:
    with open(f"/accounts/{a['name']}/password") as f:
        me = {"user": a["name"], "password": f.read().rstrip("\n")}
    if a["admin"]:
        check(f"account {a['name']} is an administrator", ch.ask("SHOW GRANTS", **me).startswith("GRANT ALL"))
        continue
    may, table = (a["write"] or a["read"])[0], f"helm_test_{os.getpid()}_{int(time.time())}"
    make = f"CREATE TABLE {may}.{table} (n UInt32) ENGINE = {'Replicated' if ch.WANTED['cluster'] else ''}MergeTree ORDER BY n"
    if a["write"]:
        try:
            ch.ask(make, **me)
            ch.ask(f"INSERT INTO {may}.{table} SELECT number FROM numbers(1000)", **me)
            counts = []
            for _ in range(30):
                counts = [ch.rows(f"SELECT count() FROM {may}.{table}", server=s, **me)[0][0] for s in ch.SERVERS]
                if counts.count(1000) == ch.WANTED["replicas"]:
                    break
                time.sleep(1)
            check(f"account {a['name']} writes to {may}, and every copy has the rows", counts.count(1000) == ch.WANTED["replicas"], str(counts))
        finally:
            ch.ask(f"DROP TABLE IF EXISTS {may}.{table} SYNC")
    else:
        try:
            ch.ask(make, **me)
            check(f"account {a['name']} may only read", False)
        except ch.Refused as e:
            check(f"account {a['name']} may only read", e.code == 497)
    try:
        ch.ask("SELECT count() FROM system.users", **me)
        check(f"account {a['name']} sees nothing else", False)
    except ch.Refused as e:
        check(f"account {a['name']} sees nothing else", e.code == 497)
if ch.WANTED["cluster"]:
    n = ch.rows("SELECT uniqExact(hostName()) FROM clusterAllReplicas(default, system.one)")[0][0]
    trap = ch.rows(f"SELECT database || '.' || name FROM system.tables WHERE database IN ({', '.join(map(ch.text, ch.WANTED['databases']))}) AND engine LIKE '%MergeTree' AND engine NOT LIKE 'Replicated%'")
    check("every table has the engine Replicated...", not trap, "each server has other rows of: " + ", ".join(t for t, in trap) if trap else "")
    check("one server reaches all others, encrypted", n == len(ch.SERVERS), f"{n} of {len(ch.SERVERS)}")
sys.exit(wrong > 0)
