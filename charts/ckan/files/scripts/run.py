"""Writes ckan.ini from the image's template, the chart's options and the Secrets, then becomes the given command."""
import os
import re
import sys
from urllib.parse import quote

from chart_lib import INI, options

e = os.environ
want = {k: str(v).lower() if isinstance(v, bool) else str(v) for k, v in options().items()}
password = e.pop('REDIS_PASSWORD', '')
want |= {
    'SECRET_KEY': e.pop('SECRET_KEY'),
    # the password stays in PGPASSWORD: CKAN's migrations cannot read an address with % in it
    'sqlalchemy.url': f"postgresql://{quote(e['PGUSER'], safe='')}@{e['PGHOST']}:{e['PGPORT']}/{e['PGDATABASE']}?sslmode={e['PGSSLMODE']}",
    'ckan.redis.url': f"redis://{':' + quote(password, safe='') + '@' if password else ''}{e['REDIS_HOST']}:{e['REDIS_PORT']}/0",
}
if 'SMTP_PASSWORD' in e:
    want['smtp.password'] = e.pop('SMTP_PASSWORD')
with open('/opt/ckan/ckan.ini.dist') as f:
    lines = f.read().split('\n')
out = []
section = None
for line in lines:
    key = re.match(r'([A-Za-z_][\w.]*)\s*=', line)
    if section == 'app:main' and key and key[1] in want:
        continue   # written below
    out.append(line)
    if m := re.match(r'\[(.+)\]', line):
        section = m[1]
        if section == 'app:main':
            out += [f"{k} = {v.replace('%', '%%').replace(chr(10), ' ')}" for k, v in want.items()]
os.makedirs('/tmp/ckan', exist_ok=True)
with open(INI, 'w') as f:
    os.fchmod(f.fileno(), 0o600)
    f.write('\n'.join(out))
e['CKAN_INI'] = INI
os.execvp(sys.argv[1], sys.argv[1:])
