"""A small made-up network for a first look: a library with three houses. Written for this chart; only in a new installation, in one step."""
import datetime
import logging
import uuid

import chart_lib as lib
from circuits.models import Circuit, CircuitTermination, CircuitType, Provider
from dcim.models import (
    Cable, Device, DeviceRole, DeviceType, FrontPortTemplate, Interface, InterfaceTemplate, Location, MACAddress, Manufacturer, Platform, PortTemplateMapping, PowerFeed,
    PowerOutletTemplate, PowerPanel, PowerPort, PowerPortTemplate, Rack, RackRole, RearPortTemplate, Region, Site,
)
from django.contrib.contenttypes.models import ContentType
from django.db import transaction
from extras.models import ConfigContext, ConfigTemplate, CustomField, JournalEntry, Tag
from ipam.models import ASN, RIR, VLAN, VRF, Aggregate, IPAddress, IPRange, Prefix, Role, VLANGroup
from netbox.context_managers import event_tracking
from tenancy.models import Contact, ContactAssignment, ContactGroup, ContactRole, Tenant
from users.models import Group, ObjectPermission, User
from utilities.request import NetBoxFakeRequest
from virtualization.models import Cluster, ClusterType, VirtualDisk, VirtualMachine, VMInterface
from vpn.models import Tunnel, TunnelTermination
from wireless.models import WirelessLAN, WirelessLANGroup

TEMPLATE = '''hostname {{ device.name }}
{% for vlan in vlans %}vlan {{ vlan.vid }}
 name {{ vlan.name }}
{% endfor %}{% for i in device.interfaces.all() if i.enabled and i.description %}interface {{ i.name }}
 description {{ i.description }}
{% endfor %}{% for server in ntp_servers %}ntp server {{ server }}
{% endfor %}'''


def made():
    return Device.objects.filter(tags__slug='example').exists()


def new(model, tags=(), /, **fields):
    o = model(**fields)
    o.full_clean()
    o.save()
    if tags:
        o.tags.set(tags)
    return o


def person():
    """May change the inventory, and nothing else."""
    import access
    u = User.objects.create_user('demo', email='demo@example.com', password=lib.secret('demo/demo-password'), first_name='Demo', last_name='Person')
    p = ObjectPermission.objects.create(name='example: work on the inventory', actions=['view', 'add', 'change', 'delete'], description='For the example person')
    p.object_types.set(access.types(access.BESIDES))
    q = ObjectPermission.objects.create(name='example: look at the rest', actions=['view'], description='For the example person')
    q.object_types.set(access.types(access.LOOK))
    g = Group.objects.create(name='example')
    u.groups.add(g)
    p.groups.add(g)
    q.groups.add(g)
    return u


@transaction.atomic
def fill():
    logging.getLogger('netbox.models.features').setLevel(logging.ERROR)      # "no snapshot taken"
    user = person()
    request = NetBoxFakeRequest({'META': {}, 'POST': {}, 'GET': {}, 'FILES': {}, 'user': user, 'path': '', 'id': uuid.uuid4(), 'method': 'POST', 'headers': {}})
    with event_tracking(request):
        network()
    lib.say(f'the example network is made: {Device.objects.count()} devices, {Cable.objects.count()} cables, {IPAddress.objects.count()} addresses')


def network():
    example = new(Tag, name='Example', slug='example', color='2196f3', description='Made by demo.enabled')
    critical = new(Tag, name='Critical', slug='critical', color='f44336', description='People notice at once when it is away')
    T = [example]
    support = CustomField(name='support_until', label='Support until', type='date', description='End of the maker\'s support')
    support.save()
    support.object_types.set([ContentType.objects.get_for_model(Device)])

    # Who and where
    it, readers = (new(Tenant, T, name=n, slug=s, description=d) for n, s, d in (('IT', 'it', 'Runs the network'), ('Reading rooms', 'reading-rooms', 'Computers for visitors')))
    land = new(Region, name='Example County', slug='example-county')
    where = {'Harbour': ('active', 'The main house, with the server room', '1 Harbour Street'), 'Hillside': ('active', 'Branch', '12 Hill Road'), 'Riverbank': ('planned', 'Opens next year', '3 River Lane')}
    rir_private, rir_example = new(RIR, name='Private use (RFC 1918)', slug='private', is_private=True), new(RIR, name='Documentation (RFC 5737)', slug='documentation')
    asn = new(ASN, T, asn=64500, rir=rir_example, tenant=it, description='From the range for examples')
    sites = {}
    for n, (status, about, street) in where.items():
        sites[n] = new(Site, T, name=n, slug=n.lower(), status=status, region=land, tenant=it, description=about, physical_address=street, time_zone='UTC')
    sites['Harbour'].asns.add(asn)
    room = new(Location, T, name='Server room', slug='server-room', site=sites['Harbour'], status='active')
    team = new(Contact, T, name='Network team', email='network@example.com', phone='+1 555 0100')
    team.groups.set([new(ContactGroup, name='IT', slug='it')])
    duty = new(ContactRole, name='On duty', slug='on-duty')
    for s in sites.values():
        new(ContactAssignment, object_type=ContentType.objects.get_for_model(Site), object_id=s.pk, contact=team, role=duty, priority='primary')
    roles = {n: new(RackRole, name=n, slug=n.lower(), color=c) for n, c in (('Network', '4caf50'), ('Servers', '3f51b5'))}
    racks = {
        'HAR-1': new(Rack, T, name='HAR-1', site=sites['Harbour'], location=room, role=roles['Network'], status='active', u_height=42, tenant=it, serial='EX-R-0001'),
        'HAR-2': new(Rack, T, name='HAR-2', site=sites['Harbour'], location=room, role=roles['Servers'], status='active', u_height=42, tenant=it, serial='EX-R-0002'),
        'HIL-1': new(Rack, T, name='HIL-1', site=sites['Hillside'], role=roles['Network'], status='active', u_height=12, form_factor='wall-cabinet', tenant=it),
        'RIV-1': new(Rack, T, name='RIV-1', site=sites['Riverbank'], role=roles['Network'], status='planned', u_height=12, form_factor='wall-cabinet', tenant=it),
    }

    # Kinds of devices
    maker = {n: new(Manufacturer, name=f'Example {n}', slug=f'example-{n.lower()}', description='Does not exist') for n in ('Networks', 'Computers', 'Power')}
    system = new(Platform, name='Example OS', slug='example-os', manufacturer=maker['Networks'])
    linux = new(Platform, name='Linux', slug='linux')

    def kind(who, model, height, ports=(), power=('PSU1',), depth=True, outlets=0, watts=100):
        t = new(DeviceType, T, manufacturer=maker[who], model=model, slug=model.lower().replace(' ', '-'), part_number='EX-' + model.replace(' ', '-').upper(), u_height=height, is_full_depth=depth)
        for name, form, n, management in ports:
            for i in range(1, n + 1):
                new(InterfaceTemplate, device_type=t, name=name % i if '%' in name else name, type=form, mgmt_only=management)
        sockets = [new(PowerPortTemplate, device_type=t, name=p, type='iec-60320-c14', maximum_draw=watts) for p in power]
        for i in range(1, outlets + 1):
            new(PowerOutletTemplate, device_type=t, name=f'Outlet {i}', type='iec-60320-c13', power_port=sockets[0])
        return t
    core = kind('Networks', 'Core 24', 1, (('Ethernet%d', '10gbase-x-sfpp', 24, False), ('Management', '1000base-t', 1, True)), ('PSU1', 'PSU2'), watts=180)
    access = kind('Networks', 'Access 24', 1, (('Ethernet%d', '1000base-t', 24, False), ('Uplink%d', '10gbase-x-sfpp', 2, False), ('Management', '1000base-t', 1, True)), depth=False, watts=90)
    wall = kind('Networks', 'Guard 8', 1, (('Port%d', '10gbase-x-sfpp', 8, False), ('Management', '1000base-t', 1, True)), ('PSU1', 'PSU2'), watts=120)
    radio = kind('Networks', 'Air 2', 0, (('LAN', '1000base-t', 1, False), ('Radio%d', 'ieee802.11ax', 2, False)), ())
    server = kind('Computers', 'Host R1', 1, (('eno%d', '10gbase-x-sfpp', 2, False), ('Remote console', '1000base-t', 1, True)), ('PSU1', 'PSU2'), watts=450)
    store = kind('Computers', 'Store S2', 2, (('eno%d', '10gbase-x-sfpp', 2, False), ('Remote console', '1000base-t', 1, True)), ('PSU1', 'PSU2'), watts=380)
    strip = kind('Power', 'Strip 12', 0, (), ('Input',), outlets=12, watts=3600)
    panel = new(DeviceType, T, manufacturer=maker['Networks'], model='Panel 24', slug='panel-24', u_height=1, is_full_depth=False)
    for i in range(1, 25):
        rear = new(RearPortTemplate, device_type=panel, name=f'Rear {i}', type='110-punch', positions=1)
        front = new(FrontPortTemplate, device_type=panel, name=f'Front {i}', type='8p8c', positions=1)
        new(PortTemplateMapping, device_type=panel, front_port=front, front_port_position=1, rear_port=rear, rear_port_position=1)

    # Networks
    group = new(VLANGroup, T, name='Harbour and Hillside', slug='harbour-hillside')
    vlan, prefixes = {}, {}
    use = {n: new(Role, name=n, slug=n.lower()) for n in ('Management', 'Servers', 'Staff', 'Visitors')}
    guests = new(VRF, T, name='Visitors', rd='64500:40', tenant=readers, description='Kept apart from everything else')
    new(Aggregate, T, prefix='10.0.0.0/8', rir=rir_private)
    new(Aggregate, T, prefix='203.0.113.0/24', rir=rir_example, date_added=datetime.date(2026, 1, 15))
    for vid, n in ((10, 'Management'), (20, 'Servers'), (30, 'Staff'), (40, 'Visitors')):
        vlan[n] = new(VLAN, T, vid=vid, name=n, group=group, role=use[n], status='active', tenant=readers if n == 'Visitors' else it)
    site_type = ContentType.objects.get_for_model(Site)
    for third, s in enumerate(('Harbour', 'Hillside', 'Riverbank')):
        new(Prefix, T, prefix=f'10.{third}.0.0/16', status='container', scope_type=site_type, scope_id=sites[s].pk, description=f'Everything in {s}', tenant=it)
        for n, v in vlan.items():
            if s != 'Harbour' and n == 'Servers':
                continue
            prefixes[s, n] = new(Prefix, T, prefix=f'10.{third}.{v.vid}.0/24', status='reserved' if s == 'Riverbank' else 'active', role=use[n], vlan=v if s != 'Riverbank' else None, tenant=v.tenant,
                                 scope_type=site_type, scope_id=sites[s].pk, vrf=guests if n == 'Visitors' else None)
            if n in ('Staff', 'Visitors') and s != 'Riverbank':
                new(IPRange, T, start_address=f'10.{third}.{v.vid}.100/24', end_address=f'10.{third}.{v.vid}.199/24', status='active', role=use[n], vrf=guests if n == 'Visitors' else None, description='Given out by DHCP')
    new(Prefix, T, prefix='203.0.113.0/28', status='active', description='Public addresses', scope_type=site_type, scope_id=sites['Harbour'].pk, tenant=it)

    # Devices
    config = new(ConfigTemplate, T, name='Switch, first lines', description='See the tab Render Config of a switch', template_code=TEMPLATE)
    kinds = {n: DeviceRole(name=n, slug=n.lower().replace(' ', '-'), color=c, vm_role=vm) for n, c, vm in (
        ('Core switch', '009688', False), ('Access switch', '4caf50', False), ('Firewall', 'f44336', False), ('Access point', '03a9f4', False), ('Server', '3f51b5', True), ('Storage', '673ab7', False),
        ('Patch panel', '9e9e9e', False), ('Power strip', '795548', False))}
    for n, r in kinds.items():
        r.config_template = config if 'switch' in n else None
        r.full_clean()
        r.save()
    count = [0]

    def device(name, t, role, rack, position=None, face='front', status='active', tags=(), **more):
        count[0] += 1
        d = Device(name=name, device_type=t, role=kinds[role], site=rack.site, location=rack.location, rack=rack if position or t is strip else None, position=position, face=face if position else '',
                   status=status, tenant=it, serial=f'EX{count[0]:05d}', platform=system if t in (core, access, wall) else linux if t in (server, store) else None, **more)
        d.custom_field_data = {'support_until': f'{2028 + count[0] % 4}-06-30'}
        d.full_clean()
        d.save()
        d.tags.set([example, *tags])
        return d
    D = {}
    for n, t, role, rack, u, tags in (
            ('har-fw-1', wall, 'Firewall', 'HAR-1', 40, [critical]), ('har-fw-2', wall, 'Firewall', 'HAR-1', 39, []), ('har-core-1', core, 'Core switch', 'HAR-1', 37, [critical]), ('har-core-2', core, 'Core switch', 'HAR-1', 36, [critical]),
            ('har-acc-1', access, 'Access switch', 'HAR-1', 33, []), ('har-acc-2', access, 'Access switch', 'HAR-1', 31, []), ('har-panel-1', panel, 'Patch panel', 'HAR-1', 32, []),
            ('har-host-1', server, 'Server', 'HAR-2', 20, []), ('har-host-2', server, 'Server', 'HAR-2', 21, []), ('har-host-3', server, 'Server', 'HAR-2', 22, []), ('har-store-1', store, 'Storage', 'HAR-2', 10, [critical]),
            ('har-pdu-1', strip, 'Power strip', 'HAR-1', None, []), ('har-pdu-2', strip, 'Power strip', 'HAR-2', None, []),
            ('hil-fw-1', wall, 'Firewall', 'HIL-1', 11, []), ('hil-acc-1', access, 'Access switch', 'HIL-1', 9, []), ('hil-pdu-1', strip, 'Power strip', 'HIL-1', None, []),
            ('har-ap-1', radio, 'Access point', 'HAR-1', None, []), ('har-ap-2', radio, 'Access point', 'HAR-1', None, []), ('hil-ap-1', radio, 'Access point', 'HIL-1', None, []),
            ('riv-fw-1', wall, 'Firewall', 'RIV-1', 11, []), ('riv-acc-1', access, 'Access switch', 'RIV-1', 9, []), ('riv-ap-1', radio, 'Access point', 'RIV-1', None, [])):
        D[n] = device(n, t, role, racks[rack], u, status='planned' if n.startswith('riv') else 'active', tags=tags)
    new(ConfigContext, name='Clock and names', description='For every device of the county', data={'ntp_servers': ['10.0.20.5', '10.0.20.6'], 'dns_servers': ['10.0.20.5'], 'vlans': [{'vid': v.vid, 'name': v.name} for v in vlan.values()]}).regions.add(land)

    # Cables
    def port(d, name):
        return D[d].interfaces.get(name=name)

    def cable(a, b, form='cat6', color='', length=None, text=''):
        c = Cable(a_terminations=[a], b_terminations=[b], type=form, status='planned' if 'riv' in str(getattr(a, 'device', '')) else 'connected', color=color, length=length, length_unit='m' if length else '', tenant=it, label=f'C{Cable.objects.count() + 1:04d}')
        c.full_clean()
        c.save()
        for end, other in ((a, b), (b, a)):
            if isinstance(end, Interface):
                end = Interface.objects.get(pk=end.pk)
                end.description = text or f'to {getattr(other, "device", other)} {getattr(other, "name", "")}'.strip()
                end.save()
        return c
    link = {'form': 'dac-passive', 'color': '111111', 'length': 1}
    for i, (a, x, b, y) in enumerate((
            ('har-core-1', 'Ethernet23', 'har-core-2', 'Ethernet23'), ('har-core-1', 'Ethernet24', 'har-core-2', 'Ethernet24'), ('har-fw-1', 'Port1', 'har-core-1', 'Ethernet1'), ('har-fw-2', 'Port1', 'har-core-2', 'Ethernet1'),
            ('har-fw-1', 'Port8', 'har-fw-2', 'Port8'), ('har-acc-1', 'Uplink1', 'har-core-1', 'Ethernet2'), ('har-acc-1', 'Uplink2', 'har-core-2', 'Ethernet2'), ('har-acc-2', 'Uplink1', 'har-core-1', 'Ethernet3'), ('har-acc-2', 'Uplink2', 'har-core-2', 'Ethernet3'),
            ('hil-fw-1', 'Port1', 'hil-acc-1', 'Uplink1'), ('riv-fw-1', 'Port1', 'riv-acc-1', 'Uplink1'))):
        cable(port(a, x), port(b, y), **link)
    for i, h in enumerate(('har-host-1', 'har-host-2', 'har-host-3', 'har-store-1')):
        for n in (1, 2):
            cable(port(h, f'eno{n}'), port(f'har-core-{n}', f'Ethernet{10 + i}'), 'mmf-om4', '00bcd4', 3)
        cable(port(h, 'Remote console'), port('har-acc-2', f'Ethernet{20 + i}'), color='ff9800', length=3)
    for i, d in enumerate(('har-fw-1', 'har-fw-2', 'har-core-1', 'har-core-2')):
        cable(port(d, 'Management'), port('har-acc-2', f'Ethernet{16 + i}'), color='ff9800', length=2)
    front, rear = D['har-panel-1'].frontports, D['har-panel-1'].rearports
    for i in (1, 2):      # switch, panel, cable in the wall, access point: click "Trace" at the port
        cable(front.get(name=f'Front {i}'), port('har-acc-1', f'Ethernet{i}'), color='4caf50', length=1)
        cable(rear.get(name=f'Rear {i}'), port(f'har-ap-{i}', 'LAN'), length=35)
    cable(port('hil-ap-1', 'LAN'), port('hil-acc-1', 'Ethernet1'), length=20)

    # Power
    supply = {}
    for s, n in (('Harbour', 'Main'), ('Hillside', 'Main')):
        p = new(PowerPanel, T, site=sites[s], location=room if s == 'Harbour' else None, name=n)
        for r in ('HAR-1', 'HAR-2') if s == 'Harbour' else ('HIL-1',):
            supply[r] = new(PowerFeed, T, power_panel=p, rack=racks[r], name=f'Feed {r}', status='active', supply='ac', phase='single-phase', voltage=230, amperage=16)
    for r, strip_name in (('HAR-1', 'har-pdu-1'), ('HAR-2', 'har-pdu-2'), ('HIL-1', 'hil-pdu-1')):
        cable(PowerPort.objects.get(device=D[strip_name], name='Input'), supply[r], 'power', '795548')
        free = iter(D[strip_name].poweroutlets.all())
        for d in Device.objects.filter(rack=racks[r]).exclude(pk=D[strip_name].pk):
            for q in d.powerports.all():
                cable(q, next(free), 'power', '795548', 2)

    # Addresses
    def address(where, ip, main=True, name='', **more):
        a = new(IPAddress, T, address=ip, status='active', assigned_object_type=ContentType.objects.get_for_model(where), assigned_object_id=where.pk, dns_name=name, tenant=it, **more)
        if main:
            owner = getattr(where, 'device', None) or where.virtual_machine
            owner.refresh_from_db()
            owner.primary_ip4 = a
            owner.save()
        return a
    for i, n in enumerate(('har-fw-1', 'har-fw-2', 'har-core-1', 'har-core-2', 'har-acc-1', 'har-acc-2'), 2):
        address(port(n, 'Management'), f'10.0.10.{i}/24', name=f'{n}.example.com')
    for i, n in enumerate(('hil-fw-1', 'hil-acc-1'), 2):
        address(port(n, 'Management'), f'10.1.10.{i}/24', name=f'{n}.example.com')
    for i, n in enumerate(('har-host-1', 'har-host-2', 'har-host-3', 'har-store-1'), 11):
        address(port(n, 'eno1'), f'10.0.20.{i}/24', name=f'{n}.example.com')
        address(port(n, 'Remote console'), f'10.0.10.{i + 20}/24', main=False)
    for n in ('Staff', 'Servers', 'Management'):
        new(IPAddress, T, address=f'10.0.{vlan[n].vid}.1/24', role='vrrp', status='active', description=f'Way out of the network {n}', tenant=it)
    for i, d in enumerate(('har-core-1', 'har-core-2', 'har-host-1', 'har-host-2', 'har-host-3'), 1):
        p = port(d, 'Management' if 'core' in d else 'eno1')
        p.primary_mac_address = new(MACAddress, mac_address=f'02:00:5E:10:00:{i:02X}', assigned_object_type=ContentType.objects.get_for_model(Interface), assigned_object_id=p.pk)
        p.save()
    for d in ('har-acc-1', 'har-acc-2', 'hil-acc-1'):
        for i in range(1, 13):
            p = port(d, f'Ethernet{i}')
            p.mode, p.untagged_vlan = 'access', vlan['Visitors' if i > 8 else 'Staff']
            p.save()

    # Lines to the outside
    telecom = new(Provider, T, name='Example Telecom', slug='example-telecom', description='Does not exist')
    fibre = new(CircuitType, name='Internet', slug='internet', color='00bcd4')
    for cid, s, speed, d, public in (('EX-100001', 'Harbour', 1000000, 'har-fw-1', '203.0.113.2/28'), ('EX-100002', 'Hillside', 200000, 'hil-fw-1', None)):
        c = new(Circuit, T, cid=cid, provider=telecom, type=fibre, status='active', tenant=it, install_date=datetime.date(2026, 2, 1), commit_rate=speed)
        end = new(CircuitTermination, circuit=c, term_side='A', termination_type=site_type, termination_id=sites[s].pk, port_speed=speed)
        cable(port(d, 'Port7'), end, 'smf-os2', 'ffeb3b')
        if public:
            address(port(d, 'Port7'), public, main=False, name='www.example.com')
    tunnel = new(Tunnel, T, name='Harbour - Hillside', status='active', encapsulation='ipsec-tunnel', tenant=it)
    for d in ('har-fw-1', 'hil-fw-1'):
        t = new(Interface, device=D[d], name='tunnel1', type='virtual', description='to the other house')
        new(TunnelTermination, tunnel=tunnel, role='peer', termination_type=ContentType.objects.get_for_model(Interface), termination_id=t.pk)

    # Wireless and virtual machines
    air = new(WirelessLANGroup, name='Library', slug='library')
    for name, n in (('Library-Staff', 'Staff'), ('Library-Visitors', 'Visitors')):
        w = new(WirelessLAN, T, ssid=name, group=air, status='active', vlan=vlan[n], auth_type='wpa-enterprise' if n == 'Staff' else 'open')
        for d in ('har-ap-1', 'har-ap-2', 'hil-ap-1'):
            port(d, 'Radio1' if n == 'Staff' else 'Radio2').wireless_lans.add(w)
    cluster = new(Cluster, T, name='Harbour virtual machines', type=new(ClusterType, name='Virtual machines', slug='virtual-machines'), status='active', scope_type=site_type, scope_id=sites['Harbour'].pk, tenant=it)
    for h in ('har-host-1', 'har-host-2', 'har-host-3'):
        d = D[h]
        d.refresh_from_db()
        d.cluster = cluster
        d.save()
    for i, (n, cpu, memory, disk, about) in enumerate((('names-1', 2, 4096, 40000, 'DNS, DHCP and the clock'), ('catalogue-1', 4, 16384, 200000, 'What can be borrowed'), ('website-1', 2, 8192, 60000, 'The page of the library'), ('mail-1', 4, 8192, 300000, 'Mail'), ('monitor-1', 2, 8192, 120000, 'Watches everything else')), 5):
        vm = new(VirtualMachine, T, name=n, cluster=cluster, role=kinds['Server'], status='active', vcpus=cpu, memory=memory, platform=linux, description=about, tenant=it)
        new(VirtualDisk, virtual_machine=vm, name='disk0', size=disk)
        address(new(VMInterface, virtual_machine=vm, name='eth0', untagged_vlan=vlan['Servers'], mode='access'), f'10.0.20.{i}/24', name=f'{n}.example.com')
    j = JournalEntry(assigned_object=D['har-core-1'], kind='info', comments='New software installed, both power supplies tested.', created_by=User.objects.get(username='demo'))
    j.save()
