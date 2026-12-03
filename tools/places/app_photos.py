#!/usr/bin/env python3
"""Scrapes the places app_pick.py chose once more, for what the slim CSVs do not keep.

    python3 tools/places/app_photos.py --raw .places-raw --hub cairo --ports 8081,8082 [--lang ar]

One job per area, one keyword per place ("<name>, <address> #!#<place id>", depth 1),
on scraper containers started as the README says. It writes
<raw>/app-import/<area>-fresh.csv with only the rows of the chosen places; an area
whose file exists is skipped, so it can be run again after a failure. --retry
scrapes only the places still missing, with a broader keyword ("<name> <area> <city>").

The photo (thumbnail) is what app_import.py needs from it. With --lang ar the title
is the place's name in Arabic, which becomes a search keyword in the app; opening
hours then come from the slim CSV, because app_import.py reads them in English.
"""
import argparse
import csv
import io
import json
import pathlib
import sys
import threading
import time
import urllib.error

HERE = pathlib.Path(__file__).resolve().parent
ROOT = HERE.parent.parent
sys.path.insert(0, str(HERE))
from scrape import call  # noqa: E402

csv.field_size_limit(10**9)
PER_KEYWORD_SECONDS = 90
KEEP = ['title', 'category', 'address', 'open_hours', 'website', 'phone', 'review_count', 'review_rating', 'latitude', 'longitude',
        'status', 'place_id', 'thumbnail', 'link']


def run(base, slug, entries, lang, where=None):
    # Google answers "<name>, <address>" with the place itself, but for a few it finds nothing:
    # the retry asks "<name> <area> <city>" and takes the place out of the list that comes back.
    kws = [f"{e['name']} {where[e.get('area', slug)]} #!#{e['pid']}" if where else
           f"{e['name']}, {(e['row'].get('address') or '').strip()} #!#{e['pid']}" for e in entries]
    max_time = max(300, len(kws) * PER_KEYWORD_SECONDS)
    job_id = json.loads(call(base, 'POST', '/api/v1/jobs', {
        'name': f'app-{slug}', 'keywords': kws, 'lang': lang, 'zoom': 15, 'lat': '', 'lon': '', 'fast_mode': False,
        'radius': 10000, 'depth': 1, 'email': False, 'max_time': max_time}))['id']
    deadline, status = time.time() + max_time + 300, ''
    while time.time() < deadline:
        time.sleep(15)
        try:
            status = json.loads(call(base, 'GET', f'/api/v1/jobs/{job_id}')).get('Status', '')
        except (urllib.error.URLError, TimeoutError, ValueError):
            continue
        if status in ('ok', 'failed'):
            break
    if status != 'ok':
        raise RuntimeError(f'job {status or "timed out"}')
    text = call(base, 'GET', f'/api/v1/jobs/{job_id}/download', timeout=300).decode('utf-8', errors='replace')
    try:
        call(base, 'DELETE', f'/api/v1/jobs/{job_id}')
    except Exception:  # the result is already here
        pass
    wanted, rows = {e['pid'] for e in entries}, {}
    for r in csv.DictReader(io.StringIO(text)):
        pid = (r.get('place_id') or '').strip()
        if pid in wanted and (r.get('thumbnail') or '').strip():
            rows.setdefault(pid, {k: r.get(k, '') for k in KEEP})
    return rows


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--raw', required=True)
    ap.add_argument('--hub', required=True)
    ap.add_argument('--ports', default='8081')
    ap.add_argument('--lang', default='ar')
    ap.add_argument('--retry', action='store_true', help='scrape again only the places still missing from the fresh files')
    ap.add_argument('--skip', default='', help='areas to leave alone, comma separated')
    a = ap.parse_args()
    work = pathlib.Path(a.raw) / 'app-import'
    data = json.loads((ROOT / 'data' / 'places.json').read_text(encoding='utf-8'))
    where = {x['slug']: f"{x['en']} {x['city_en']}" for x in data['areas']}
    todo = []
    for area in data['areas']:
        f = work / f"{area['slug']}-candidates.json"
        if area['hub'] != a.hub or area['slug'] in a.skip.split(',') or not f.exists():
            continue
        entries = [e for e in json.loads(f.read_text(encoding='utf-8')) if e.get('action', 'new') == 'new']
        out = work / f"{area['slug']}-fresh.csv"
        have = {}
        if out.exists():
            with open(out, newline='', encoding='utf-8') as fh:
                reader = csv.DictReader(fh)
                have = {r['place_id']: r for r in reader}
            if not a.retry or reader.fieldnames != KEEP:
                continue   # done, or a file this tool did not write (the first area was scraped by hand): never rewritten
        entries = [e for e in entries if e['pid'] not in have]
        if entries:
            todo.append((area['slug'], entries, out, have))
    lock = threading.Lock()

    def worker(port):
        base = f'http://127.0.0.1:{port}'
        while True:
            with lock:
                if not todo:
                    return
                slug, entries, out, have = todo.pop(0)
            try:
                rows = run(base, slug, entries, a.lang, where if a.retry else None)
            except Exception as e:  # noqa: BLE001 - the area is reported and can be run again
                print(f'{time.strftime("%H:%M:%S")} [{port}] {slug}: FAILED ({e})', flush=True)
                continue
            have.update(rows)
            tmp = out.with_suffix('.tmp')   # written beside it and moved, so a failure cannot empty a finished file
            with open(tmp, 'w', newline='', encoding='utf-8') as fh:
                w = csv.DictWriter(fh, fieldnames=KEEP, extrasaction='ignore')
                w.writeheader()
                w.writerows(have.values())
            tmp.replace(out)
            missing = [e['name'] for e in entries if e['pid'] not in rows]
            print(f'{time.strftime("%H:%M:%S")} [{port}] {slug}: {len(rows)} of {len(entries)} places'
                  + (f"; not found: {'; '.join(missing)}" if missing else ''), flush=True)

    threads = [threading.Thread(target=worker, args=(p,)) for p in a.ports.split(',')]
    for t in threads:
        t.start()
    for t in threads:
        t.join()


if __name__ == '__main__':
    main()
