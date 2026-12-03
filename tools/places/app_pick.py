#!/usr/bin/env python3
"""Picks the places of a city's areas that go into the Foodidu app (the step before app_import.py).

    DASHBOARD_API_TOKEN=... python3 tools/places/app_pick.py --raw .places-raw --hub cairo --per-area 10 \
        --dashboard ~/Documents/GitHub/foodidu-mobile-dashbaord [--skip zamalek] [--env prod]

The released app shows at most 500 places (one cached read of all active places),
so a whole city cannot go in: this takes the top of each area's lists, by default
8 restaurants, 1 cafe and 1 dessert shop.

For every area it writes <raw>/app-import/<area>-candidates.json, the file
app_import.py reads. An entry is one of:
  new     a place to create
  branch  a branch of a place this or an earlier import created: it becomes one
          more address on that place's card instead of a second card
A place is left out when it has no opening hours, is closed, is already in the
app, or carries the name of a place in the app without proof that it is the same
business (same website, same social page or same phone). Places the dashboard's
owner made by hand are never changed: their brand is skipped.

What the rules cannot see goes into <raw>/app-import/<hub>-review.json, written
by hand after reading the first run's output:
  {"same_brand": [["primospizza"]],                  brand keys (--keys prints them) that are one business:
                                                     its other listings become branches without further proof
   "alike": [["etoile", "etoilepatisserie"]],        spellings of one name: one brand key, proof still needed
   "area": {"<place id>": "zamalek"},                the area a place is really in, when the nearest
                                                     area centre is not the one its address names
   "drop": ["<place id>"]}                           places to leave out
"""
import argparse
import csv
import json
import os
import pathlib
import re
import sys
import urllib.parse

csv.field_size_limit(10**9)
HERE = pathlib.Path(__file__).resolve().parent
ROOT = HERE.parent.parent
sys.path.insert(0, str(HERE))
from build_data import brand_key  # noqa: E402

QUOTA = [('restaurants', 'restaurant', 0.8), ('cafes', 'cafe', 0.1), ('desserts', 'dessert', 0.1)]
SHARED_HOSTS = ('facebook.com', 'instagram.com', 'tiktok.com', 'linktr.ee', 'elmenus.com', 'talabat.com', 'wa.me', 'whatsapp.com',
                'google.com', 'goo.gl', 'bit.ly', 'menu.', 'qr', 'otlob', 'foodics', 'linkin.bio', 'beacons.ai', 'taplink')


def host_of(url):
    url = (url or '').strip()
    if not url:
        return ''
    if '//' not in url:
        url = 'http://' + url
    return urllib.parse.urlsplit(url).netloc.lower().removeprefix('www.')


def page_of(url):
    """A social page as host/path, so two links to one page compare equal."""
    u = urllib.parse.urlsplit((url or '').strip() if '//' in (url or '') else 'http://' + (url or '').strip())
    host = u.netloc.lower().removeprefix('www.').removeprefix('m.')
    if not any(s in host for s in ('facebook.com', 'instagram.com', 'tiktok.com', 'linktr.ee', 'onelink.to', 'linkin.bio', 'beacons.ai')):
        return ''
    path = u.path.strip('/').lower()
    return f'{host}/{path}' if path and path not in ('profile.php', 'people') and not path.startswith('share/') else ''


def digits(phone):
    d = re.sub(r'\D', '', phone or '')
    if d.startswith('20') and len(d) > 10:
        d = d[2:]
    return d.lstrip('0')


def same_business(a, b):
    """Proof that two listings with one name are one business: a shared site, social page or phone."""
    ha, hb = host_of(a['site']), host_of(b['site'])
    if ha and ha == hb and not any(s in ha for s in SHARED_HOSTS):
        return True
    pa = {page_of(x) for x in a['pages']} - {''}
    if pa & ({page_of(x) for x in b['pages']} - {''}):
        return True
    da, db = digits(a['phone']), digits(b['phone'])
    return bool(da) and da == db


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--raw', required=True)
    ap.add_argument('--hub', required=True)
    ap.add_argument('--per-area', type=int, default=10)
    ap.add_argument('--skip', default='', help='areas already done, comma separated')
    ap.add_argument('--keys', action='store_true', help='print every picked place with its brand key')
    ap.add_argument('--dashboard', required=True)
    ap.add_argument('--api', default='http://localhost:3100')
    ap.add_argument('--env', default='prod')
    a = ap.parse_args()
    token = os.environ.get('DASHBOARD_API_TOKEN', '')
    if not token:
        raise SystemExit('DASHBOARD_API_TOKEN is not set (it is in the dashboard .env)')
    sys.path.insert(0, str(pathlib.Path(a.dashboard).expanduser() / 'scripts' / 'google-maps'))
    from import_places import api, norm_name

    raw = pathlib.Path(a.raw)
    work = raw / 'app-import'
    work.mkdir(exist_ok=True)
    data = json.loads((ROOT / 'data' / 'places.json').read_text(encoding='utf-8'))
    areas = [x for x in data['areas'] if x['hub'] == a.hub and x['slug'] not in a.skip.split(',')]
    area_names = sorted({n for x in data['areas'] for n in re.split(r'\s*&\s*', x['en'])} | {x['city_en'] for x in data['areas']},
                        key=len, reverse=True)

    rows = {}
    for f in sorted((raw / 'csv').glob('*.csv')):
        with open(f, newline='', encoding='utf-8') as fh:
            for r in csv.DictReader(fh):
                pid = (r.get('place_id') or '').strip()
                if pid and (pid not in rows or f.stem == data['places'].get(pid, {}).get('a')):
                    rows[pid] = r

    review_file = work / f'{a.hub}-review.json'
    review = json.loads(review_file.read_text(encoding='utf-8')) if review_file.exists() else {}
    alias = {k: group[0] for group in review.get('same_brand', []) + review.get('alike', []) for k in group}   # -> the group's first key
    confirmed = {group[0] for group in review.get('same_brand', [])}
    moved, dropped = review.get('area', {}), set(review.get('drop', []))
    slugs = {x['slug'] for x in data['areas']}
    if set(moved.values()) - slugs:
        raise SystemExit(f'{review_file}: unknown areas {set(moved.values()) - slugs}')

    def brand(name):
        k = brand_key(name, area_names)
        return alias.get(k, k)

    def card(name, site, pages, phone, pid, area):
        return {'pid': pid, 'name': name, 'site': site, 'pages': [site] + pages, 'phone': phone, 'area': area}

    # What the app has: places an import made (their cards may get branches) and the owner's own (never touched).
    app, offset = [], 0
    while True:
        page = api(a.api, token, a.env, 'GET', f'/places?limit=500&offset={offset}')
        app += page['items']
        offset += 500
        if offset >= page.get('total', 0):
            break
    done_before = [c for f in work.glob('*-created.json') for c in json.loads(f.read_text(encoding='utf-8'))]
    imported = {c['id'] for c in done_before if 'id' in c}
    taken_gids = {p['google_place_id'] for p in app if p.get('google_place_id')} | {c['google_place_id'] for c in done_before}
    owner_names, owner_brands, owners, mains = set(), set(), [], {}
    for p in app:
        links, locs = p.get('social_links') or {}, p.get('locations') or [{}]
        c = card(p.get('place_name', ''), links.get('website', ''), [links.get(k, '') for k in ('facebook', 'instagram', 'tiktok')],
                 locs[0].get('phone', ''), p.get('google_place_id'), 'app')
        if p['id'] in imported:
            mains[brand(c['name'])] = c   # brand -> the card that takes its branches
        else:
            owner_names.add(norm_name(c['name']))
            owner_brands.add(brand(c['name']))
            owners.append(c)
    owner_names.discard('')

    def main_of(b, me):
        """The card a place is a branch of, or None; raises LookupError for a name without proof."""
        if b in mains and (b in confirmed or same_business(mains[b], me)):
            return mains[b]
        # "Chicken Balalm Zayed" is a branch of "Chicken Balalm" when they also share a site, page or phone.
        for k, m in mains.items():
            if k != b and min(len(k), len(b)) >= 5 and (k.startswith(b) or b.startswith(k)) and same_business(m, me):
                return m
        if b in mains:
            raise LookupError(mains[b])
        return None

    total_new = total_branch = 0
    left_out, listing = [], []
    for area in areas:
        entries, seen = [], set()
        want = {kind: max(1, round(a.per_area * share)) for _, kind, share in QUOTA}
        want['restaurant'] = a.per_area - sum(v for k, v in want.items() if k != 'restaurant' and area['lists'].get({'cafe': 'cafes', 'dessert': 'desserts'}[k]))
        for list_name, kind, _ in QUOTA:
            got = 0
            for ref in area['lists'].get(list_name, []):
                if got >= want[kind]:
                    break
                p = data['places'][ref]
                pid, row = p['pid'], rows.get(p['pid'])
                if pid in seen:
                    continue
                seen.add(pid)
                out = lambda why: left_out.append((area['slug'], p['n'], why))   # noqa: E731
                if pid in dropped:
                    out('left out by hand')
                    continue
                if row is None:
                    out('not in the raw files')
                    continue
                if not p.get('he') or 'closed' in (row.get('status') or '').lower():
                    out('no opening hours or closed')
                    continue
                b, key = brand(p['n']), norm_name(p['n'])
                site = (row.get('website') or '').strip()
                me = card(p['n'], site, [], row.get('phone', ''), pid, area['slug'])
                if (pid in taken_gids or b in owner_brands or any(key == t or key.startswith(t + ' ') for t in owner_names)
                        or any(same_business(o, me) for o in owners)):
                    out('already in the app')
                    continue
                entry = {'pid': pid, 'name': p['n'], 'kind': kind, 'web_cats': p['c'], 'rating': p['r'], 'reviews': p['v'],
                         'area': moved.get(pid, area['slug']), 'row': row}
                try:
                    main = main_of(b, me)
                except LookupError as e:
                    m = e.args[0]
                    out(f"same name as {m['name']} ({m['area']}), no proof it is one business")
                    continue
                if main is None:
                    mains[b] = me
                    entry['action'] = 'new'
                    total_new += 1
                else:
                    entry.update(action='branch', branch_of=main['pid'], branch_of_name=main['name'])
                    total_branch += 1
                entries.append(entry)
                listing.append((area['slug'], entry['action'], brand_key(p['n'], area_names), p['n'], site, row.get('phone', '')))
                got += 1
        (work / f"{area['slug']}-candidates.json").write_text(json.dumps(entries, ensure_ascii=False, indent=1), encoding='utf-8')
        print(f"{area['slug']:18s} {sum(e['action'] == 'new' for e in entries):2d} new, {sum(e['action'] == 'branch' for e in entries)} branches")
    (work / f'{a.hub}-left-out.json').write_text(json.dumps(left_out, ensure_ascii=False, indent=1), encoding='utf-8')
    if a.keys:
        for slug, action, k, name, site, phone in sorted(listing, key=lambda x: x[2]):
            print(f'{k[:28]:28s} {action:6s} {slug[:16]:16s} {name[:44]:44s} {site[:44]:44s} {phone}')
    print(f'{len(areas)} areas: {total_new} places to create, {total_branch} branches to add, {len(left_out)} left out '
          f'({work}/{a.hub}-left-out.json). The app has {len(app)} places now; it shows 500 at most.')


if __name__ == '__main__':
    main()
