#!/usr/bin/env python3
"""Collects each chosen place's own links (Instagram, Facebook, TikTok, WhatsApp, menu) for app_import.py.

    python3 tools/places/app_links.py sites  --raw .places-raw --hub cairo     # 1. read the places' own websites
    python3 tools/places/app_links.py search --raw .places-raw --hub cairo     # 2. write the search jobs
    python3 tools/places/app_links.py merge  --raw .places-raw --hub cairo     # 3. write <area>-links.json

Step 2 writes <hub>-search-jobs.json: one job per place that still lacks a link. Search engines block
scripts, so the jobs run in a bing.com tab of the in-app browser: load app_links_search.js there, call
FOODIDU_SEARCH(jobs) with a slice of the jobs, and save what window.__fd.out collects as
<hub>-search-results.json ({place id: {i, f, t, m}}).

A link is taken only when it is the place's own:
  - the "website" on its Google listing, when that is a social page or a link-in-bio page
  - a social or WhatsApp link on its own website, when the site or the account carries the place's name
  - a search result whose title or account carries the place's name (Latin or Arabic) and that also
    names Egypt, Cairo, Giza or the area (the rules are in app_links_search.js)
Anything else stays empty: the merge prints how many places have each link, and app_import.py
lists the empty fields per place. What a person settles goes into <hub>-review.json (see app_pick.py) and wins:
  "name":  {"<place id>": "Bosporus"}                    the card's name, without the branch a listing adds to it
  "links": {"<place id>": {"instagram": "https://…",     any value app_import.py reads from the links file
                           "tiktok": "", "cuisine": "seafood", "phone": "19414"}}     ("" takes a wrong link away)
A value written by hand into one <area>-links.json is also kept when the file's "by_hand" lists it:
{"by_hand": {"<place id>": ["name", "cuisine", "instagram"]}}.
"""
import argparse
import concurrent.futures
import csv
import html
import json
import pathlib
import re
import sys
import urllib.parse
import urllib.request

csv.field_size_limit(10**9)
HERE = pathlib.Path(__file__).resolve().parent
ROOT = HERE.parent.parent
UA = 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0 Safari/537.36'
LINK_IN_BIO = ('linktr.ee', 'onelink.to', 'linkin.bio', 'beacons.ai', 'bio.link', 'taplink.cc', 'linkbio.co', 'lnk.bio', 'bio.site')
NOT_A_SITE = ('elmenus.com', 'menuegypt.com', 'talabat.com', 'otlob.com', 'google.com', 'goo.gl', 'bit.ly', 'wa.me', 'whatsapp.com', 'tripadvisor.',
              'business.site', 'fourseasons.com', 'marriott.com', 'hilton.com', 'ihg.com', 'accor.com', 'steigenberger.com', 'kempinski.com')
# Accounts a website links to that are not the place's: site builders, share buttons, the platforms themselves.
NOT_AN_ACCOUNT = {'sharer', 'share', 'tr', 'plugins', 'dialog', 'p', 'reel', 'reels', 'explore', 'accounts', 'tv', 'stories', 'login',
                  'policies', 'help', 'about', 'legal', 'privacy', 'home.php', 'hashtag', 'watch', 'groups', 'events', 'pages', 'profile.php',
                  'people', 'wix', 'wixcom', 'shopify', 'wordpress', 'elementor', 'godaddy', 'squarespace', 'zid', 'sallaapp', 'foodics',
                  'tag', 'discover', 'embed', 'video', 'music', 'instagram', 'facebook', 'tiktok', 'gaming', 'marketplace', 'business',
                  'photo.php', 'photo', 'media', 'permalink.php', 'story.php', 'l.php', 'flx', 'ads', 'intent', 'download'}
GEO = ['egypt', 'cairo', 'giza', 'مصر', 'القاهرة', 'القاهره', 'الجيزة', 'الجيزه', '🇪🇬', '+20', '002 01', 'new cairo']
AR_FOLD = str.maketrans({'أ': 'ا', 'إ': 'ا', 'آ': 'ا', 'ى': 'ي', 'ة': 'ه', 'ؤ': 'و', 'ئ': 'ي', 'ـ': ''})
GENERIC = {'restaurant', 'restaurants', 'resturant', 'cafe', 'café', 'coffee', 'and', 'the', 'branch', 'egypt', 'cairo', 'giza', 'eg',
           'مطعم', 'مطاعم', 'كافيه', 'كافية', 'فرع', 'حلواني', 'حلوانى', 'مشويات', 'اسماك', 'للمشويات', 'للماكولات', 'البحريه'}


def fold(text):
    """Lower case, Arabic letter variants and diacritics folded, everything but letters and digits dropped."""
    t = re.sub(r'[ً-ْٰ]', '', (text or '').lower()).translate(AR_FOLD)
    t = t.replace('é', 'e').replace('è', 'e').replace('â', 'a').replace('î', 'i').replace('ş', 's').replace('ı', 'i').replace('ä', 'a')
    return re.sub(r'[\W_]+', ' ', t).strip()


def name_keys(*names):
    """The strings by which a title or an account is recognised as this place: each name's distinctive
    words joined, per alphabet. "مطعم البركة فرع الشيراتون - El Baraka Fried Chicken" -> {"elbarakafriedchicken", "البركه"}."""
    keys = set()
    for name in names:
        for part in re.split(r'\s+[-–|]\s+|[()|،,]', name or ''):
            for script in (r'[a-z0-9]+', r'[؀-ۿ]+'):
                words = [w for w in re.findall(script, fold(part)) if w not in GENERIC]
                joined = ''.join(words)
                if len(joined) >= 4:
                    keys.add(joined)
                if len(words) >= 3:   # "el baraka fried chicken" is also known by "el baraka"
                    keys.add(''.join(words[:2])) if len(''.join(words[:2])) >= 6 else None
    return keys


def carries_name(keys, *texts):
    flat = [fold(t).replace(' ', '') for t in texts if t]
    return any(k in t for k in keys for t in flat)


def host_of(url):
    url = (url or '').strip()
    if not url:
        return ''
    return urllib.parse.urlsplit(url if '//' in url else 'http://' + url).netloc.lower().removeprefix('www.').removeprefix('m.')


def account(url):
    """('instagram', 'https://www.instagram.com/handle/') for a link to an account, else (None, None)."""
    u = urllib.parse.urlsplit(html.unescape(url.strip()))
    host = u.netloc.lower().removeprefix('www.').removeprefix('m.').removeprefix('web.').removeprefix('ar-ar.').removeprefix('en-gb.')
    parts = [p for p in u.path.split('/') if p]
    if host in ('wa.me', 'api.whatsapp.com', 'whatsapp.com') or host.endswith('.whatsapp.com'):
        phone = re.sub(r'\D', '', parts[0] if host == 'wa.me' and parts else (urllib.parse.parse_qs(u.query).get('phone') or [''])[0])
        return ('whatsapp', f'https://wa.me/{phone}') if 10 <= len(phone) <= 14 else (None, None)
    if not parts:
        return None, None
    first = parts[0].lower()
    if host == 'instagram.com' and first not in NOT_AN_ACCOUNT and re.fullmatch(r'[a-z0-9._]{2,30}', first):
        return 'instagram', f'https://www.instagram.com/{first}/'
    if host == 'tiktok.com' and first.startswith('@') and len(first) > 2:
        return 'tiktok', f'https://www.tiktok.com/{first}'
    if host in ('facebook.com', 'fb.com'):
        if first == 'profile.php':
            pid = (urllib.parse.parse_qs(u.query).get('id') or [''])[0]
            return ('facebook', f'https://www.facebook.com/profile.php?id={pid}') if pid.isdigit() else (None, None)
        if first == 'p' and len(parts) > 1:   # /p/Name-1000123/
            return 'facebook', f'https://www.facebook.com/p/{parts[1]}/'
        if first == 'people' and len(parts) > 2:
            return 'facebook', f'https://www.facebook.com/people/{parts[1]}/{parts[2]}/'
        if first not in NOT_AN_ACCOUNT and re.fullmatch(r'[A-Za-z0-9.\-_%]{3,80}', parts[0]):
            return 'facebook', f'https://www.facebook.com/{parts[0]}'
    return None, None


def handle_of(url):
    return urllib.parse.unquote(urllib.parse.urlsplit(url).path.strip('/').split('/')[-1].lstrip('@'))


def fetch(url):
    req = urllib.request.Request(url if '//' in url else 'http://' + url, headers={'User-Agent': UA, 'Accept-Language': 'en,ar;q=0.8'})
    with urllib.request.urlopen(req, timeout=20) as r:
        return r.geturl(), r.read(1_500_000).decode('utf-8', errors='replace')


def chosen(raw, hub):
    """[(area slug, entry)] for every place app_pick.py marked as new."""
    data = json.loads((ROOT / 'data' / 'places.json').read_text(encoding='utf-8'))
    out = []
    for area in data['areas']:
        f = raw / 'app-import' / f"{area['slug']}-candidates.json"
        if area['hub'] == hub and f.exists():
            out += [(area['slug'], e) for e in json.loads(f.read_text(encoding='utf-8')) if e.get('action') == 'new']
    return out, {x['slug']: x for x in data['areas']}


def arabic_names(raw, hub):
    names = {}
    for f in (raw / 'app-import').glob('*-fresh.csv'):
        with open(f, newline='', encoding='utf-8') as fh:
            for r in csv.DictReader(fh):
                if re.search(r'[؀-ۿ]{2}', r.get('title') or ''):
                    names[r['place_id']] = r['title'].strip()
    return names


def read_site(entry):
    """What the place's Google "website" gives: the link itself when it is an account, else the accounts its page links to."""
    site = (entry['row'].get('website') or '').strip()
    found = {'site': site, 'links': {}, 'note': ''}
    if not site:
        return found
    kind, url = account(site if '//' in site else 'http://' + site)
    if kind:
        found['links'][kind] = url
        found['note'] = 'the listing links to this account'
        return found
    host = host_of(site)
    if any(h in host for h in NOT_A_SITE):
        found['note'] = 'not the place\'s own site'
        return found
    try:
        final, page = fetch(site)
    except Exception as e:  # noqa: BLE001 - a dead site just gives nothing
        found['note'] = f'site did not answer ({type(e).__name__})'
        return found
    keys = name_keys(entry['name'])
    own_site = any(h in host for h in LINK_IN_BIO) or carries_name(keys, host.split('.')[0], re.sub(r'<[^>]+>', ' ', page[:3000]))
    per_kind = {}
    for href in re.findall(r'''(?:href|content)=["']([^"'<>\s]+)''', page) + re.findall(r'https?://(?:www\.)?(?:instagram|facebook|tiktok)\.com/[^\s"\'<>\\]+', page):
        kind, url = account(href if '//' in href else 'http:' + href if href.startswith('//') else '')
        if kind:
            per_kind.setdefault(kind, [])
            if url not in per_kind[kind]:
                per_kind[kind].append(url)
    for kind, urls in per_kind.items():
        named = [u for u in urls if kind != 'whatsapp' and carries_name(keys, handle_of(u))]
        if named:
            found['links'][kind] = named[0]
        elif own_site and len(urls) == 1:
            found['links'][kind] = urls[0]
    if own_site:
        menus = [h for h in re.findall(r'''href=["']([^"'<>\s]+)''', page) if re.search(r'menu|منيو', urllib.parse.unquote(h), re.I)
                 and not re.search(r'\.(css|js|png|jpg|svg|ico)(\?|$)|#|wp-json|/feed|parastorage\.com|wixstatic\.com', h)]   # not a site builder's own files
        if menus and not any(h in host for h in LINK_IN_BIO):
            found['links']['menu'] = urllib.parse.urljoin(final, html.unescape(menus[0]))
        for h in re.findall(r'https?://(?:www\.)?elmenus\.com/[^\s"\'<>\\]+', page):
            found['links'].setdefault('menu', html.unescape(h))
        found['links'].setdefault('website', site) if not any(h in host for h in LINK_IN_BIO) else None
    found['note'] = 'own site' if own_site else 'site does not carry the name: only accounts that do were taken'
    return found


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('step', choices=['sites', 'search', 'merge'])
    ap.add_argument('--raw', required=True)
    ap.add_argument('--hub', required=True)
    a = ap.parse_args()
    raw = pathlib.Path(a.raw)
    work = raw / 'app-import'
    places, areas = chosen(raw, a.hub)
    sites_file, jobs_file, results_file = (work / f'{a.hub}-{n}.json' for n in ('sites', 'search-jobs', 'search-results'))

    if a.step == 'sites':
        with concurrent.futures.ThreadPoolExecutor(12) as pool:
            found = dict(zip([e['pid'] for _, e in places], pool.map(read_site, [e for _, e in places])))
        sites_file.write_text(json.dumps(found, ensure_ascii=False, indent=1), encoding='utf-8')
        for kind in ('website', 'instagram', 'facebook', 'tiktok', 'whatsapp', 'menu'):
            print(f"{kind:10s} {sum(1 for f in found.values() if f['links'].get(kind))} of {len(found)}")
        return

    sites = json.loads(sites_file.read_text(encoding='utf-8')) if sites_file.exists() else {}
    ar = arabic_names(raw, a.hub)

    if a.step == 'search':
        jobs = []
        for slug, e in places:
            have = sites.get(e['pid'], {}).get('links', {})
            need = ''.join(k[0] for k in ('instagram', 'facebook', 'tiktok', 'menu') if not have.get(k))
            where = areas[e.get('area', slug)]
            if need:
                jobs.append([e['pid'], e['name'], ar.get(e['pid'], ''), where['en'], where['ar'], need])
        jobs_file.write_text(json.dumps(jobs, ensure_ascii=False), encoding='utf-8')
        print(f'{len(jobs)} jobs in {jobs_file}')
        return

    results = json.loads(results_file.read_text(encoding='utf-8')) if results_file.exists() else {}
    review_file = work / f'{a.hub}-review.json'
    review = json.loads(review_file.read_text(encoding='utf-8')) if review_file.exists() else {}
    names, fixes = review.get('name', {}), review.get('links', {})   # card names and links a person settled
    dropped = set(review.get('drop', []))   # left out after the pick too, e.g. for a photo that shows another place
    counts = {}
    for slug in sorted({s for s, _ in places}):
        links_file = work / f'{slug}-links.json'
        old = json.loads(links_file.read_text(encoding='utf-8')) if links_file.exists() else {}
        out = {'note': 'Made by app_links.py: links from each place\'s own site and from search results that carry its name. '
                       'Values written by hand are kept.', 'chosen': [], 'links': {}}
        for s, e in places:
            if s != slug or e['pid'] in dropped:
                continue
            pid = e['pid']
            links = dict(sites.get(pid, {}).get('links', {}))
            hit = results.get(pid) or {}
            for letter, kind in (('i', 'instagram'), ('f', 'facebook'), ('t', 'tiktok'), ('m', 'menu')):
                if hit.get(letter):
                    links.setdefault(kind, hit[letter])
            if ar.get(pid) and fold(ar[pid]) != fold(e['name']):
                links['ar'] = ar[pid]
            if names.get(pid):
                links['name'] = names[pid]
            links.update(fixes.get(pid, {}))
            links = {k: v for k, v in links.items() if v != '' or k == 'website'}   # "" takes a wrong link away (app_import.py reads website: "" as "none")
            links.update({k: v for k, v in old.get('links', {}).get(pid, {}).items() if k in old.get('by_hand', {}).get(pid, [])})   # a person's values win
            out['chosen'].append(pid)
            out['links'][pid] = links
            for kind in ('website', 'instagram', 'facebook', 'tiktok', 'whatsapp', 'menu', 'ar'):
                counts[kind] = counts.get(kind, 0) + bool(links.get(kind))
        out['by_hand'] = old.get('by_hand', {})
        links_file.write_text(json.dumps(out, ensure_ascii=False, indent=1), encoding='utf-8')
    print(f'{len(places)} places:', ', '.join(f'{k} {v}' for k, v in counts.items()))


if __name__ == '__main__':
    sys.exit(main())
