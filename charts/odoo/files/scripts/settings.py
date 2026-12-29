"""After an install: the admin, language and country. Every time: address, system parameters and mail server."""
import os
import sys

from lib import INSTALLING, environment, site

s = site()
with environment() as env:
    if os.path.exists(INSTALLING):
        password = os.environ['ADMIN_PASSWORD']
        if not password:
            sys.exit('the admin password is empty')
        lang = s['language']
        env['ir.default'].set('res.partner', 'lang', lang)
        env.company.partner_id.lang = lang
        if s['country']:
            country = env['res.country'].search([('code', '=', s['country'])])
            if not country:
                sys.exit(f"odoo.country: no country with the code {s['country']}")
            env.company.write({'country_id': country.id, 'currency_id': country.currency_id.id})
            country.currency_id.active = True
        env.ref('base.user_admin').write({'login': s['adminUser'], 'password': password, 'lang': lang, 'tz': s['timezone']})
        print('admin user secured')

    ICP = env['ir.config_parameter'].sudo()
    # report.url: wkhtmltopdf gets styles and pictures from this pod, not through the public address.
    values = {'web.base.url': s['url'], 'web.base.url.freeze': True, 'report.url': 'http://127.0.0.1:8069', **s['parameters']}
    for key, value in values.items():
        old = ICP.search([('key', '=', key)])
        if not old or old.value != str(value):
            {bool: ICP.set_bool, int: ICP.set_int, float: ICP.set_float}.get(type(value), ICP.set_str)(key, value)
            print('set', key)

    Server = env['ir.mail_server'].with_context(active_test=False)
    name = 'Helm chart'
    mine = Server.search([('name', '=', name)])
    if m := s['smtp']:
        new = {'name': name, 'smtp_host': m['host'], 'smtp_port': m['port'], 'smtp_encryption': m['security'] + ('_strict' if m['verify'] and m['security'] != 'none' else ''), 'active': True, 'sequence': 1,
               'smtp_authentication': 'login', 'smtp_user': m['username'] or False, 'smtp_pass': os.environ.get('SMTP_PASSWORD') or False,
               'from_filter': m['from'] or False}
        mine.write(new) if mine else Server.create(new)
        print('mail server set')
    elif mine:
        mine.active = False
        print('mail server switched off')
