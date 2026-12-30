"""Who is asking? MLflow calls authenticate() for every request, except its static files and /health.

1. Prometheus shows a password of its own, which opens /metrics and nothing else.
2. The company sign-in (oauth2-proxy, in the same pod) shows a password that only it knows, with the person's mail
   address and groups. Headers with names or groups from anybody else mean nothing here.
3. Everybody else needs an account of MLflow.

The Assistant is closed for everybody: its tools run commands inside this pod, and MLflow lets a caller use them who seems
to sit at the same computer, which is what a proxy in the same pod looks like."""
import hmac
import json
import os
import re
import secrets

from flask import Response, request
from werkzeug.datastructures import Authorization

from mlflow.exceptions import MlflowException
from mlflow.server import auth

ASSISTANT = re.compile(r"/mlflow/assistant(/|$)")
ADMIN = os.environ["MLFLOW_AUTH_ADMIN_USERNAME"]
METRICS = os.environ.get("CHART_METRICS_PASSWORD", "")
PROXY = os.environ.get("CHART_PROXY_PASSWORD", "")
ADMIN_GROUPS = set(json.loads(os.environ.get("CHART_ADMIN_GROUPS", "[]")))


def same(given, expected):
    return bool(expected) and hmac.compare_digest((given or "").encode(), expected.encode())


def person(mail):
    """The account of somebody who came through the company sign-in; made at the first visit."""
    name = (mail or "").strip().lower()
    if "@" not in name:  # never one of the accounts of MLflow, whose names have no @
        return auth.make_basic_auth_response()
    groups = {g.strip() for g in request.headers.get("X-Forwarded-Groups", "").split(",")}
    admin = bool(groups & ADMIN_GROUPS)
    if not auth.store.has_user(name):
        try:
            auth.store.create_user(name, secrets.token_urlsafe(48), is_admin=admin)  # a password that nobody knows
        except MlflowException:  # made by another request at the same moment
            pass
    if auth.store.get_user(name).is_admin != admin:
        auth.store.update_user(name, is_admin=admin)
    return Authorization("basic", {"username": name, "password": ""})


def authenticate():
    if ASSISTANT.search(request.path):
        return Response("The MLflow Assistant is switched off here.", 403)
    given = request.authorization
    if given is not None:
        if given.type == "bearer" and request.path == "/metrics" and same(given.token, METRICS):
            return Authorization("basic", {"username": ADMIN, "password": ""})
        if given.type == "basic" and same(given.password, PROXY):
            return person(given.username)
        if given.type != "basic":
            return auth.make_basic_auth_response()
    return auth.authenticate_request_basic_auth()
