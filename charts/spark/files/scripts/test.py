"""helm test: are Spark's pages closed without the password, are all workers there, does Spark Connect want its token, does a program run?"""
import base64, json, os, socket, ssl, struct, subprocess, sys, time, urllib.error, urllib.request, uuid

bad = 0
gateway, workers = os.environ["GATEWAY"], int(os.environ["WORKERS"])


def say(ok, text):
    global bad
    print(("ok " if ok else "FAILED ") + text, flush=True)
    bad |= not ok


def secret(name):
    return open("/secrets/" + name).read().strip()


def page(path, password=None):
    r = urllib.request.Request(f"http://{gateway}:8080{path}")
    if password is not None:
        r.add_header("Authorization", "Basic " + base64.b64encode(f"{os.environ['UI_USER']}:{password}".encode()).decode())
    try:
        with urllib.request.urlopen(r, timeout=20) as a:
            return a.status, a.read().decode(errors="replace")
    except urllib.error.HTTPError as e:
        return e.code, ""
    except OSError as e:
        return repr(e), ""


def connect(token):
    """Asks Spark Connect for its version, over HTTP/2 written by hand, because the image has no gRPC for Python. Answer: the bytes of the reply."""
    c = ssl.create_default_context(cafile="/ca/ca.crt" if os.path.exists("/ca/ca.crt") else None)
    c.verify_flags &= ~ssl.VERIFY_X509_STRICT      # certificates made by hand often lack an extension that Python insists on
    c.set_alpn_protocols(["h2"])
    s = c.wrap_socket(socket.create_connection((gateway, 15002), timeout=30), server_hostname=os.environ.get("TLS_NAME") or gateway)
    frame = lambda kind, flags, stream, body: struct.pack(">I", len(body))[1:] + bytes([kind, flags]) + struct.pack(">I", stream) + body
    text = lambda n, v: bytes([n << 3 | 2, len(v)]) + v
    header = lambda k, v: b"\x00" + bytes([len(k)]) + k + (bytes([len(v)]) if len(v) < 127 else b"\x7f" + bytes([len(v) - 127])) + v
    ask = text(1, str(uuid.uuid4()).encode()) + text(2, text(1, b"chart-test")) + text(10, b"")
    h = [(b":method", b"POST"), (b":scheme", b"https"), (b":path", b"/spark.connect.SparkConnectService/AnalyzePlan"), (b":authority", gateway.encode()),
         (b"te", b"trailers"), (b"content-type", b"application/grpc")] + ([(b"authorization", b"Bearer " + token.encode())] if token else [])
    s.sendall(b"PRI * HTTP/2.0\r\n\r\nSM\r\n\r\n" + frame(4, 0, 0, b"") + frame(1, 4, 1, b"".join(header(k, v) for k, v in h)) + frame(0, 1, 1, b"\x00" + struct.pack(">I", len(ask)) + ask))
    f, reply = s.makefile("rb"), b""
    while True:
        head = f.read(9)
        if len(head) < 9:
            return reply
        size, kind, flags, stream = int.from_bytes(head[:3], "big"), head[3], head[4], int.from_bytes(head[5:9], "big")
        body = f.read(size)
        if kind == 4 and not flags & 1:
            s.sendall(frame(4, 1, 0, b""))
        if stream == 1 and kind == 0:
            reply += body
        if stream == 1 and (flags & 1 and kind in (0, 1) or kind == 3) or kind == 7:
            return reply


say(page("/")[0] == 401, "Spark's pages are closed to strangers")
say(page("/", "wrong")[0] == 401, "a wrong password is refused")
for _ in range(40):
    code, text = page("/json/", secret("ui-password"))
    state = json.loads(text) if code == 200 else {}
    if state.get("aliveworkers") == workers:
        break
    time.sleep(3)
say(state.get("aliveworkers") == workers, f"the pages open with the password ({code}); {state.get('aliveworkers')} of {workers} workers, {state.get('cores')} cores, {state.get('memory')} MiB for programs")
if os.environ["CONNECT"] == "true":
    try:
        say(b"4." in connect(secret("connect-token")), "Spark Connect answers, encrypted, to the right token")
        say(connect("wrong") == b"" and connect("") == b"", "and not to a wrong one or none")
    except Exception as e:
        say(False, f"Spark Connect: {e!r}")
code = "from pyspark.sql import SparkSession as S; s=S.builder.appName('chart test').getOrCreate(); print('sum', s.range(1,1000001).selectExpr('sum(id)').first()[0]); s.stop()"
open("/tmp/sum.py", "w").write(code)
r = subprocess.run(["bash", "/scripts/start.sh", "run", "--conf", "spark.cores.max=1", "--executor-memory", "512m", "/tmp/sum.py"], capture_output=True, text=True, timeout=240)
say("sum 500000500000" in r.stdout, "a program runs on the cluster" + ("" if r.returncode == 0 else ": " + r.stderr[-1500:]))
sys.exit(int(bad))
