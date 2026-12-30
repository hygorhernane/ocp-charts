# pgAdmin reads this file by itself. Passwords come from files; everything else from settings.json (the chart's values).
import json as _json, os as _os

def _read(name):
    with open(name, encoding="utf-8") as f:
        return f.read().strip()

_s = _json.loads(_read("/settings/settings.json"))
UPGRADE_CHECK_ENABLED = False
SHOW_GRAVATAR_IMAGE = False
LLM_ENABLED = False
PASSWORD_LENGTH_MIN = 12
SESSION_COOKIE_SECURE = _s["https"]
STRICT_TRANSPORT_SECURITY_ENABLED = _s["https"]
AUTHENTICATION_SOURCES = ["internal"]

if _s.get("oidc"):
    _o = _s["oidc"]
    AUTHENTICATION_SOURCES = ["oauth2", "internal"]
    OAUTH2_AUTO_CREATE_USER = True
    # Without this, everybody would have to make up one more password for the database passwords they save.
    MASTER_PASSWORD_HOOK = "/opt/venv/bin/python -I /scripts/saved-passwords-key.py %u"
    OAUTH2_CONFIG = [{
        "OAUTH2_NAME": _o["name"], "OAUTH2_DISPLAY_NAME": _o["displayName"], "OAUTH2_ICON": "fa-sign-in-alt", "OAUTH2_BUTTON_COLOR": "#326690",
        "OAUTH2_CLIENT_ID": _o["clientId"], "OAUTH2_CLIENT_SECRET": _read("/oidc/oidc-client-secret") if _os.path.exists("/oidc") else "",
        "OAUTH2_SERVER_METADATA_URL": _o["issuer"].rstrip("/") + "/.well-known/openid-configuration",
        "OAUTH2_SCOPE": _o["scopes"], "OAUTH2_USERNAME_CLAIM": _o["usernameClaim"], "OAUTH2_SSL_CERT_VERIFICATION": True,
        "OAUTH2_ADDITIONAL_CLAIMS": {_o["groupsClaim"]: _o["allowedGroups"]} if _o["allowedGroups"] else None,
        "OAUTH2_ROLE_CLAIM": _o["groupsClaim"] if _o["adminGroups"] else None,
        "OAUTH2_ROLE_CLAIM_MAPPING": {g: "Administrator" for g in _o["adminGroups"]} or None,
    }]

globals().update(_s["config"])
