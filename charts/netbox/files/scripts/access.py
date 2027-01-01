"""The rights of the groups that auth.*.readGroups and auth.*.editGroups name. Both are ordinary permissions of NetBox, set again after every change of the
values. Everything else is up to the administrators in NetBox."""
import chart_lib as lib
from django.contrib.contenttypes.models import ContentType
from django.db import transaction
from users.models import Group, ObjectPermission

APPS = ('circuits', 'dcim', 'ipam', 'tenancy', 'virtualization', 'vpn', 'wireless')
# From NetBox's own tools only what belongs to the inventory. Not here: webhooks, event rules, scripts, templates, data sources, accounts and tokens, because
# they run code, reach other servers or hold secrets.
BESIDES = {'extras': ('tag', 'taggeditem', 'journalentry', 'imageattachment', 'configcontext')}
LOOK = {'extras': ('customfield', 'customfieldchoiceset', 'customlink', 'savedfilter', 'tableconfig'), 'core': ('objectchange',)}
READ, EDIT = 'chart: read the inventory', 'chart: edit the inventory'


def types(*more):
    want = [t for t in ContentType.objects.filter(app_label__in=APPS) if t.model_class()]
    for wish in more:
        for app, models in wish.items():
            want += [t for t in ContentType.objects.filter(app_label=app, model__in=models) if t.model_class()]
    return want


@transaction.atomic
def apply():
    a = lib.settings()['auth']
    for name, groups, actions, what in ((READ, a['readGroups'], ['view'], (BESIDES, LOOK)), (EDIT, a['editGroups'], ['view', 'add', 'change', 'delete'], (BESIDES,))):
        p = ObjectPermission.objects.filter(name=name).first()
        if not groups:
            if p:
                p.delete()
            continue
        p = p or ObjectPermission(name=name)
        p.description, p.enabled, p.actions, p.constraints = 'Kept by the Helm chart: change the values instead', True, actions, None
        p.save()
        p.object_types.set(types(*what))
        p.groups.set([Group.objects.get_or_create(name=g)[0] for g in groups])
        lib.say(f'{name[7:]}: {", ".join(groups)}')
    if a['editGroups']:      # who edits also sees the history and the custom fields
        r = ObjectPermission.objects.filter(name=READ).first() or ObjectPermission.objects.create(name=READ, actions=['view'], description='Kept by the Helm chart: change the values instead')
        r.object_types.set(types(BESIDES, LOOK))
        r.groups.add(*Group.objects.filter(name__in=a['editGroups']))
