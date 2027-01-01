"""NetBox's settings. They come from the chart's values (/config/settings.json) and from Secrets (/secrets)."""
import os
import sys

sys.path.insert(0, '/scripts')
import chart_lib as lib  # noqa: E402

lib.trust()
lib.accept_handmade()
_S, _secret = lib.settings(), lib.secret
_db, _cache, _auth, _s3, _smtp = _S['database'], _S['cache'], _S['auth'], _S['bucket'], _S['smtp']

ALLOWED_HOSTS = _S['hosts']
CSRF_TRUSTED_ORIGINS = [f'https://{h}' for h in _S['hosts']]
SESSION_COOKIE_SECURE = CSRF_COOKIE_SECURE = True
SECRET_KEY = _secret('keys/secret-key')
API_TOKEN_PEPPERS = lib.peppers()
# The router writes X-Forwarded-For; X-Real-IP, which NetBox asks first by itself, could be invented by a visitor.
HTTP_CLIENT_IP_HEADERS = ('HTTP_X_FORWARDED_FOR', 'REMOTE_ADDR')
TIME_ZONE, DEFAULT_LANGUAGE = _S['timezone'], _S['language']

DATABASES = {'default': {
    'NAME': _db['name'], 'USER': _db['user'], 'PASSWORD': _secret('database/db-password'), 'HOST': _db['host'], 'PORT': _db['port'],
    'CONN_MAX_AGE': 300, 'CONN_HEALTH_CHECKS': True,
    'OPTIONS': {'sslmode': _db['sslMode'], **({'sslrootcert': lib.CA} if _db['sslMode'] == 'verify-full' else {}),
                'application_name': os.environ.get('PART', 'netbox-command'), **lib.LIVELY,
                # A web pod also asks the database to end what a slow page wanted when nobody waits for it any more.
                'options': ' '.join(f'-c {k}={v}' for k, v in {**lib.SERVER, **({
                    'statement_timeout': f"{_S['pageSeconds']}s", 'idle_in_transaction_session_timeout': f"{_S['pageSeconds']}s",
                } if os.environ.get('PART') == 'netbox-web' else {})}.items())},
}}
_redis = {'HOST': _cache['host'], 'PORT': _cache['port'], 'USERNAME': _cache['username'], 'PASSWORD': _secret('cache/cache-password', needed=False), 'SSL': _cache['tls'],
          **({'CA_CERT_PATH': lib.CA} if _cache['tls'] else {})}
_redis['KWARGS'] = {'socket_connect_timeout': 3, 'socket_keepalive': True, 'health_check_interval': 30, **({'socket_timeout': 8} if os.environ.get('PART') == 'netbox-web' else {})}
REDIS = {'tasks': {**_redis, 'DATABASE': _cache['database']}, 'caching': {**_redis, 'DATABASE': _cache['database'] + 1}}

# Uploaded pictures and custom scripts: on a volume, or in a bucket. From a bucket, too, NetBox hands them out itself and asks who wants to see them.
MEDIA_ROOT, SCRIPTS_ROOT, REPORTS_ROOT = (f'{lib.FILES}/{d}' for d in ('media', 'scripts', 'reports'))
if _S['filesIn'] == 'bucket':
    STORAGES = {'default': {'BACKEND': 'chart_storage.Pictures', 'OPTIONS': {}}, 'scripts': {'BACKEND': 'chart_storage.Scripts', 'OPTIONS': {}}}
else:
    for _d in (MEDIA_ROOT, SCRIPTS_ROOT):
        os.makedirs(_d, exist_ok=True)

# Nothing goes out by itself: no usage report, no question for new versions, no news, no list of plugins, no assistant from outside.
CENSUS_REPORTING_ENABLED = COPILOT_ENABLED = False
ISOLATED_DEPLOYMENT = not _S['updateCheck']
RELEASE_CHECK_URL = 'https://api.github.com/repos/netbox-community/netbox/releases' if _S['updateCheck'] else None
METRICS_ENABLED = _S['metrics']
RQ_RETRY_MAX, RQ_RETRY_INTERVAL = 3, 60      # a webhook that was not taken is sent again

if _smtp:
    EMAIL = {'SERVER': _smtp['host'], 'PORT': _smtp['port'], 'USERNAME': _smtp['username'], 'PASSWORD': _secret('smtp/smtp-password', needed=False),
             'USE_SSL': _smtp['security'] == 'ssl', 'USE_TLS': _smtp['security'] == 'starttls', 'FROM_EMAIL': _smtp['from']}
    ADMINS = _smtp['errorsTo']

_line = {'()': 'chart_lib.Json'} if _S['jsonLogs'] else {'format': '%(asctime)s %(levelname)s %(name)s: %(message)s', 'datefmt': '%H:%M:%S'}
LOGGING = {
    'version': 1, 'disable_existing_loggers': False,
    'formatters': {'line': _line}, 'handlers': {'out': {'class': 'logging.StreamHandler', 'formatter': 'line'}, 'none': {'class': 'logging.NullHandler'}},
    'root': {'handlers': ['out'], 'level': 'WARNING'},
    'loggers': {'django.request': {'level': 'ERROR'}, 'django.security.DisallowedHost': {'handlers': ['none'], 'propagate': False}, 'netbox': {'level': 'INFO'}},      # 4xx answers are no errors of the server
}

if _auth['type'] == 'oidc':
    REMOTE_AUTH_BACKEND = [*(['chart_auth.NoPasswords'] if _auth['only'] else []), 'social_core.backends.open_id_connect.OpenIdConnectAuth']
    LOGIN_FORM_HIDDEN = _auth['only']
    SOCIAL_AUTH_OIDC_OIDC_ENDPOINT = _auth['issuer'].rstrip('/').removesuffix('/.well-known/openid-configuration')
    SOCIAL_AUTH_OIDC_KEY, SOCIAL_AUTH_OIDC_SECRET = _auth['clientId'], _secret('sign-in/oidc-client-secret')
    SOCIAL_AUTH_OIDC_SCOPE, SOCIAL_AUTH_OIDC_USERNAME_KEY, SOCIAL_AUTH_OIDC_USE_PKCE = _auth['scopes'], _auth['usernameClaim'], True
    SOCIAL_AUTH_BACKEND_ATTRS = {'oidc': (_auth['name'], 'login')}
    SOCIAL_AUTH_REDIRECT_IS_HTTPS, SOCIAL_AUTH_REQUESTS_TIMEOUT = True, 15
    SOCIAL_AUTH_PIPELINE = (
        'social_core.pipeline.social_auth.social_details', 'social_core.pipeline.social_auth.social_uid', 'social_core.pipeline.social_auth.auth_allowed',
        'chart_auth.may_enter',                                     # a member of auth.oidc.allowedGroups?
        'social_core.pipeline.social_auth.social_user', 'social_core.pipeline.user.get_username', 'social_core.pipeline.user.create_user',
        'social_core.pipeline.social_auth.associate_user', 'social_core.pipeline.social_auth.load_extra_data', 'social_core.pipeline.user.user_details',
        'chart_auth.take_groups',                                   # administrator or not, and the groups
    )
elif _auth['type'] == 'ldap':
    REMOTE_AUTH_BACKEND = 'chart_auth.Directory'

PLUGINS, PLUGINS_CONFIG = _S['plugins'], _S['pluginsConfig']
globals().update(_S['config'])
if _S['python']:
    exec(compile(_S['python'], 'netbox.pythonConfig', 'exec'))
