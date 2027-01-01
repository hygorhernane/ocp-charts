"""Uploaded pictures and custom scripts in a bucket (S3)."""
import mimetypes
import urllib.parse

import chart_bucket
from django.conf import settings
from django.http import FileResponse, Http404
from storages.backends.s3 import S3Storage


def options(folder):
    b, where, key, secret = chart_bucket.access()
    return {'bucket_name': b['name'], 'location': f"{b['prefix']}/live/{folder}", 'access_key': key, 'secret_key': secret, 'default_acl': None, 'client_config': chart_bucket.config(), **where}


class Pictures(S3Storage):
    def __init__(self, **more):
        super().__init__(**{**options('media'), 'file_overwrite': False, **more})

    def url(self, name, *_, **__):      # not the bucket: visitors need no way to it, and NetBox checks who asks
        return settings.MEDIA_URL + urllib.parse.quote(self._normalize_name(name).removeprefix(self.location.strip('/') + '/'))


class Scripts(S3Storage):
    def __init__(self, **more):
        super().__init__(**{**options('scripts'), 'file_overwrite': True, **more})


def serve(request, path, document_root=None):
    """In place of Django's, which only knows folders. NetBox has already checked the rights."""
    from django.core.files.storage import default_storage
    try:
        f = default_storage.open(path)
        f.read(0)
    except (FileNotFoundError, OSError) as error:
        raise Http404 from error
    r = FileResponse(f, content_type=mimetypes.guess_type(path)[0] or 'application/octet-stream')
    r['Cache-Control'] = 'private, max-age=300'
    return r
