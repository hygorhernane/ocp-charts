"""The demo's web page: shows the certificate it has at this moment, and takes every new one without a restart."""
import datetime
import html
import http.server
import os
import socket
import ssl
import threading
import time

CRT, KEY, seen, now = "/tls/demo.crt", "/tls/demo.key", [], {}
trust = ssl.create_default_context(cafile="/root-ca/ca.crt")


def facts():
    """What a visitor sees: asks this page itself."""
    with socket.create_connection(("127.0.0.1", 8443), timeout=5) as c, trust.wrap_socket(c, server_hostname="localhost") as t:
        return t.getpeercert()


def watch(ctx):
    last = None
    time.sleep(1)
    while True:
        try:
            changed = os.stat(CRT).st_mtime_ns
            if changed != last:
                ctx.load_cert_chain(CRT, KEY)
                c = facts()
                if not seen or seen[-1][1] != c["serialNumber"]:
                    seen.append((datetime.datetime.now(datetime.timezone.utc), c["serialNumber"], c["notAfter"]))
                    print("certificate", len(seen), "valid until", c["notAfter"])
                now.update(c)
                last = changed
        except (OSError, ssl.SSLError) as e:      # in the middle of a renewal
            print("next try:", e)
        time.sleep(2)


class Page(http.server.BaseHTTPRequestHandler):
    timeout = 20

    def do_GET(self):
        names = ", ".join(v for _, v in now.get("subjectAltName", ()))
        by = dict(p[0] for p in now.get("issuer", ())).get("commonName", "")
        rows = "".join(f"<tr><td>{i}<td>{t:%H:%M:%S}<td>{html.escape(u)}<td><code>{s[:16]}...</code>" for i, (t, s, u) in list(enumerate(seen, 1))[-10:])
        body = f"""<!doctype html><html lang=en><meta charset=utf-8><meta http-equiv=refresh content=20><title>step-ca demo</title>
<style>body{{font:16px/1.5 system-ui,sans-serif;max-width:46rem;margin:2.5rem auto;padding:0 1rem;color:#1d2733}}h1{{color:#1f3a5f}}td,th{{text-align:left;padding:.3rem .9rem .3rem 0}}code{{background:#eef2f6;padding:.1rem .3rem}}</style>
<h1>This page has a certificate from your own authority</h1>
<p>Given out by <b>{html.escape(by)}</b> for {html.escape(names)}. It lasts ten minutes and is renewed by itself, without a restart.</p>
<table><tr><th>No.<th>Seen at (UTC)<th>Valid until<th>Number</tr>{rows}</table>
<p>The authority: <code>https://{html.escape(os.environ['CA'])}:9000</code></p>""".encode()
        self.send_response(200)
        for k, v in (("Content-Type", "text/html; charset=utf-8"), ("Content-Length", str(len(body))), ("Cache-Control", "no-store"),
                     ("Content-Security-Policy", "default-src 'none'; style-src 'unsafe-inline'")):
            self.send_header(k, v)
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *a):
        pass


ctx = ssl.create_default_context(ssl.Purpose.CLIENT_AUTH)
ctx.load_cert_chain(CRT, KEY)
threading.Thread(target=watch, args=(ctx,), daemon=True).start()
server = http.server.ThreadingHTTPServer(("", 8443), Page)
server.handle_error = lambda *a: None      # a visitor who hangs up is no news
server.socket = ctx.wrap_socket(server.socket, server_side=True, do_handshake_on_connect=False)
server.serve_forever()
