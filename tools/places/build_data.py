#!/usr/bin/env python3
"""Turns the scraped CSVs into data/places.json, the file tools/build.pl
reads to make the "best places" pages (/best/...).

    python3 tools/places/build_data.py --raw <folder with csv/> [--date YYYY-MM-DD]

What it does, in order:
  * one record per Google place (the same place comes back for many searches);
  * a place belongs to the nearest area whose centre is within that area's
    reach (search results spill into the neighbours, so the search an item
    came from says little about where it is);
  * categories come from Google's own category text plus the place name;
  * a place counts for a "best" list with a rating of MIN_RATING or more
    from MIN_REVIEWS or more reviews; lists are ordered by a score that
    weighs the rating by how many people gave it, one branch per brand;
  * a list becomes a page only with MIN_LIST places or more.
  * an area gets pages only once its own CSV exists (a neighbour's searches
    return some of its places, but not enough to rank it), and a city with
    several areas only once all of them are in.
Only the places that appear on some page are written out.
"""
import argparse
import collections
import csv
import datetime
import hashlib
import json
import math
import pathlib
import re

HERE = pathlib.Path(__file__).resolve().parent
ROOT = HERE.parent.parent
csv.field_size_limit(10**9)

MIN_RATING = 4.0
MIN_REVIEWS = 30
MIN_LIST = 5        # places a category page needs
MIN_AREA = 8        # places an area needs to get pages at all
LIST_MAX = 20       # places shown on an area page
HUB_MAX = 30        # places shown on a city or country page
PRIOR_REVIEWS, PRIOR_RATING = 300, 4.2   # the score pulls small review counts towards 4.2: 4.9 from 32 reviews stays below 4.3 from 45,000

# slug, English, Arabic, English for "the best X", Arabic for "أفضل X" (with the article: أفضل مطاعم السوشي)
CATEGORIES = [
    ('restaurants', 'Restaurants', 'مطاعم', 'restaurants', 'المطاعم'),
    ('cafes', 'Cafés & Coffee Shops', 'كافيهات', 'cafés and coffee shops', 'الكافيهات'),
    ('desserts', 'Dessert Shops', 'حلويات', 'dessert shops', 'محلات الحلويات'),
    ('bakery', 'Bakeries', 'مخبوزات', 'bakeries', 'المخابز'),
    ('ice-cream', 'Ice Cream', 'آيس كريم', 'ice cream shops', 'محلات الآيس كريم'),
    ('juice', 'Juice Shops', 'عصائر', 'juice shops', 'محلات العصائر'),
    ('breakfast', 'Breakfast', 'فطار', 'breakfast places', 'أماكن الفطار'),
    ('burger', 'Burgers', 'برجر', 'burger places', 'مطاعم البرجر'),
    ('pizza', 'Pizza', 'بيتزا', 'pizza places', 'مطاعم البيتزا'),
    ('italian', 'Italian Restaurants', 'مطاعم إيطالية', 'Italian restaurants', 'المطاعم الإيطالية'),
    ('sushi', 'Sushi', 'سوشي', 'sushi places', 'مطاعم السوشي'),
    ('asian', 'Asian Restaurants', 'مطاعم آسيوية', 'Asian restaurants', 'المطاعم الآسيوية'),
    ('indian', 'Indian Restaurants', 'مطاعم هندية', 'Indian restaurants', 'المطاعم الهندية'),
    ('seafood', 'Seafood', 'مأكولات بحرية', 'seafood restaurants', 'مطاعم المأكولات البحرية'),
    ('koshary', 'Koshary', 'كشري', 'koshary places', 'محلات الكشري'),
    ('egyptian', 'Egyptian Food', 'أكل مصري', 'Egyptian food restaurants', 'مطاعم الأكل المصري'),
    ('grills', 'Grills & Kebab', 'مشويات وكباب', 'grill and kebab restaurants', 'مطاعم المشويات والكباب'),
    ('syrian-lebanese', 'Shawarma & Syrian Food', 'شاورما وأكل سوري', 'shawarma and Syrian restaurants', 'مطاعم الشاورما والأكل السوري'),
    ('chicken', 'Fried Chicken', 'فراخ مقلية', 'fried chicken places', 'مطاعم الفراخ المقلية'),
    ('fast-food', 'Fast Food', 'وجبات سريعة', 'fast food places', 'مطاعم الوجبات السريعة'),
    ('healthy', 'Healthy Food', 'أكل صحي', 'healthy food places', 'مطاعم الأكل الصحي'),
]
# category -> words looked for in Google's category text
GOOGLE_WORDS = {
    'cafes': ['coffee', 'cafe', 'café', 'espresso', 'tea house'],
    'desserts': ['dessert', 'pastry', 'patisserie', 'cake', 'sweets', 'chocolate', 'donut', 'waffle', 'candy', 'confectionery', 'creperie', 'cupcake'],
    'bakery': ['bakery', 'bagel'],
    'ice-cream': ['ice cream', 'gelato', 'frozen yogurt'],
    'juice': ['juice', 'smoothie', 'açaí'],
    'breakfast': ['breakfast', 'brunch'],
    'burger': ['hamburger', 'burger'],
    'pizza': ['pizza', 'neapolitan'],
    'italian': ['italian', 'pasta', 'neapolitan'],
    'sushi': ['sushi', 'japanese restaurant', 'izakaya'],   # not "Japanese confectionery shop"
    'asian': ['asian', 'chinese', 'thai', 'korean', 'indonesian', 'vietnamese', 'ramen', 'noodle', 'japanese restaurant', 'izakaya'],
    'indian': ['indian'],
    'seafood': ['seafood', 'fish'],
    'koshary': ['koshari', 'koshary'],
    'egyptian': ['egyptian', 'falafel', 'koshari', 'koshary', 'feteer'],
    'grills': ['grill', 'barbecue', 'kebab', 'steak', 'kofta', 'meat dish'],
    'syrian-lebanese': ['syrian', 'lebanese', 'shawarma', 'middle eastern'],
    'chicken': ['chicken'],
    'fast-food': ['fast food', 'sandwich', 'hot dog', 'takeout'],
    'healthy': ['health', 'salad', 'vegan', 'vegetarian'],
}
# category -> words looked for in the place name (Google often says just "Restaurant")
NAME_WORDS = {
    'sushi': ['sushi', 'سوشي'], 'pizza': ['pizza', 'بيتزا'], 'burger': ['burger', 'برجر'], 'koshary': ['koshary', 'koshari', 'كشري'],
    'syrian-lebanese': ['shawarma', 'shawerma', 'شاورما'], 'seafood': ['seafood', 'sea food', 'أسماك', 'اسماك'],
    'grills': ['grill', 'kebab', 'kabab', 'مشويات', 'كباب', 'كبابجي'], 'bakery': ['bakery', 'مخبز'], 'cafes': ['cafe', 'café', 'coffee', 'كافيه'],
    'ice-cream': ['ice cream', 'gelato'], 'juice': ['juice', 'عصير', 'عصائر'], 'chicken': ['fried chicken', 'broast', 'بروست'],
    'desserts': ['patisserie', 'حلواني', 'حلويات'],
}
SHOPS = {'cafes', 'desserts', 'bakery', 'ice-cream', 'juice'}   # not "restaurants" on their own
# Words in a Google category that mean "not a place to eat" ("Fish store", "Asian grocery store", "Bar & grill"),
# unless it is a restaurant or one of the food shops below ("Candy store", "Juice bar")
NOT_FOOD = ['hotel', 'resort', 'supermarket', 'grocery', 'shopping mall', 'market', 'butcher', 'caterer', 'catering', 'food products',
            'wholesaler', 'supplier', 'store', 'pharmacy', 'gym', 'school', 'company', 'night club', 'hookah', 'bar']
FOOD_SHOP = re.compile(r'(?<![a-z])(coffee|dessert|ice cream|juice|pastry|chocolate|donut|cake|candy|cupcake|bagel|sandwich|frozen yogurt|sweets)\s+(shop|store)(?![a-z])'
                       r'|(?<![a-z])(sushi|juice|espresso|salad|snack|coffee)\s+bar(?![a-z])')

# how far (km) from its centre an area reaches; areas not listed use the tier default
REACH = {'a': 3.5, 'b': 12.0}
REACH_BY_AREA = {
    'fifth-settlement': 6.5, 'first-settlement': 4.0, 'sheikh-zayed': 6.0, '6th-of-october': 7.0, 'new-capital': 9.0, 'madinaty': 5.0,
    'shorouk': 5.0, 'obour': 5.0, 'helwan': 5.0, 'haram': 4.0, 'nasr-city': 4.5, 'heliopolis': 4.0, 'agami': 6.0,
    'hurghada': 20.0, 'sharm-el-sheikh': 18.0, 'north-coast': 45.0, 'ain-sokhna': 30.0, 'marsa-alam': 35.0, 'el-gouna': 5.0, 'dahab': 8.0,
    'shubra-el-kheima': 4.0, 'new-alamein': 12.0, 'ras-el-bar': 5.0, 'new-damietta': 6.0, 'damietta': 6.0,
}
# Cairo and Giza are one hub: "best sushi in Cairo" includes Mohandessin and Sheikh Zayed
HUBS = {'cairo': ('cairo', 'Cairo', 'القاهرة'), 'giza': ('cairo', 'Cairo', 'القاهرة'), 'alexandria': ('alexandria', 'Alexandria', 'الإسكندرية')}

DAYS = ['Saturday', 'Sunday', 'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday']
DAY_EN = dict(zip(DAYS, ['Sat', 'Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri']))
DAY_AR = dict(zip(DAYS, ['السبت', 'الأحد', 'الاثنين', 'الثلاثاء', 'الأربعاء', 'الخميس', 'الجمعة']))


def km(lat1, lon1, lat2, lon2):
    p1, p2 = math.radians(lat1), math.radians(lat2)
    a = math.sin((p2 - p1) / 2) ** 2 + math.cos(p1) * math.cos(p2) * math.sin(math.radians(lon2 - lon1) / 2) ** 2
    return 12742 * math.asin(math.sqrt(a))


def fnum(s):
    try:
        return float(s)
    except (TypeError, ValueError):
        return 0.0


def clean(s):
    return re.sub(r'\s+', ' ', (s or '').replace(' ', ' ').replace(' ', ' ')).strip()


def has_word(text, word):
    """Whole-word match for Latin words ("bar" must not match "barbecue"); plain search for Arabic."""
    if re.search(r'[a-z]', word):
        return re.search(r'(?<![a-z])' + re.escape(word) + r'(?![a-z])', text) is not None
    return word in text


def categories_of(gcat, title):
    g, t = gcat.lower(), title.lower()
    not_food = any(has_word(g, w) for w in NOT_FOOD) and 'restaurant' not in g and not FOOD_SHOP.search(g)
    if not_food:
        return set()
    from_google = {c for c, words in GOOGLE_WORDS.items() if any(has_word(g, w) for w in words)}
    from_name = {c for c, words in NAME_WORDS.items() if any(has_word(t, w) for w in words)}
    if not from_google and not from_name and 'restaurant' not in g:
        return set()   # Google does not call it a place to eat and neither does its name
    cats = from_google | from_name
    if 'restaurant' in g or cats - SHOPS:
        cats.add('restaurants')
    return cats


def brand_key(title, area_names):
    """One key per brand, so three branches of a chain take one place in a list."""
    # "مطعم البركة فرع المندرة - El Baraka Fried Chicken" and "El Baraka Fried Chicken" are one brand: when a name
    # has several parts, the first one written in Latin letters is the brand (else the first part).
    parts = [x.strip() for x in re.split(r'\s+[-–|]\s+|\(', title.lower()) if x.strip()]
    latin = [x for x in parts if re.search(r'[a-z]{3}', x)]
    t = (latin or parts or [title.lower()])[0]
    for n in area_names:
        t = re.sub(r'\b' + re.escape(n.lower()) + r'\b', ' ', t)
    t = re.sub(r'\b(restaurant|restaurants|cafe|café|branch|egypt|cairo)\b', ' ', t)
    key = re.sub(r'[\W_]+', '', t)
    return key or re.sub(r'[\W_]+', '', title.lower())


def hours(raw):
    """({day: text}) -> (English summary, Arabic summary, open past midnight?)"""
    try:
        d = json.loads(raw or '{}')
    except ValueError:
        d = {}
    if not isinstance(d, dict) or not d:
        return '', '', False
    per = [', '.join(clean(x) for x in (d.get(day) or [])) or 'Closed' for day in DAYS]
    groups = []   # [first day index, last day index, text]
    for i, text in enumerate(per):
        if groups and groups[-1][2] == text:
            groups[-1][1] = i
        else:
            groups.append([i, i, text])

    def ar_time(text):
        text = text.replace('Open 24 hours', '24 ساعة').replace('Closed', 'مغلق')
        return re.sub(r'\bAM\b', 'ص', re.sub(r'\bPM\b', 'م', text))

    def span(g, names, sep):
        a, b = DAYS[g[0]], DAYS[g[1]]
        return names[a] if a == b else f'{names[a]}{sep}{names[b]}'

    if len(groups) == 1:
        text = groups[0][2]
        en = 'Open 24 hours' if text == 'Open 24 hours' else f'Daily {text}'
        ar = 'مفتوح 24 ساعة' if text == 'Open 24 hours' else f'يوميًا {ar_time(text)}'
    else:
        en = ' · '.join(f"{span(g, DAY_EN, '–')} {g[2]}" for g in groups)
        ar = ' · '.join(f"{span(g, DAY_AR, ' – ')} {ar_time(g[2])}" for g in groups)
    # past midnight: closes between 12:01 and 5:59 AM (closing at 12 AM sharp is midnight, not after it)
    late = any(t == 'Open 24 hours' or re.search(r'–\s*(12:(?!00)\d\d|[1-5](:\d\d)?)\s*AM', t) for t in per)
    return en, ar, bool(late)


def tel(phone):
    digits = re.sub(r'[^\d+]', '', phone or '')
    if not digits:
        return ''
    if digits.startswith('+'):
        return digits
    return '+20' + digits[1:] if digits.startswith('0') and len(digits) >= 9 else digits


def address(raw, title):
    a = clean(raw)
    a = re.sub(r'^[0-9A-Z]{4}\+[0-9A-Z]{2,3},?\s*', '', a)             # a plus code in front
    for sep in ('،', ','):                                              # the place's own name in front
        head, _, rest = a.partition(sep)
        if rest and clean(head).lower() == title.lower():
            a = clean(rest)
    a = re.sub(r',?\s*\d{5,7}\s*$', '', a)                              # postal code
    a = re.sub(r',?\s*Egypt\s*$', '', a, flags=re.I)
    return a.strip(' ,،')


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--raw', required=True)
    ap.add_argument('--date', default=datetime.date.today().isoformat())
    ap.add_argument('--out', default=str(ROOT / 'data' / 'places.json'))
    a = ap.parse_args()
    conf = json.loads((HERE / 'areas.json').read_text(encoding='utf-8'))
    areas = conf['areas']
    for x in areas:
        x['reach'] = REACH_BY_AREA.get(x['slug'], REACH[x['tier']])
        hub = HUBS.get(x['city'])
        x['hub'], x['hub_en'], x['hub_ar'] = hub if hub else (x['slug'], x['en'], x['ar'])
    by_slug = {x['slug']: x for x in areas}
    area_names = sorted({n for x in areas for n in re.split(r'\s*&\s*', x['en'])} | {x['city_en'] for x in areas}, key=len, reverse=True)

    app = json.loads((HERE / 'app_places.json').read_text(encoding='utf-8'))['places'] if (HERE / 'app_places.json').exists() else []
    app_by_gid = {p['gid']: p['id'] for p in app if p.get('gid')}
    brands = [b for b in json.loads((ROOT / 'data' / 'brands.json').read_text(encoding='utf-8'))['brands'] if b.get('category') == 'restaurants']

    # ---- one record per Google place
    files = sorted((pathlib.Path(a.raw) / 'csv').glob('*.csv'))
    seen_rows, places = 0, {}
    for f in files:
        for r in csv.DictReader(open(f, newline='', encoding='utf-8')):
            seen_rows += 1
            pid, title = (r.get('place_id') or '').strip(), clean(r.get('title'))
            if not pid or not title or pid in places:
                continue
            if 'closed' in (r.get('status') or '').lower():
                continue
            lat, lon = fnum(r.get('latitude')), fnum(r.get('longitude'))
            if not lat or not lon:
                continue
            places[pid] = {'pid': pid, 'n': title, 'g': clean(r.get('category')), 'r': round(fnum(r.get('review_rating')), 1),
                           'v': int(fnum(r.get('review_count'))), 'lat': lat, 'lon': lon, 'row': r}

    # ---- area, categories, score
    stats = collections.Counter(rows=seen_rows, places=len(places))
    kept = []
    for p in places.values():
        near = [(km(p['lat'], p['lon'], x['lat'], x['lon']), x) for x in areas]
        near = sorted(((d, x) for d, x in near if d <= x['reach']), key=lambda t: t[0] / t[1]['reach'])
        if not near:
            stats['outside every area'] += 1
            continue
        p['area'] = near[0][1]['slug']
        p['cats'] = categories_of(p['g'], p['n'])
        if not p['cats']:
            stats['not a place to eat'] += 1
            continue
        p['ok'] = p['r'] >= MIN_RATING and p['v'] >= MIN_REVIEWS
        p['score'] = (p['v'] * p['r'] + PRIOR_REVIEWS * PRIOR_RATING) / (p['v'] + PRIOR_REVIEWS)
        p['brand'] = brand_key(p['n'], area_names)
        kept.append(p)
    stats['places to eat inside an area'] = len(kept)
    stats['with the rating and reviews for a list'] = sum(1 for p in kept if p['ok'])

    def ranked(group, limit):
        """Best first, one branch per brand; returns (places, how many branches each brand has)."""
        out, branches = [], collections.Counter(p['brand'] for p in group)
        taken = set()
        for p in sorted(group, key=lambda p: (-p['score'], -p['v'], p['n'])):
            if p['brand'] in taken:
                continue
            taken.add(p['brand'])
            out.append(p)
            if len(out) == limit:
                break
        return out, branches

    cat_order = [c[0] for c in CATEGORIES]
    used = {}

    def lists_for(group, limit):
        lists, numbers = {}, {}
        for c in cat_order:
            members = [p for p in group if c in p['cats']]
            good = [p for p in members if p['ok']]
            top, branches = ranked(good, limit)
            if len(top) < MIN_LIST:
                continue
            lists[c] = [p['pid'] for p in top]
            numbers[c] = {'seen': len(members), 'kept': len({p['brand'] for p in good})}
            for p in top:
                used[p['pid']] = p
                p.setdefault('br', {})
                p['br'][c] = max(p['br'].get(c, 1), branches[p['brand']])
        return lists, numbers

    # An area gets pages once its own searches are in: what spilled over from a neighbour's searches is only part of it.
    collected = {f.stem for f in files}
    # A city with several areas (Cairo, Alexandria) appears once all of them are in: "best in Alexandria" from one
    # district out of seven would be wrong.
    members_of = collections.defaultdict(list)
    for x in areas:
        members_of[x['hub']].append(x['slug'])
    waiting = {hub for hub, slugs in members_of.items() if len(slugs) > 1 and not all(s in collected for s in slugs)}
    out_areas, by_hub = [], collections.defaultdict(list)
    for x in areas:
        if x['slug'] not in collected or x['hub'] in waiting:
            continue
        group = [p for p in kept if p['area'] == x['slug']]
        if sum(1 for p in group if p['ok']) < MIN_AREA:
            continue
        lists, numbers = lists_for(group, LIST_MAX)
        if 'restaurants' not in lists and len(lists) < 2:
            continue
        out_areas.append({k: x[k] for k in ('slug', 'en', 'ar', 'city_en', 'city_ar', 'hub', 'lat', 'lon')} | {'lists': lists, 'numbers': numbers, 'places': len(group)})
        by_hub[x['hub']].append(x['slug'])

    live = {x['slug'] for x in out_areas}
    out_hubs = []
    for hub, members in by_hub.items():
        first = by_slug[members[0]]
        group = [p for p in kept if p['area'] in members]
        rec = {'slug': hub, 'en': first['hub_en'], 'ar': first['hub_ar'], 'areas': members, 'places': len(group), 'city': len(members_of[hub]) > 1}
        if rec['city']:   # a town with one area is its own hub: no second set of lists
            rec['lists'], rec['numbers'] = lists_for(group, HUB_MAX)
        out_hubs.append(rec)
    country_lists, country_numbers = lists_for([p for p in kept if p['area'] in live], HUB_MAX)

    # ---- the places the pages show
    out_places = {}
    for pid, p in used.items():
        r = p['row']
        en, ar, late = hours(r.get('open_hours'))
        rec = {'n': p['n'], 'g': p['g'], 'r': p['r'], 'v': p['v'], 'a': p['area'], 'pid': pid}
        named = [c for c in cat_order if c in p['cats'] and c != 'restaurants']
        rec['c'] = named[:3] or ['restaurants']
        addr = address(r.get('address'), p['n'])
        if addr:
            rec['ad'] = addr
        phone = clean(r.get('phone'))
        if phone:
            rec['ph'], rec['tel'] = phone, tel(phone)
        site = clean(r.get('website'))
        if site.startswith('http') and 'google.' not in site:
            rec['w'] = site
        if en:
            rec['he'], rec['ha'] = en, ar
        if late:
            rec['late'] = 1
        try:   # how many of the reviews are 5 stars, in percent
            per = {int(k): int(v) for k, v in json.loads(r.get('reviews_per_rating') or '{}').items()}
            if sum(per.values()) >= MIN_REVIEWS:
                rec['s5'] = round(100 * per.get(5, 0) / sum(per.values()))
        except (ValueError, TypeError, AttributeError):
            pass
        if pid in app_by_gid:
            rec['app'] = app_by_gid[pid]
        for b in brands:
            if re.match(r'^\W*' + re.escape(b['name']['en'].lower()) + r'(?![a-z0-9])', p['n'].lower()):
                rec['code'] = b['key']
                break
        many = {c: n for c, n in p.get('br', {}).items() if n > 1}
        if many:
            rec['br'] = max(many.values())
        out_places[hashlib.md5(pid.encode()).hexdigest()[:10]] = rec
    short = {rec['pid']: k for k, rec in out_places.items()}

    def shorten(lists):
        return {c: [short[pid] for pid in ids] for c, ids in lists.items()}

    for x in out_areas:
        x['lists'] = shorten(x['lists'])
    for h in out_hubs:
        if 'lists' in h:
            h['lists'] = shorten(h['lists'])
    data = {
        'updated': a.date,
        'rules': {'min_rating': MIN_RATING, 'min_reviews': MIN_REVIEWS, 'min_list': MIN_LIST},
        'categories': [dict(zip(('slug', 'en', 'ar', 'en_best', 'ar_best'), c)) for c in CATEGORIES],
        'country': {'lists': shorten(country_lists), 'numbers': country_numbers, 'places': sum(x['places'] for x in out_areas)},
        'hubs': out_hubs,
        'areas': out_areas,
        'places': out_places,
    }
    pathlib.Path(a.out).write_text(json.dumps(data, ensure_ascii=False, separators=(',', ':'), sort_keys=True) + '\n', encoding='utf-8')

    pages = len(country_lists) + sum(len(h.get('lists', {})) for h in out_hubs) + sum(len(x['lists']) for x in out_areas)
    print(f"{len(files)} area files -> {a.out} ({pathlib.Path(a.out).stat().st_size // 1024} KB)")
    for k, v in stats.items():
        print(f'  {v:6}  {k}')
    print(f"  {len(out_areas):6}  areas with pages (of {len(areas)})")
    if waiting:
        print('          waiting for all their areas: ' + ', '.join(sorted(waiting)))
    print(f"  {len(out_places):6}  places shown on a page")
    print(f"  {pages:6}  pages per language")


if __name__ == '__main__':
    main()
