"""Prints what the setup Job has to do, as JSON: modules to update, to install, and what stops it."""
import json

from lib import environment, site
from odoo.modules import Manifest
from odoo.tools import parse_version

s = site()
with environment() as env:
    Module = env['ir.module.module']
    Module.update_list()
    installed = Module.search([('state', 'in', ('installed', 'to upgrade'))])
    disk = {m.name: Manifest.for_addon(m.name, display_warning=False) and m.installed_version for m in installed}   # Odoo's names: installed_version is the one on disk
    known = {m.name: m for m in Module.search([('name', 'in', s['modules'])])}
    v = parse_version
    print(json.dumps({
        'gone': sorted(m.name for m in installed if not disk[m.name]),
        'newer': sorted(m.name for m in installed if disk[m.name] and m.latest_version and v(m.latest_version) > v(disk[m.name])),
        'update': sorted(m.name for m in installed if disk[m.name] and (m.state == 'to upgrade' or v(disk[m.name]) > v(m.latest_version or '0'))),
        'install': sorted(n for n in s['modules'] if n in known and known[n].state in ('uninstalled', 'to install')),
        'unknown': sorted(n for n in s['modules'] if n not in known or known[n].state == 'uninstallable'),
    }))
