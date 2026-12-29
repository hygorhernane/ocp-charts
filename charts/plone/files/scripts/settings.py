"""Add-ons, registry records and mail of the values. Writes only what is different."""
import os

from chart_lib import say


class Wrong(Exception):
    pass


def fitting(field, value):
    """The value in the form that the record wants."""
    from zope.schema import interfaces as i
    if value is None:
        return None
    if isinstance(value, (list, tuple)):
        kind = tuple if i.ITuple.providedBy(field) else set if i.ISet.providedBy(field) else frozenset if i.IFrozenSet.providedBy(field) else list
        return kind(fitting(field.value_type, v) if getattr(field, 'value_type', None) else v for v in value)
    if i.IBool.providedBy(field) and isinstance(value, str):
        return value.lower() == 'true'
    if i.IInt.providedBy(field) and not isinstance(value, bool):
        return int(value)
    if i.IFloat.providedBy(field) and not isinstance(value, bool):
        return float(value)
    if i.IBytes.providedBy(field):
        return str(value).encode()
    if i.IText.providedBy(field) or i.INativeString.providedBy(field):
        return str(value)
    return value


def apply(site, want):
    from plone.registry.interfaces import IRegistry
    from Products.CMFPlone.utils import get_installer
    from zope.component import getUtility
    from zope.globalrequest import getRequest
    from zope.schema.interfaces import ValidationError

    installer = get_installer(site, getRequest())
    for name in want['addons']:
        if installer.is_product_installed(name):
            continue
        if not installer.is_product_installable(name) or not installer.install_product(name):
            raise Wrong(f'the add-on {name} cannot be installed: it is not in the image')
        say('add-on installed:', name)

    registry = getUtility(IRegistry, context=site)
    records = {'volto.frontend_domain': os.environ['CHART_URL'], **want['settings']}   # the address in mails, for example to set a new password
    mail = want['smtp']
    if mail:
        records |= {'plone.smtp_host': mail['host'], 'plone.smtp_port': mail['port'], 'plone.smtp_userid': mail['username'] or None,
                    'plone.smtp_pass': os.environ.get('SMTP_PASSWORD') or None, 'plone.email_from_address': mail['fromAddress'], 'plone.email_from_name': mail['fromName']}
        host = site.MailHost
        for key, on in (('force_tls', mail['security'] == 'starttls'), ('implicit_tls', mail['security'] == 'ssl')):
            if bool(getattr(host, key, False)) != on:
                setattr(host, key, on)
    for name, value in records.items():
        if name not in registry.records:
            raise Wrong(f'Plone has no setting called {name}')
        try:
            value = fitting(registry.records[name].field, value)
            if registry[name] != value:
                registry[name] = value
                say('setting', name)
        except (ValidationError, ValueError, TypeError) as error:
            raise Wrong(f'the value of {name} does not fit: {type(error).__name__}') from error
