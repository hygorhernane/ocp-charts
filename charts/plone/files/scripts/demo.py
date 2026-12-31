"""The example portal (demo.enabled): pages, news, events, pictures, PDF files and two accounts, made once in a new site.
The texts are in /config/demo.json. Everything is in one transaction with a mark on the site: it is there completely or not at all."""
import datetime
import io
import json
import os
import random
import uuid
import zoneinfo

MARK = 'ocp-charts.demo'


def block(kind, **more):
    return {'@type': kind, **more}


def slate(line):
    kind, line = ('h2', line[3:]) if line.startswith('## ') else ('ul', line[2:]) if line.startswith('- ') else ('p', line)
    words = [{'text': line}]
    return block('slate', plaintext=line, value=[{'type': kind, 'children': [{'type': 'li', 'children': words}] if kind == 'ul' else words}])


def text(lines):
    """Lines with a little markup. Neighbouring points become one list."""
    out = []
    for line in lines:
        b = slate(line)
        if out and line.startswith('- ') and out[-1]['value'][0]['type'] == 'ul':
            out[-1]['value'][0]['children'] += b['value'][0]['children']
            out[-1]['plaintext'] += ' ' + b['plaintext']
        else:
            out.append(b)
    return out


def listing(query, sort, reverse=False, limit=10, look='summary', **more):
    ask = [{'i': i, 'o': f'plone.app.querystring.operation.{o}', 'v': v} for i, o, v in query]
    return block('listing', variation=look, querystring={'query': ask, 'sort_on': sort, 'sort_order': 'descending' if reverse else 'ascending',
                                                         'sort_order_boolean': reverse, 'limit': str(limit), 'b_size': str(limit)}, **more)


def kind_is(kind):
    return ('portal_type', 'selection.any', [kind])


NEWS = [kind_is('News Item'), ('review_state', 'selection.any', ['published'])]
EVENTS = [kind_is('Event'), ('end', 'date.afterToday', ''), ('review_state', 'selection.any', ['published'])]


def link(line, to):
    return block('slate', plaintext=line, value=[{'type': 'p', 'children': [{'text': ''}, {'type': 'link', 'data': {'url': to}, 'children': [{'text': line}]}, {'text': ''}]}])


def put(item, blocks):
    ids = [str(uuid.uuid4()) for _ in blocks]
    item.blocks, item.blocks_layout = dict(zip(ids, blocks)), {'items': ids}


def teasers(items):
    ids = [str(uuid.uuid4()) for _ in items]
    cards = [block('teaser', href=[{'@id': f'../resolveuid/{i.UID()}', '@type': i.portal_type, 'title': i.title, 'Description': i.description}],
                   title=i.title, description=i.description, overwrite=False, styles={'align': 'left'}) for i in items]
    return block('gridBlock', blocks=dict(zip(ids, cards)), blocks_layout={'items': ids})


def picture(kind, seed):
    """A flat drawing: sky, hills, a river, and what the picture is about."""
    from PIL import Image, ImageDraw
    w, h, dice = 1600, 900, random.Random(seed)
    img = Image.new('RGB', (w, h))
    d = ImageDraw.Draw(img)
    for y in range(h):
        t = y / h
        d.line([(0, y), (w, y)], fill=(int(178 + 60 * t), int(214 + 28 * t), int(236 + 4 * t)))
    d.ellipse((1180, 110, 1340, 270), fill=(255, 214, 120))

    def hill(base, height, colour, waves):
        import math
        shift = dice.random() * 6
        d.polygon([(0, h)] + [(x, base - height * (0.5 + 0.5 * math.sin(x / w * waves * 6.28 + shift))) for x in range(0, w + 20, 20)] + [(w, h)], fill=colour)

    hill(560, 170, (142, 184, 158), 1.2)
    hill(640, 130, (104, 158, 130), 1.7)

    def house(x, floor, wide, tall, wall, roof):
        d.rectangle((x, floor - tall, x + wide, floor), fill=wall)
        d.polygon([(x - 12, floor - tall), (x + wide / 2, floor - tall - wide * 0.45), (x + wide + 12, floor - tall)], fill=roof)
        for a in range(int(x + 18), int(x + wide - 30), 46):
            for b in range(int(floor - tall + 22), int(floor - 40), 58):
                d.rectangle((a, b, a + 22, b + 30), fill=(250, 240, 205))

    walls, roofs = [(240, 226, 205), (226, 201, 180), (214, 222, 228), (247, 238, 222)], [(178, 84, 66), (150, 70, 62), (96, 110, 130)]
    if kind in ('town', 'street'):
        x = 40
        while x < w - 120:
            wide = dice.randint(96, 170)
            house(x, 690, wide, dice.randint(120, 260), dice.choice(walls), dice.choice(roofs))
            x += wide + dice.randint(16, 60)
    if kind == 'town':
        d.rectangle((760, 330, 840, 690), fill=(236, 220, 196))
        d.polygon([(748, 330), (800, 220), (852, 330)], fill=(96, 110, 130))
        d.ellipse((774, 356, 826, 408), fill=(255, 255, 255), outline=(96, 110, 130), width=5)
        d.line([(800, 382), (800, 364)], fill=(60, 70, 90), width=4)
        d.line([(800, 382), (814, 388)], fill=(60, 70, 90), width=4)
        d.polygon([(0, 730), (w, 700), (w, 820), (0, 850)], fill=(104, 160, 200))
        d.polygon([(0, 850), (w, 820), (w, h), (0, h)], fill=(120, 170, 120))
    elif kind == 'street':
        d.rectangle((0, 690, w, h), fill=(110, 116, 124))
        for x in range(20, w, 180):
            d.rectangle((x, 788, x + 100, 800), fill=(240, 240, 236))
        for x in (380, 620):
            d.polygon([(x, 760), (x + 40, 640), (x + 80, 760)], fill=(236, 122, 52))
            d.polygon([(x + 17, 710), (x + 27, 680), (x + 53, 680), (x + 63, 710)], fill=(255, 255, 255))
    elif kind == 'library':
        d.rectangle((0, 700, w, h), fill=(150, 112, 84))
        d.rectangle((220, 200, 1380, 700), fill=(120, 84, 60))
        for shelf in range(3):
            floor = 350 + shelf * 160
            d.rectangle((240, floor - 130, 1360, floor), fill=(84, 58, 42))
            x = 250
            while x < 1330:
                wide, tall = dice.randint(16, 38), dice.randint(76, 122)
                d.rectangle((x, floor - tall, x + wide, floor), fill=dice.choice([(178, 84, 66), (72, 118, 150), (226, 178, 84), (104, 142, 104), (214, 206, 190), (120, 90, 140)]))
                x += wide + dice.choice([2, 2, 3, 26])
    elif kind == 'health':
        house(480, 700, 640, 330, (246, 246, 242), (72, 118, 150))
        d.rounded_rectangle((720, 420, 880, 580), 24, fill=(255, 255, 255))
        d.rectangle((780, 440, 820, 560), fill=(52, 148, 110))
        d.rectangle((740, 480, 860, 520), fill=(52, 148, 110))
        d.rectangle((0, 700, w, h), fill=(126, 178, 126))
        for x in (200, 330, 1240, 1400):
            d.rectangle((x - 9, 590, x + 9, 710), fill=(110, 80, 60))
            d.ellipse((x - 70, 440, x + 70, 620), fill=(70, 130, 92))
    out = io.BytesIO()
    img.save(out, 'JPEG', quality=86)
    return out.getvalue()


def pdf(lines):
    """One page of plain text, written by hand: no library for this is in the image."""
    def words(s):
        return s.replace('\\', '\\\\').replace('(', '\\(').replace(')', '\\)').encode('cp1252', 'replace')
    draw, y = [], 770
    for line in lines:
        font, size, line = (b'F2', 20, line[2:]) if line.startswith('# ') else (b'F2', 13, line[3:]) if line.startswith('## ') else (b'F3' if ' ...' in line else b'F1', 11, line)
        draw.append(b'BT /%s %d Tf 60 %d Td (%s) Tj ET' % (font, size, y, words(line)))
        y -= size + 9
    page = b'\n'.join(draw)
    objs = [b'<< /Type /Catalog /Pages 2 0 R >>', b'<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
            b'<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] /Contents 4 0 R /Resources << /Font << /F1 5 0 R /F2 6 0 R /F3 7 0 R >> >> >>',
            b'<< /Length %d >>\nstream\n%s\nendstream' % (len(page), page)]
    objs += [b'<< /Type /Font /Subtype /Type1 /BaseFont /%s /Encoding /WinAnsiEncoding >>' % f for f in (b'Helvetica', b'Helvetica-Bold', b'Courier')]
    out, at = b'%PDF-1.4\n', []
    for i, o in enumerate(objs, 1):
        at.append(len(out))
        out += b'%d 0 obj\n%s\nendobj\n' % (i, o)
    end = len(out)
    return out + b'xref\n0 %d\n0000000000 65535 f \n' % (len(objs) + 1) + b''.join(b'%010d 00000 n \n' % x for x in at) + b'trailer << /Size %d /Root 1 0 R >>\nstartxref\n%d\n%%%%EOF\n' % (len(objs) + 1, end)


def made(site):
    from zope.annotation.interfaces import IAnnotations
    return MARK in IAnnotations(site)


def fill(site, zone, mail):
    """Not committed here."""
    from DateTime import DateTime
    from plone import api
    from plone.namedfile.file import NamedBlobFile, NamedBlobImage
    from z3c.relationfield import RelationValue
    from z3c.relationfield.event import updateRelations
    from zope.annotation.interfaces import IAnnotations
    from zope.component import getUtility
    from zope.intid.interfaces import IIntIds

    with open('/config/demo.json', encoding='utf-8') as f:
        t = json.load(f)
    now, tz = datetime.datetime.now(datetime.timezone.utc), zoneinfo.ZoneInfo(zone)

    for who, roles in (('editor', ['Member', 'Contributor', 'Editor']), ('reader', ['Member', 'Reader'])):
        site.portal_registration.addMember(who, os.environ[f'{who.upper()}_PASSWORD'], roles, properties={'username': who, 'email': f'{who}@example.com', 'fullname': t['people'][who]})

    def add(where, kind, what, blocks=(), publish=True, days=0, **more):
        if what.get('image'):
            more['preview_image_link'] = RelationValue(getUtility(IIntIds).getId(pictures[what['image']]))
        item = api.content.create(container=where, type=kind, id=what['id'], title=what['title'], description=what.get('description', ''), **more)
        updateRelations(item, None)
        if blocks:
            put(item, blocks)
        if publish:
            if api.content.get_state(item, None) not in (None, 'published'):
                api.content.transition(item, to_state='published')
            item.setEffectiveDate(DateTime((now - datetime.timedelta(days=days)).isoformat()))
        item.reindexObject()
        return item

    def show(kind):
        return block('image', url=f'../resolveuid/{pictures[kind].UID()}', alt=pictures[kind].title, align='center', size='l')

    def page(what, picture=True):
        return [block('title'), block('description'), *([show(what['image'])] if picture and what.get('image') else []), *text(what.get('text', []))]

    pictures, p, top = {}, t['pictures'], {}
    folder = add(site, 'Document', p, [block('title'), block('description'), listing([('path', 'string.relativePath', '.::1')], 'getObjPositionInParent', look='imageGallery')], exclude_from_nav=True)
    for kind, title in p['drawings'].items():
        pictures[kind] = add(folder, 'Image', {'id': kind, 'title': title}, image=NamedBlobImage(data=picture(kind, kind), contentType='image/jpeg', filename=f'{kind}.jpg'))

    for p in t['pages']:
        blocks = page(p)
        if p.get('listing') == 'News Item':
            blocks.append(listing(NEWS, 'effective', True))
        elif p.get('listing') == 'Event':
            blocks.append(listing(EVENTS, 'start'))
        elif p.get('children'):
            blocks.append(listing([('path', 'string.relativePath', '.::1')], 'getObjPositionInParent'))
        if p.get('contact') and mail:
            blocks.append(link(p['contact'], '/contact-form'))
        top[p['id']] = add(site, 'Document', p, blocks, publish=not p.get('private'))
    news, events, services, _, documents = list(top.values())[:5]

    cards = [add(services, 'Document', s, page(s, False)) for s in t['services']]
    for n in t['news']:
        add(news, 'News Item', n, page(n), days=n['days'])
    with api.env.adopt_user('editor'):   # so that it belongs to the editor
        api.content.transition(add(news, 'News Item', t['waiting'], page(t['waiting']), publish=False), 'submit')
    for e in t['events']:
        begin = (now.astimezone(tz) + datetime.timedelta(days=e['in'])).replace(hour=e['hour'], minute=0, second=0, microsecond=0)
        add(events, 'Event', e, page(e, False), start=begin, end=begin + datetime.timedelta(hours=e['hours']), location=e['place'])
    for f in t['documents']:
        add(documents, 'File', f, file=NamedBlobFile(data=pdf(f['lines']), contentType='application/pdf', filename=f['file']))

    front = t['front']
    if not site.description:
        site.description = front['description']
    put(site, [block('title'), slate(front['lead']), slate('## ' + front['services']), teasers(cards),
               slate('## ' + front['news']), listing(NEWS, 'effective', True, 3), slate('## ' + front['events']), listing(EVENTS, 'start', False, 3),
               slate('## ' + front['editing']), *text(front['help'])])
    site.reindexObject()
    IAnnotations(site)[MARK] = 1
