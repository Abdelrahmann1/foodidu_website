#!/usr/bin/env python3
"""Carries the link-search jobs into a bing.com tab of the in-app browser and the results back (step 2 of app_links.py).

    python3 tools/places/app_links_relay.py --raw .places-raw --hub cairo [--port 5123] [--scraped-only]

A page on bing.com may not fetch localhost, and a tool's answer cannot be saved to a file, so both ways go through
the address bar: the part after "#" never leaves the browser.

  1. Start this script and open http://localhost:5123/in in the tab. It moves on to bing.com with the search script
     (app_links_search.js) and the jobs that have no result yet in the address.
  2. Run this line in the tab once it shows bing.com:

       const d = JSON.parse(new TextDecoder().decode(Uint8Array.from(atob(location.hash.slice(4)), c => c.charCodeAt(0)))); history.replaceState(null, '', location.pathname + location.search); (0, eval)(d.js); FOODIDU_SEARCH(d.jobs).then(FOODIDU_SAVE); d.jobs.length + ' jobs'

     A place takes 10 to 20 seconds. When all are done the tab goes to http://localhost:5123/save, which adds the
     results to <raw>/app-import/<hub>-search-results.json and the result titles to <hub>-search-titles.json.
     To save what is there so far, run FOODIDU_SAVE() (it ends the search: start again from 1, done places are skipped).
  3. Read <hub>-search-titles.json before the merge: every picked link with the title of the page it came from.

--scraped-only leaves out the places app_photos.py has not scraped yet (their jobs have no Arabic name), so the
search can run in waves while the scrape is still going.
"""
import argparse
import csv
import http.server
import json
import pathlib
import urllib.parse

HERE = pathlib.Path(__file__).resolve().parent

IN_PAGE = """<!doctype html><meta charset="utf-8"><title>in</title><body>loading<script>
(async () => {
  const d = await (await fetch('/payload')).json();
  if (!d.jobs.length) { document.body.textContent = 'no jobs left'; return; }
  const bytes = new TextEncoder().encode(JSON.stringify(d));
  let bin = ''; for (let i = 0; i < bytes.length; i += 8192) bin += String.fromCharCode.apply(null, bytes.subarray(i, i + 8192));
  location.href = 'https://www.bing.com/?setlang=en&cc=EG#fd=' + btoa(bin);
})();
</script>"""

SAVE_PAGE = """<!doctype html><meta charset="utf-8"><title>save</title><body>saving<script>
(async () => {
  if (location.hash.length < 2) { document.body.textContent = 'nothing to save'; return; }
  const bin = atob(location.hash.slice(1)), bytes = new Uint8Array(bin.length); for (let i = 0; i < bin.length; i++) bytes[i] = bin.charCodeAt(i);
  document.body.textContent = await (await fetch('/results', { method: 'POST', body: bytes })).text(); document.title = 'saved';
})();
</script>"""

# Added to the search script: sends what it collected to the save page. The titles are cut to what a person reads.
SAVE_JS = """
window.FOODIDU_SAVE = () => {
  const S = window.__fd || { out: {}, raw: {} };
  const bytes = new TextEncoder().encode(JSON.stringify({ out: S.out, raw: S.raw }));
  let bin = ''; for (let i = 0; i < bytes.length; i += 8192) bin += String.fromCharCode.apply(null, bytes.subarray(i, i + 8192));
  setTimeout(() => { location.href = 'http://localhost:%d/save#' + btoa(bin); }, 300);
  return Object.keys(S.out).length + ' results';
};
"""


def titles_of(out, raw):
    """{place id: {kind: [link, title of the result it came from]}} for the links the search picked."""
    picked = {}
    for pid, o in out.items():
        for kind in 'iftm':
            link = o.get(kind)
            if not link:
                continue
            tail = urllib.parse.unquote(link).rstrip('/').split('/')[-1].lstrip('@').lower()
            title = next((t for u, t in raw.get(pid, []) if tail and tail in urllib.parse.unquote(u).lower()), '')
            picked.setdefault(pid, {})[kind] = [link, title]
    return picked


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--raw', required=True)
    ap.add_argument('--hub', required=True)
    ap.add_argument('--port', type=int, default=5123)
    ap.add_argument('--scraped-only', action='store_true')
    a = ap.parse_args()
    work = pathlib.Path(a.raw) / 'app-import'
    jobs_file, results_file, titles_file = (work / f'{a.hub}-search-{n}.json' for n in ('jobs', 'results', 'titles'))

    def load(f):
        return json.loads(f.read_text(encoding='utf-8')) if f.exists() else {}

    def payload():
        done, scraped = set(load(results_file)), set()
        if a.scraped_only:
            for f in work.glob('*-fresh.csv'):
                with open(f, newline='', encoding='utf-8') as fh:
                    scraped |= {r['place_id'] for r in csv.DictReader(fh)}
        jobs = [j for j in json.loads(jobs_file.read_text(encoding='utf-8')) if j[0] not in done and (not a.scraped_only or j[0] in scraped)]
        return {'js': (HERE / 'app_links_search.js').read_text(encoding='utf-8') + SAVE_JS % a.port, 'jobs': jobs}

    class Handler(http.server.BaseHTTPRequestHandler):
        def answer(self, body, kind='text/html; charset=utf-8', status=200):
            body = body.encode('utf-8')
            self.send_response(status)
            self.send_header('Content-Type', kind)
            self.send_header('Content-Length', str(len(body)))
            self.send_header('Cache-Control', 'no-store')
            self.end_headers()
            self.wfile.write(body)

        def do_GET(self):
            path = self.path.split('?')[0]
            if path == '/in':
                self.answer(IN_PAGE)
            elif path == '/save':
                self.answer(SAVE_PAGE)
            elif path == '/payload':
                self.answer(json.dumps(payload(), ensure_ascii=False), 'application/json; charset=utf-8')
            else:
                self.answer('open /in', 'text/plain; charset=utf-8', 404)

        def do_POST(self):
            if self.path != '/results':
                return self.answer('', 'text/plain', 404)
            try:
                sent = json.loads(self.rfile.read(int(self.headers.get('Content-Length') or 0)).decode('utf-8'))
                out = {pid: o for pid, o in sent['out'].items() if not o.get('error')}   # a failed place is searched again
            except (ValueError, KeyError, AttributeError) as e:
                return self.answer(f'not saved: {e}', 'text/plain; charset=utf-8', 400)
            results, titles = load(results_file), load(titles_file)
            results.update(out)
            titles.update(titles_of(out, sent.get('raw', {})))
            for f, value in ((results_file, results), (titles_file, titles)):
                tmp = f.with_suffix('.tmp')   # written beside it and moved, so a failure cannot empty a finished file
                tmp.write_text(json.dumps(value, ensure_ascii=False, indent=1), encoding='utf-8')
                tmp.replace(f)
            left = len(payload()['jobs'])
            self.answer(f'saved {len(out)} places, {len(results)} in all, {left} jobs left', 'text/plain; charset=utf-8')

        def log_message(self, *args):
            pass

    print(f'http://localhost:{a.port}/in  ({len(payload()["jobs"])} jobs to run)', flush=True)
    http.server.ThreadingHTTPServer(('127.0.0.1', a.port), Handler).serve_forever()


if __name__ == '__main__':
    main()
