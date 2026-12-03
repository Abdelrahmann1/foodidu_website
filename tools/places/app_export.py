#!/usr/bin/env python3
"""Writes tools/places/app_places.json: the places that are in the Foodidu app.

    DASHBOARD_API_TOKEN=... python3 tools/places/app_export.py --raw .places-raw \
        --dashboard ~/Documents/GitHub/foodidu-mobile-dashbaord [--env prod]

build_data.py gives a /best/ place its "Open in the Foodidu app" link from that file, matched by
Google place id. Run it after app_import.py --apply, then build the data and the pages again.

A card holds one Google place id. The branches an import added to a card are in
<raw>/app-import/<area>-created.json: each is listed too, with its card's id.
"""
import argparse
import datetime
import json
import os
import pathlib
import sys

HERE = pathlib.Path(__file__).resolve().parent


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--raw', required=True)
    ap.add_argument('--dashboard', required=True, help="the dashboard repository (its scripts/google-maps has the API helper)")
    ap.add_argument('--api', default='http://localhost:3100')
    ap.add_argument('--env', default='prod')
    a = ap.parse_args()
    token = os.environ.get('DASHBOARD_API_TOKEN', '')
    if not token:
        raise SystemExit('DASHBOARD_API_TOKEN is not set (it is in the dashboard .env)')
    sys.path.insert(0, str(pathlib.Path(a.dashboard).expanduser() / 'scripts' / 'google-maps'))
    from import_places import api

    items, offset = [], 0
    while True:
        page = api(a.api, token, a.env, 'GET', f'/places?limit=500&offset={offset}')
        items += page['items']
        offset += 500
        if offset >= page.get('total', 0):
            break
    cards = {p['id']: p for p in items if p.get('is_active')}
    places = [{'id': p['id'], 'name': p.get('place_name', ''), 'gid': p.get('google_place_id') or ''}
              for p in sorted(cards.values(), key=lambda p: p['id'])]
    listed = {p['gid'] for p in places if p['gid']}
    branches = 0
    for f in sorted((pathlib.Path(a.raw) / 'app-import').glob('*-created.json')):
        for r in json.loads(f.read_text(encoding='utf-8')):
            card, gid = r.get('branch_of'), r.get('google_place_id') or ''
            if card in cards and gid and gid not in listed:
                listed.add(gid)
                places.append({'id': card, 'name': cards[card].get('place_name', ''), 'gid': gid})
                branches += 1
    note = (f'Places in the Foodidu app (id, name, Google place id), exported {datetime.date.today().isoformat()} by app_export.py. '
            'Used to add "Open in the app" links. A card with branches is listed once per branch.')
    (HERE / 'app_places.json').write_text(json.dumps({'note': note, 'places': places}, ensure_ascii=False, indent=1) + '\n', encoding='utf-8')
    print(f'{len(cards)} places of the app and {branches} branches written to {HERE / "app_places.json"}; '
          f'{sum(1 for p in places if p["gid"])} have a Google place id')


if __name__ == '__main__':
    main()
