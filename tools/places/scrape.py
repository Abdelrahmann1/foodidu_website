#!/usr/bin/env python3
"""Collects restaurants, cafes and dessert shops for every area in areas.json
from a local gosom/google-maps-scraper (REST API, one job per area).

    python3 tools/places/scrape.py --raw <folder> [--port 8081] [--only maadi,zamalek]

One job per area: the area's keywords ("sushi restaurants in Zamalek, Cairo,
Egypt") around the area's coordinates. The result is saved as
<raw>/csv/<area>.csv without the heavy columns (review texts, images).
Resumable and safe to run as several workers at once, each against its own
scraper container (--port): an area is claimed with a lock file and skipped
once its CSV exists. Google answers with short or failed jobs when it
throttles the IP; the worker then waits and retries.
"""
import argparse
import csv
import io
import json
import os
import pathlib
import sys
import time
import urllib.error
import urllib.request

HERE = pathlib.Path(__file__).resolve().parent
KEEP = ['input_id', 'link', 'title', 'category', 'address', 'open_hours', 'website', 'phone', 'plus_code', 'review_count',
        'review_rating', 'reviews_per_rating', 'latitude', 'longitude', 'cid', 'status', 'descriptions', 'price_range',
        'data_id', 'place_id', 'reservations', 'order_online', 'menu', 'complete_address', 'about']
# Fewer rows than this for a whole area means the job was cut short (the computer slept, Google throttled):
# a district answers 250-600 rows, a town 100 or more.
MIN_ROWS = {'a': 150, 'b': 30}
PER_KEYWORD_SECONDS = 150

csv.field_size_limit(10**9)


def log(raw, worker, text):
    line = f"{time.strftime('%Y-%m-%d %H:%M:%S')} [{worker}] {text}"
    print(line, flush=True)
    with open(raw / 'scrape.log', 'a', encoding='utf-8') as f:
        f.write(line + '\n')


def call(base, method, path, body=None, timeout=120):
    data = None if body is None else json.dumps(body).encode()
    req = urllib.request.Request(base + path, data=data, method=method, headers={'Content-Type': 'application/json'})
    with urllib.request.urlopen(req, timeout=timeout) as r:
        return r.read()


def keywords_for(area, table):
    where = f"{area['en']}, {area['city_en']}, Egypt" if area['city'] != area['slug'] else f"{area['en']}, Egypt"
    # "Gleem & Stanley" is two names for one page; search the first.
    where = where.replace(' & ', ' and ')
    return [f'{kw} in {where}' for kw in table[area['tier']]]


def run_area(base, area, table):
    """Runs one job; returns the slim CSV rows (a list of dicts) or raises."""
    kws = keywords_for(area, table)
    max_time = len(kws) * PER_KEYWORD_SECONDS
    job = json.loads(call(base, 'POST', '/api/v1/jobs', {
        'name': f"places-{area['slug']}", 'keywords': kws, 'lang': 'en', 'zoom': area['zoom'],
        'lat': str(area['lat']), 'lon': str(area['lon']), 'fast_mode': False, 'radius': area['radius'],
        'depth': 5, 'email': False, 'max_time': max_time}))
    job_id = job['id']
    deadline = time.time() + max_time + 300
    status = ''
    while time.time() < deadline:
        time.sleep(20)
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
    except Exception:  # the result is already here; a job left behind only costs disk
        pass
    rows = [{k: r.get(k, '') for k in KEEP} for r in csv.DictReader(io.StringIO(text)) if (r.get('title') or '').strip()]
    return rows


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--raw', required=True)
    ap.add_argument('--port', type=int, default=8081)
    ap.add_argument('--only', default='')
    a = ap.parse_args()
    raw = pathlib.Path(a.raw)
    for sub in ('csv', 'locks', 'failed'):
        (raw / sub).mkdir(parents=True, exist_ok=True)
    base = f'http://localhost:{a.port}'
    worker = f'w{a.port}'
    conf = json.loads((HERE / 'areas.json').read_text(encoding='utf-8'))
    only = {s for s in a.only.split(',') if s}
    areas = [x for x in conf['areas'] if not only or x['slug'] in only]
    bad_streak = 0
    for area in areas:
        out = raw / 'csv' / f"{area['slug']}.csv"
        if out.exists():
            continue
        lock = raw / 'locks' / f"{area['slug']}.lock"
        try:
            os.close(os.open(lock, os.O_CREAT | os.O_EXCL | os.O_WRONLY))
        except FileExistsError:
            continue
        started = time.time()
        rows, error = None, ''
        for attempt in range(1, 4):
            try:
                rows = run_area(base, area, conf['keywords'])
                if len(rows) >= MIN_ROWS[area['tier']]:
                    break
                error = f'only {len(rows)} rows'
            except Exception as e:  # network, scraper restart, failed job
                error = str(e)[:200]
            log(raw, worker, f"{area['slug']}: attempt {attempt} failed ({error}); waiting 5 min")
            rows = None if rows is not None and len(rows) < MIN_ROWS[area['tier']] else rows
            time.sleep(300)
        if rows is None or len(rows) < MIN_ROWS[area['tier']]:
            (raw / 'failed' / area['slug']).write_text(error + '\n', encoding='utf-8')
            lock.unlink(missing_ok=True)
            bad_streak += 1
            log(raw, worker, f"{area['slug']}: GAVE UP ({error})")
            if bad_streak >= 2:
                log(raw, worker, 'two areas failed in a row: pausing 30 min (throttled?)')
                time.sleep(1800)
            continue
        bad_streak = 0
        tmp = out.with_suffix('.tmp')
        with open(tmp, 'w', newline='', encoding='utf-8') as f:
            w = csv.DictWriter(f, fieldnames=KEEP)
            w.writeheader()
            w.writerows(rows)
        tmp.rename(out)
        (raw / 'failed' / area['slug']).unlink(missing_ok=True)
        log(raw, worker, f"{area['slug']}: {len(rows)} rows, {len({r['place_id'] for r in rows})} places, {int(time.time() - started)}s")
    log(raw, worker, 'worker finished')


if __name__ == '__main__':
    sys.exit(main())
