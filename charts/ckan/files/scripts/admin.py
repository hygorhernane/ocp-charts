"""Makes the first administrator."""
import os

from ckan.cli import CKANConfigLoader
from ckan.config.middleware import make_app
from chart_lib import INI, say, site

app = make_app(CKANConfigLoader(INI).get_config())
from ckan import model   # noqa: E402
from ckan.plugins import toolkit   # noqa: E402

s = site()
with app._wsgi_app.test_request_context() if hasattr(app, '_wsgi_app') else app.test_request_context():
    me = toolkit.get_action('get_site_user')({'ignore_auth': True}, {})['name']
    user = model.User.get(s['adminUser'])
    if not user:
        toolkit.get_action('user_create')({'user': me, 'ignore_auth': True}, {'name': s['adminUser'], 'email': s['adminEmail'], 'password': os.environ['ADMIN_PASSWORD']})
        user = model.User.get(s['adminUser'])
    user.sysadmin = True
    model.repo.commit_and_remove()
say('administrator', s['adminUser'])
