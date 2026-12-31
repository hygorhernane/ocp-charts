"""Files in a bucket (S3), with Python's own library only. Requests are signed as Amazon's version 4 asks for. Large files go in parts."""
import datetime
import hashlib
import hmac
import http.client
import os
import shutil
import ssl
import time
import urllib.parse
import xml.etree.ElementTree as ET

PART = 64 << 20   # 10,000 parts are allowed: 640 GB; more for larger files


class Refused(SystemExit):
    pass


class S3:
    def __init__(self):
        e = os.environ
        self.region, self.bucket, self.prefix = e['S3_REGION'], e['S3_BUCKET'], e['S3_PREFIX'].strip('/')
        self.url = urllib.parse.urlsplit(e['S3_ENDPOINT'] or f'https://s3.{self.region}.amazonaws.com')
        self.id, self.key = e['S3_ID'].strip(), e['S3_KEY'].strip()
        self.tls = ssl.create_default_context()
        self.tls.verify_flags &= ~ssl.VERIFY_X509_STRICT   # it refuses hand-made certificates without an Authority Key Identifier; authority and name are still checked
        for folder, _, files in os.walk('/company-ca'):
            for f in files:
                if f.endswith(('.crt', '.pem')):
                    self.tls.load_verify_locations(os.path.join(folder, f))

    def call(self, method, key='', query=None, send=None, save=None):
        """Three tries. send: bytes. save: a file for the answer. Gives the body and the headers of the answer."""
        for n in (1, 2, 3):
            try:
                return self.once(method, key, query, send, save)
            except (OSError, http.client.HTTPException) as error:
                if n == 3:
                    raise Refused(f'bucket: {method} /{self.bucket}/{key}: {type(error).__name__}: {error}') from None
                time.sleep(4 * n)

    def once(self, method, key, query, send, save):
        path = urllib.parse.quote(f'/{self.bucket}' + (f'/{key}' if key else ''))
        ask = '&'.join(f"{urllib.parse.quote(k, safe='')}={urllib.parse.quote(str(v), safe='')}" for k, v in sorted((query or {}).items()))
        stamp = datetime.datetime.now(datetime.timezone.utc).strftime('%Y%m%dT%H%M%SZ')
        h = {'host': self.url.netloc, 'x-amz-content-sha256': hashlib.sha256(send or b'').hexdigest(), 'x-amz-date': stamp}
        names, scope = ';'.join(sorted(h)), f'{stamp[:8]}/{self.region}/s3/aws4_request'
        text = '\n'.join([method, path, ask, *(f'{k}:{h[k]}' for k in sorted(h)), '', names, h['x-amz-content-sha256']])
        k = ('AWS4' + self.key).encode()
        for x in scope.split('/'):
            k = hmac.new(k, x.encode(), hashlib.sha256).digest()
        sign = hmac.new(k, f'AWS4-HMAC-SHA256\n{stamp}\n{scope}\n{hashlib.sha256(text.encode()).hexdigest()}'.encode(), hashlib.sha256).hexdigest()
        h['Authorization'] = f'AWS4-HMAC-SHA256 Credential={self.id}/{scope}, SignedHeaders={names}, Signature={sign}'
        more = {'context': self.tls} if self.url.scheme == 'https' else {}
        c = (http.client.HTTPSConnection if more else http.client.HTTPConnection)(self.url.netloc, timeout=300, **more)
        try:
            c.request(method, path + ('?' + ask if ask else ''), body=send, headers=h)
            r = c.getresponse()
            if save and r.status < 300:
                with open(save, 'wb') as out:
                    shutil.copyfileobj(r, out, 1 << 20)
                if r.length:   # what is still missing
                    raise http.client.IncompleteRead(b'', r.length)
                return b'', r.headers
            body = r.read()
        finally:
            c.close()
        if r.status >= 500:
            raise http.client.HTTPException(f'answered {r.status}')
        if r.status >= 300:
            raise Refused(f'bucket: {method} {path} answered {r.status}: {body[:300].decode(errors="replace")}')
        return body, r.headers

    def put(self, name, file):
        key, size = f'{self.prefix}/{name}', os.path.getsize(file)
        with open(file, 'rb') as f:
            if size <= PART:
                self.call('PUT', key, send=f.read())
                return
            part = max(PART, size // 9000)
            up = self.find(ET.fromstring(self.call('POST', key, {'uploads': ''})[0]), 'UploadId').text
            try:
                tags = []
                while data := f.read(part):
                    tags.append(self.call('PUT', key, {'partNumber': len(tags) + 1, 'uploadId': up}, send=data)[1]['ETag'])
                done = ''.join(f'<Part><PartNumber>{i}</PartNumber><ETag>{t}</ETag></Part>' for i, t in enumerate(tags, 1))
                body = self.call('POST', key, {'uploadId': up}, send=f'<CompleteMultipartUpload>{done}</CompleteMultipartUpload>'.encode())[0]
                if b'<Error>' in body:
                    raise Refused(f'bucket: {key}: {body[:300].decode(errors="replace")}')
            except BaseException:
                self.call('DELETE', key, {'uploadId': up})
                raise

    def get(self, name, file):
        self.call('GET', f'{self.prefix}/{name}', save=file)

    def delete(self, name):
        self.call('DELETE', f'{self.prefix}/{name}')

    @staticmethod
    def find(tree, name):
        return next((x for x in tree.iter() if x.tag.split('}')[-1] == name), None)

    def list(self):
        """All files of this installation, without the prefix: {name: size}."""
        found, more = {}, {}
        while True:
            t = ET.fromstring(self.call('GET', query={'list-type': 2, 'prefix': self.prefix + '/', **more})[0])
            for c in t.iter():
                if c.tag.split('}')[-1] == 'Contents':
                    found[self.find(c, 'Key').text[len(self.prefix) + 1:]] = int(self.find(c, 'Size').text)
            if (self.find(t, 'IsTruncated') is None) or self.find(t, 'IsTruncated').text != 'true':
                return found
            more = {'continuation-token': self.find(t, 'NextContinuationToken').text}
