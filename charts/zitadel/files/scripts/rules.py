"""Sets the rules, the mail server and the demo as the values say. Runs after every change, and leaves alone what is right already."""
import json
import os
import time

import zitadel as z

MARK = "Set by the Helm chart"
RULES, SMTP = json.loads(os.environ["RULES"]), json.loads(os.environ["SMTP"])


def sign_in():
    old = z.must("GET", "/admin/v1/policies/login")["policy"]
    new = {k: v for k, v in old.items() if k not in ("details", "isDefault", "secondFactors", "multiFactors", "idps")}
    new.update(allowRegister=RULES["registration"], forceMfa=RULES["requireMfa"], ignoreUnknownUsernames=RULES["hideUnknownUsers"])
    if any(bool(old.get(k)) != bool(new[k]) for k in ("allowRegister", "forceMfa", "ignoreUnknownUsernames")):
        z.must("PUT", "/admin/v1/policies/login", new)
    z.must("PUT", "/admin/v1/policies/password/lockout", {"maxPasswordAttempts": RULES["lockAfter"], "maxOtpAttempts": RULES["lockAfter"]})
    print("chart: rules set:", ", ".join(f"{k}={json.dumps(v)}" for k, v in RULES.items()))


def mail():
    mine = [x for x in z.must("POST", "/admin/v1/email/_search", {}).get("result", []) if x.get("description") == MARK]
    if not SMTP["enabled"]:
        for x in mine:
            if x.get("state") == "EMAIL_PROVIDER_ACTIVE":
                z.must("POST", f"/admin/v1/email/{x['id']}/_deactivate", {})
                print("chart: the mail server is switched off")
        return
    want = {"senderAddress": SMTP["from"], "senderName": SMTP["fromName"], "replyToAddress": SMTP["replyTo"], "host": f"{SMTP['host']}:{SMTP['port']}",
            "tls": SMTP["tls"], "user": SMTP["username"], "description": MARK}
    if SMTP["username"]:
        want.update(password=z.secret("smtp-password"), plain={"password": z.secret("smtp-password")})
    else:
        want["none"] = {}
    if mine:
        n = mine[0]["id"]
        z.must("PUT", f"/admin/v1/email/smtp/{n}", want)
    else:
        n = z.must("POST", "/admin/v1/email/smtp", want)["id"]
    for _ in range(30):      # what was just made can be found a moment later
        if any(x["id"] == n for x in z.must("POST", "/admin/v1/email/_search", {}).get("result", [])):
            break
        time.sleep(1)
    s, d = z.call("POST", f"/admin/v1/email/{n}/_activate", {})
    if s != 200 and "already" not in z.reason(d).lower():
        raise SystemExit(f"chart: the mail server cannot be switched on: {s} {z.reason(d)}")
    print(f"chart: mail goes through {want['host']}")


def later(what, get):
    for _ in range(40):
        got = get()
        if got:
            return got
        time.sleep(0.5)
    raise SystemExit(f"chart: {what} does not appear")


def demo():
    def org():
        found = z.must("POST", "/v2/organizations/_search", {"queries": [{"nameQuery": {"name": "Example Ltd", "method": "TEXT_QUERY_METHOD_EQUALS"}}]}).get("result")
        return found and found[0]["id"]

    def project():
        found = z.must("POST", P + "/ListProjects", {"filters": [{"projectNameFilter": {"projectName": "Example intranet"}}]}).get("projects")
        return found and found[0]["projectId"]

    P, A, G = "/zitadel.project.v2.ProjectService", "/zitadel.application.v2.ApplicationService", "/zitadel.authorization.v2.AuthorizationService"
    password = z.secret("demo-password")
    if not org():
        z.must("POST", "/v2/organizations", {"name": "Example Ltd"})
    o = later("the example organisation", org)
    if not project():
        z.must("POST", P + "/CreateProject", {"organizationId": o, "name": "Example intranet", "projectRoleAssertion": True})
    p = later("the example project", project)
    for key, name in (("reader", "Can read"), ("editor", "Can write"), ("manager", "Can decide")):
        z.must("POST", P + "/AddProjectRole", {"projectId": p, "roleKey": key, "displayName": name})
    if not z.must("POST", A + "/ListApplications", {"filters": [{"projectIdFilter": {"projectId": p}}]}).get("applications"):
        z.must("POST", A + "/CreateApplication", {"projectId": p, "name": "Example web page", "oidcConfiguration": {
            "redirectUris": ["https://intranet.example.com/callback"], "postLogoutRedirectUris": ["https://intranet.example.com/"], "responseTypes": ["OIDC_RESPONSE_TYPE_CODE"],
            "grantTypes": ["OIDC_GRANT_TYPE_AUTHORIZATION_CODE"], "applicationType": "OIDC_APP_TYPE_USER_AGENT", "authMethodType": "OIDC_AUTH_METHOD_TYPE_NONE", "version": "OIDC_VERSION_1_0"}})
    people = {"demo@example.com": ("Dana", "Demo", ["editor"]), "ana@example.com": ("Ana", "Costa", ["reader"]), "bruno@example.com": ("Bruno", "Lima", ["reader", "manager"])}
    for mail_, (first, last, roles) in people.items():
        if not z.person(mail_):
            u = z.must("POST", "/v2/users/human", {"username": mail_, "organization": {"orgId": o}, "profile": {"givenName": first, "familyName": last},
                                                   "email": {"email": mail_, "isVerified": True}, "password": {"password": password, "changeRequired": False}})
            if u:
                z.must("POST", G + "/CreateAuthorization", {"userId": u["userId"], "projectId": p, "organizationId": o, "roleKeys": roles})
            later(mail_, lambda m=mail_: z.person(m))
    print(f"chart: demo ready: organisation Example Ltd with {', '.join(people)}")


z.wait()
sign_in()
mail()
if os.environ["DEMO"] == "true":
    demo()
