"""Talks to OpenBao over HTTPS, with Python's own library only."""
import http.client
import json
import os
import shutil
import ssl
import urllib.parse

URL = os.environ["URL"]


class Refused(Exception):
    def __init__(self, status, text):
        super().__init__(f"answer {status}: {text[:300]}")
        self.status = status


def call(method, path, body=None, token="", url="", send=None, save=None, timeout=60, hops=5):
    """body: an object to send as JSON; send: a file to send; save: a file to write the answer to."""
    u = urllib.parse.urlsplit(url or URL)
    c = http.client.HTTPSConnection(u.hostname, u.port, timeout=timeout, context=ssl.create_default_context(cafile="/ca/ca.crt"))
    head = {"X-Vault-Token": token} if token else {}
    try:
        if send:
            with open(send, "rb") as f:
                c.request(method, "/v1/" + path, body=f, headers={**head, "Content-Length": str(os.path.getsize(send))})
                r = c.getresponse()
        else:
            c.request(method, "/v1/" + path, body=json.dumps(body) if body is not None else None, headers=head)
            r = c.getresponse()
        if r.status == 307 and hops:
            # Shortly after a start, a server does not pass requests on, but names the leader. Only a server with our certificate is asked.
            to = urllib.parse.urlsplit(r.getheader("Location", ""))
            return call(method, path, body, token, f"https://{to.netloc}", send, save, timeout, hops - 1)
        if r.status >= 300 and not path.startswith("sys/health"):
            raise Refused(r.status, r.read().decode(errors="replace").strip())
        if save:
            with open(save, "wb") as f:
                shutil.copyfileobj(r, f, 1 << 20)
            return None
        text = r.read()
        return json.loads(text) if text else None
    finally:
        c.close()


def leader():
    """The address of the server that writes. Files go straight to it."""
    return call("GET", "sys/leader")["leader_address"]
