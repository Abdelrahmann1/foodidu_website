#!/usr/bin/env python3
"""Contact sheets of the photos of the places app_pick.py chose, to look at before an import.

    python3 tools/places/app_sheets.py --raw .places-raw --hub cairo

Writes <raw>/app-import/sheets/sheet-N.html, 20 places a sheet in the hub's order: the photo the card would get
(from <area>-fresh.csv), the card's name, its area, Google's category and the listing's title when it differs.
Open them in a browser. A photo that shows another shop's sign, a person posing or a document is a reason to put
the place into "drop" of <hub>-review.json; "NO PHOTO" is a place the scrape did not find (app_photos.py --retry).
"""
import argparse
import csv
import html
import json
import pathlib

ROOT = pathlib.Path(__file__).resolve().parent.parent.parent
PER_SHEET = 20
STYLE = ('body{margin:6px;font:12px/1.25 -apple-system,Arial,sans-serif;background:#fff;color:#000}'
         '.g{display:grid;grid-template-columns:repeat(5,1fr);gap:6px}.c{border:1px solid #bbb;padding:3px;overflow:hidden}'
         '.p{height:150px;background:#eee;display:flex;align-items:center;justify-content:center}'
         '.p img{width:100%;height:150px;object-fit:cover}.n{font-weight:700;white-space:nowrap;overflow:hidden}'
         '.s{color:#444;white-space:nowrap;overflow:hidden;height:15px}')


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--raw', required=True)
    ap.add_argument('--hub', required=True)
    a = ap.parse_args()
    work = pathlib.Path(a.raw) / 'app-import'
    data = json.loads((ROOT / 'data' / 'places.json').read_text(encoding='utf-8'))
    review_file = work / f'{a.hub}-review.json'
    review = json.loads(review_file.read_text(encoding='utf-8')) if review_file.exists() else {}
    names, dropped = review.get('name', {}), set(review.get('drop', []))
    cells = []
    for area in data['areas']:
        picked, scraped = work / f"{area['slug']}-candidates.json", work / f"{area['slug']}-fresh.csv"
        if area['hub'] != a.hub or not picked.exists():
            continue
        fresh = {}
        if scraped.exists():
            with open(scraped, newline='', encoding='utf-8') as fh:
                fresh = {r['place_id']: r for r in csv.DictReader(fh)}
        for e in json.loads(picked.read_text(encoding='utf-8')):
            if e.get('action') != 'new' or e['pid'] in dropped:
                continue
            row = fresh.get(e['pid'], {})
            name = names.get(e['pid'], e['name'])
            cells.append((area['slug'], name, row.get('title', ''), row.get('category') or e['row'].get('category', ''), row.get('thumbnail', '')))
    out = work / 'sheets'
    out.mkdir(exist_ok=True)
    for old in out.glob('sheet-*.html'):
        old.unlink()
    for start in range(0, len(cells), PER_SHEET):
        body = ''
        for i, (area, name, title, category, photo) in enumerate(cells[start:start + PER_SHEET], start + 1):
            picture = f'<img src="{html.escape(photo)}" referrerpolicy="no-referrer">' if photo else '<b>NO PHOTO</b>'
            body += (f'<div class="c"><div class="p">{picture}</div><div class="n">{i}. {html.escape(name[:46])}</div>'
                     f'<div class="s">{html.escape(area)} · {html.escape(category[:28])}</div>'
                     f'<div class="s">{html.escape(title[:44]) if title != name else ""}</div></div>')
        (out / f'sheet-{start // PER_SHEET + 1}.html').write_text(
            f'<!doctype html><meta charset="utf-8"><title>sheet {start // PER_SHEET + 1}</title><style>{STYLE}</style><div class="g">{body}</div>',
            encoding='utf-8')
    print(f'{len(cells)} places on {-(-len(cells) // PER_SHEET)} sheets in {out}; {sum(1 for c in cells if not c[4])} without a photo')


if __name__ == '__main__':
    main()
