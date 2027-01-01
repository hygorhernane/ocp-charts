"""For a lost password: gives the administrator the password from the Secret again, and the rights. kubectl exec deploy/<name> -- python /scripts/admin.py"""
import os
import sys

import chart_lib as lib

sys.path.insert(0, '/opt/netbox/netbox')
os.environ['DJANGO_SETTINGS_MODULE'] = 'netbox.settings'
import django      # noqa: E402

django.setup()
from users.models import User      # noqa: E402

a = lib.settings()['admin']
u = User.objects.filter(username=a['username']).first() or User(username=a['username'], email=a['email'])
u.is_superuser = u.is_active = True
u.set_password(lib.secret('keys/admin-password'))
u.save()
lib.say(f'{u.username} can sign in with admin-password from the Secret')
