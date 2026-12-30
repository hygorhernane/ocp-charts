"""Runs before MLflow starts: certificate authorities, the tables of the database, and the accounts of the chart.
Several pods may run it at the same time; a lock in the database lets one after the other do its work."""
import glob
import json
import os
import sys
import time


def say(text):
    print("chart:", text, flush=True)


def authorities():
    if not os.path.isdir("/ca-sources"):
        return
    own = sorted(p for p in glob.glob("/ca-sources/*") if p.endswith((".crt", ".pem")))
    if not own:
        sys.exit("chart: trustedCA has no key that ends in .crt or .pem")
    with open("/ca/ca.pem", "w") as out:
        for path in ["/etc/pki/ca-trust/extracted/pem/tls-ca-bundle.pem", *own]:
            with open(path) as f:
                out.write(f.read().rstrip() + "\n")
    say(f"{len(own)} file(s) with authorities of yours added to the public ones")


def connect(engine):
    for attempt in range(100):
        try:
            return engine.connect()
        except Exception as e:  # not up yet, or not letting us in: the last try says why
            if attempt == 99:
                sys.exit(f"chart: the database does not answer: {e.__cause__ or e}")
            if attempt % 10 == 0:
                say("waiting for the database")
            time.sleep(3)


def tables(engine, url):
    import sqlalchemy

    from mlflow.store.db import utils

    if sqlalchemy.inspect(engine).has_table("experiments"):
        utils._upgrade_db(engine)
        say("tables are up to date")
    else:
        utils._initialize_tables(engine)
        say("tables made")


def accounts(url):
    from mlflow.server.auth.sqlalchemy_store import SqlAlchemyStore

    store = SqlAlchemyStore()
    store.init_db(url)
    with open("/config/accounts.json") as f:
        wanted = json.load(f)
    for i, account in enumerate(wanted):
        name, admin, password = account["name"], account["admin"], os.environ[f"ACCOUNT_{i}"]
        if len(password) < 12:
            sys.exit(f"chart: the password of the account {name} is shorter than 12 characters")
        if not store.has_user(name):
            store.create_user(name, password, is_admin=admin)
            say(f"account {name} made")
            continue
        change = {}
        if not store.authenticate_user(name, password):
            change["password"] = password
        if store.get_user(name).is_admin != admin:
            change["is_admin"] = admin
        if change:
            store.update_user(name, **change)
            say(f"account {name}: {' and '.join(change)} set as in the chart")


def main():
    authorities()
    import sqlalchemy

    url = os.environ["MLFLOW_BACKEND_STORE_URI"]
    engine = sqlalchemy.create_engine(url)
    with connect(engine) as lock:
        lock.execute(sqlalchemy.text("select pg_advisory_lock(7263541)"))
        try:
            tables(engine, url)
            accounts(url)
        finally:
            lock.execute(sqlalchemy.text("select pg_advisory_unlock(7263541)"))
    say("ready")


if __name__ == "__main__":
    main()
