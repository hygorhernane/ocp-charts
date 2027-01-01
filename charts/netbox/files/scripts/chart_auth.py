"""Company sign-in: who comes in, who administrates, and the groups. The sign-in service or directory decides, at every sign-in."""
import chart_lib as lib
from django.core.exceptions import PermissionDenied
from social_core.exceptions import AuthForbidden

A = lib.settings()['auth']


def allowed(groups):
    """With allowedGroups: their members, and those of every other group that the values name."""
    return not A['allowedGroups'] or bool(groups & {*A['allowedGroups'], *A['adminGroups'], *A['editGroups'], *A['readGroups']})


def sync(user, groups):
    """Only groups that NetBox has. Memberships that were given by hand and are not in the sign-in go away."""
    from users.models import Group
    user.groups.set(Group.objects.filter(name__in=groups))


def oidc_groups(response):
    value = response
    for part in A['groupsClaim'].split('.'):      # realm_access.roles
        value = value.get(part) if isinstance(value, dict) else None
    return {value} if isinstance(value, str) else {str(g).lstrip('/') for g in value or []}


def claims(backend, response):
    return {**(getattr(backend, 'id_token', None) or {}), **response}


def may_enter(backend, response, *args, **kwargs):
    if not allowed(oidc_groups(claims(backend, response))):
        lib.say('sign-in refused: not a member of auth.oidc.allowedGroups')
        raise AuthForbidden(backend)


def take_groups(backend, user, response, *args, **kwargs):
    groups = oidc_groups(claims(backend, response))
    if A['adminGroups'] and user.is_superuser != bool(groups & set(A['adminGroups'])):
        user.is_superuser = not user.is_superuser
        user.save()
    sync(user, groups)


class NoPasswords:
    """First in the line: with auth.oidc.only no password is accepted, wherever it is sent."""
    def authenticate(self, request, username=None, password=None, **_):
        if password is not None:
            raise PermissionDenied

    def get_user(self, _):
        return None


class Directory:
    def __new__(cls):
        from django_auth_ldap import backend as l
        from netbox.authentication import LDAPBackend

        def mirror(self):
            sync(self._user, set(self._get_groups().get_group_names()))
        l._LDAPUser._mirror_groups = mirror
        l.populate_user.connect(person, dispatch_uid='chart')
        return LDAPBackend()


def person(sender, user, ldap_user, **_):
    refuse = ldap_user.AuthenticationFailed
    if user.pk and user.has_usable_password():
        lib.say(f'sign-in refused: {user} has a password in NetBox, so this is not the person of the directory')
        raise refuse('local account')
    groups = set(ldap_user.group_names or []) if A['groupBase'] else set()
    if not allowed(groups):
        lib.say('sign-in refused: not a member of auth.ldap.allowedGroups')
        raise refuse('not in allowedGroups')
    if A['adminGroups']:
        user.is_superuser = bool(groups & set(A['adminGroups']))
