"""Files in a bucket (S3), with Python's own library only. Requests are signed as Amazon's version 4 asks for."""
import datetime
import hashlib
import hmac
import http.client
import os
import shutil
import ssl
import urllib.parse
import xml.etree.ElementTree as ET


class S3:
    def __init__(self):
        e = os.environ
        self.region, self.bucket, self.prefix = e["S3_REGION"], e["S3_BUCKET"], e["S3_PREFIX"].strip("/")
        self.url = urllib.parse.urlsplit(e["S3_ENDPOINT"] or f"https://s3.{self.region}.amazonaws.com")
        self.id, self.key = e["S3_ID"].strip(), e["S3_KEY"].strip()
        self.tls = ssl.create_default_context()
        self.times = {}
        self.tls.verify_flags &= ~ssl.VERIFY_X509_STRICT      # certificates made by hand often lack an extension that Python insists on
        for d, _, files in os.walk("/company-ca"):
            for f in files:
                if f.endswith((".crt", ".pem")):
                    self.tls.load_verify_locations(os.path.join(d, f))

    def call(self, method, key="", query=None, send=None, save=None):
        """send: a file to put; save: a file to write the answer to."""
        sha = hashlib.sha256()
        if send:
            with open(send, "rb") as f:
                while part := f.read(1 << 20):
                    sha.update(part)
        path = urllib.parse.quote(f"/{self.bucket}" + (f"/{key}" if key else ""))
        ask = "&".join(f"{urllib.parse.quote(k, safe='')}={urllib.parse.quote(str(v), safe='')}" for k, v in sorted((query or {}).items()))
        now = datetime.datetime.now(datetime.timezone.utc)
        day, stamp = now.strftime("%Y%m%d"), now.strftime("%Y%m%dT%H%M%SZ")
        h = {"host": self.url.netloc, "x-amz-content-sha256": sha.hexdigest(), "x-amz-date": stamp}
        names = ";".join(sorted(h))
        text = "\n".join([method, path, ask, *(f"{k}:{h[k]}" for k in sorted(h)), "", names, h["x-amz-content-sha256"]])
        scope = f"{day}/{self.region}/s3/aws4_request"
        k = ("AWS4" + self.key).encode()
        for x in (day, self.region, "s3", "aws4_request"):
            k = hmac.new(k, x.encode(), hashlib.sha256).digest()
        sign = hmac.new(k, f"AWS4-HMAC-SHA256\n{stamp}\n{scope}\n{hashlib.sha256(text.encode()).hexdigest()}".encode(), hashlib.sha256).hexdigest()
        h["Authorization"] = f"AWS4-HMAC-SHA256 Credential={self.id}/{scope}, SignedHeaders={names}, Signature={sign}"
        if send:
            h["Content-Length"] = str(os.path.getsize(send))
        secure = self.url.scheme == "https"
        c = http.client.HTTPSConnection(self.url.netloc, timeout=300, context=self.tls) if secure else http.client.HTTPConnection(self.url.netloc, timeout=300)
        with open(send or os.devnull, "rb") as f:
            c.request(method, path + ("?" + ask if ask else ""), body=f if send else None, headers=h)
            r = c.getresponse()
            if save and r.status < 300:
                with open(save, "wb") as out:
                    shutil.copyfileobj(r, out, 1 << 20)
                body = b""
            else:
                body = r.read()
        c.close()
        if r.status >= 300:
            raise SystemExit(f"bucket: {method} {path} answered {r.status}: {body[:400].decode(errors='replace')}")
        return body

    def put(self, name, file):
        self.call("PUT", f"{self.prefix}/{name}", send=file)

    def get(self, name, file):
        self.call("GET", f"{self.prefix}/{name}", save=file)

    def delete(self, name):
        self.call("DELETE", f"{self.prefix}/{name}")

    def list(self):
        """All files of this installation, without the prefix: {name: size}."""
        found, more = {}, {}
        while True:
            t = ET.fromstring(self.call("GET", query={"list-type": 2, "prefix": self.prefix + "/", **more}))
            n = t.tag.split("}")[0] + "}" if "}" in t.tag else ""
            for c in t.iter(n + "Contents"):
                name = c.find(n + "Key").text[len(self.prefix) + 1:]
                found[name] = int(c.find(n + "Size").text)
                self.times[name] = c.find(n + "LastModified").text
            if t.findtext(n + "IsTruncated") != "true":
                return found
            more = {"continuation-token": t.findtext(n + "NextContinuationToken")}

    def age(self, name):
        """Seconds since this file came, as the last list said."""
        return (datetime.datetime.now(datetime.timezone.utc) - datetime.datetime.fromisoformat(self.times[name])).total_seconds()
