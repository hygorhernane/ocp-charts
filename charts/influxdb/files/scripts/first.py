"""Runs beside InfluxDB. An empty InfluxDB lets the first visitor become its administrator, so this makes the administrator
from the Secret at once. Only then does the pod count as ready, and the Service leads others here. If somebody else was
faster, or the database belongs to another Secret, the token does not fit and the pod never becomes ready."""
import http.server
import json
import os
import signal
import threading
import time

import ifx

state = {"ready": False}


class Probe(http.server.BaseHTTPRequestHandler):
    def do_GET(self):
        self.send_response(200 if state["ready"] else 503)
        self.end_headers()

    def log_message(self, *a):
        pass


def main():
    if ifx.TLS:      # the server of this pod, by its address inside the pod; the certificate is still checked
        ifx.TLS.check_hostname = False
    said = ""
    while not state["ready"]:
        s, d, _ = ifx.call("/api/v2/setup", auth="", timeout=10)
        if s == 200 and d.get("allowed"):
            s, d, _ = ifx.call("/api/v2/setup", {"username": ifx.ADMIN, "password": ifx.secret("admin-password"), "org": ifx.ORG, "bucket": ifx.BUCKET,
                                                  "retentionPeriodSeconds": int(os.environ["RETENTION"]), "token": ifx.secret("admin-token")}, auth="")
            now = "InfluxDB is set up" if s == 201 else f"the first setup was refused: {s} {json.dumps(d)[:300]}"
        elif s == 200:
            s, d, _ = ifx.call("/api/v2/orgs?limit=1")
            state["ready"] = s == 200
            now = "ready" if s == 200 else (
                "InfluxDB does not know the admin-token of the Secret. Either this volume belongs to another installation (then use its Secret), or the token was "
                "deleted in InfluxDB, or a stranger set it up first (then delete the volume)" if s == 401 else f"InfluxDB answers {s}")
        else:
            now = "waiting for InfluxDB"
        if now != said:
            print("chart:", now)
            said = now
        time.sleep(0.2 if s in (0, 201) else 0 if state["ready"] else 5)


signal.signal(signal.SIGTERM, lambda *a: os._exit(0))      # the first program of a container is not stopped by it on its own
threading.Thread(target=main, daemon=True).start()
http.server.ThreadingHTTPServer(("", 8087), Probe).serve_forever()
