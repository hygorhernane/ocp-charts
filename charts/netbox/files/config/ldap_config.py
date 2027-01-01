"""Sign-in with a directory. NetBox reads this file next to configuration.py."""
import chart_lib as lib
import ldap
from django_auth_ldap.config import LDAPSearch, NestedMemberDNGroupType
from ldap.filter import filter_format


class Groups(NestedMemberDNGroupType):
    """Groups in groups, too. Directories write their members as member or as uniqueMember."""
    def __init__(self):
        super().__init__('member')

    def find_groups_with_any_member(self, people, search, connection):
        return search.search_with_additional_term_string('(|%s)' % ''.join(filter_format(f'({a}=%s)', [dn]) for dn in people for a in ('member', 'uniqueMember'))).execute(connection)


_a = lib.settings()['auth']
AUTH_LDAP_SERVER_URI = f"{'ldaps' if _a['security'] == 'ssl' else 'ldap'}://{_a['host']}:{_a['port']}"
AUTH_LDAP_START_TLS = _a['security'] == 'starttls'
AUTH_LDAP_CONNECTION_OPTIONS = {ldap.OPT_REFERRALS: 0, ldap.OPT_NETWORK_TIMEOUT: 10, ldap.OPT_TIMEOUT: 20}
if _a['security'] != 'none':
    AUTH_LDAP_GLOBAL_OPTIONS = {ldap.OPT_X_TLS_REQUIRE_CERT: ldap.OPT_X_TLS_DEMAND, ldap.OPT_X_TLS_CACERTFILE: lib.CA}
    AUTH_LDAP_CONNECTION_OPTIONS |= {ldap.OPT_X_TLS_REQUIRE_CERT: ldap.OPT_X_TLS_DEMAND, ldap.OPT_X_TLS_CACERTFILE: lib.CA, ldap.OPT_X_TLS_NEWCTX: 0}
AUTH_LDAP_BIND_DN, AUTH_LDAP_BIND_PASSWORD = _a['bindDn'], lib.secret('sign-in/ldap-password', needed=False)
AUTH_LDAP_USER_SEARCH = LDAPSearch(_a['userBase'], ldap.SCOPE_SUBTREE, _a['userFilter'].replace('%', '%%').replace('{0}', '%(user)s'))
AUTH_LDAP_USER_ATTR_MAP = {'first_name': 'givenName', 'last_name': 'sn', 'email': 'mail'}
if _a['groupBase']:
    AUTH_LDAP_GROUP_SEARCH = LDAPSearch(_a['groupBase'], ldap.SCOPE_SUBTREE, _a['groupFilter'])
    AUTH_LDAP_GROUP_TYPE = Groups()
    AUTH_LDAP_MIRROR_GROUPS = True      # done by chart_auth.py: only groups that NetBox has
AUTH_LDAP_CACHE_TIMEOUT = 0
