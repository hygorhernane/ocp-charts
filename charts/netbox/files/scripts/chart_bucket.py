"""The bucket (S3): files of NetBox in <prefix>/live, backups in <prefix>/<date>."""
import chart_lib as lib


def config():
    from botocore.config import Config
    return Config(signature_version='s3v4', s3={'addressing_style': 'path'}, connect_timeout=10, read_timeout=120, retries={'max_attempts': 5},
                  # Many servers other than Amazon's do not know the newer checksums.
                  request_checksum_calculation='when_required', response_checksum_validation='when_required')


def access():
    b = lib.settings()['bucket']
    return b, {'endpoint_url': b['endpoint'] or None, 'region_name': b['region'], 'verify': lib.CA}, lib.secret('bucket/access-key'), lib.secret('bucket/secret-key')


class Bucket:
    def __init__(self, folder='', prefix=''):
        import boto3
        b, where, key, secret = access()
        self.c = boto3.client('s3', aws_access_key_id=key, aws_secret_access_key=secret, config=config(), **where)
        self.name, self.folder = b['name'], '/'.join(x for x in (prefix or b['prefix'], folder) if x) + '/'

    def list(self):
        """All files in the folder: {name: size}."""
        found = {}
        for page in self.c.get_paginator('list_objects_v2').paginate(Bucket=self.name, Prefix=self.folder):
            found.update({o['Key'][len(self.folder):]: o['Size'] for o in page.get('Contents', [])})
        return found

    def put(self, name, file):
        self.c.upload_file(file, self.name, self.folder + name)

    def get(self, name, file):
        self.c.download_file(self.name, self.folder + name, file)

    def delete(self, name):
        self.c.delete_object(Bucket=self.name, Key=self.folder + name)
