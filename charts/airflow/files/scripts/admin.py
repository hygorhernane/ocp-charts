# Makes the administrator when no user of that name exists. An existing user is left as it is, also the password.
import os
from airflow.providers.fab.auth_manager.cli_commands.utils import get_application_builder

name = os.environ["ADMIN_USER"]
with get_application_builder() as appbuilder:
    sm = appbuilder.sm
    if sm.find_user(username=name):
        print(f"chart: user {name} exists, not changed")
    else:
        user = sm.add_user(username=name, first_name="Airflow", last_name="Administrator", email=os.environ["ADMIN_EMAIL"],
                           role=sm.find_role("Admin"), password=open("/secrets/admin-password").read().strip())
        if not user:
            raise SystemExit(f"chart: could not make the user {name}")
        print(f"chart: user {name} made")
