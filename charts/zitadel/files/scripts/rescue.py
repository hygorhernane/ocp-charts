"""The first administrator cannot sign in any more: unlocks them, and gives them the password in the Secret, which they must change at once."""
import os

import zitadel as z

z.wait(60)
who = z.person(os.environ["ADMIN"])
if not who:
    raise SystemExit(f"chart: there is nobody with the name {os.environ['ADMIN']}. Set zitadel.admin.email to the name of an administrator that exists")
if who.get("state") == "USER_STATE_LOCKED":
    z.must("POST", f"/v2/users/{who['userId']}/unlock", {})
    print("chart: unlocked")
elif who.get("state") == "USER_STATE_INACTIVE":
    z.must("POST", f"/v2/users/{who['userId']}/reactivate", {})
    print("chart: active again")
z.must("POST", f"/v2/users/{who['userId']}/password", {"newPassword": {"password": z.secret("admin-password"), "changeRequired": True}})
print(f"chart: {os.environ['ADMIN']} has the password admin-password of the Secret again, and must change it at the next sign-in. A second factor stays as it is")
