#!/usr/bin/env python3
"""Adds reviewed places of one area to the Foodidu app through the dashboard API.

    DASHBOARD_API_TOKEN=... python3 tools/places/app_import.py --raw .places-raw --area zamalek \
        --dashboard ~/Documents/GitHub/foodidu-mobile-dashbaord [--env prod] [--apply]

The app's places live in the dashboard's database, not in data/places.json, so
a place on a /best/ page is not in the app until it is created there. This
script creates them with every field of the dashboard's place form filled:
logo, About (Arabic) with its 6 translations, search keywords, the branch
(address, phone, coordinates), opening hours, categories and links.

It reads three files from <raw>/app-import/:
  <area>-candidates.json  the places considered (made from data/places.json)
  <area>-fresh.csv        a fresh scrape of exactly those places: it has the photo
                          (thumbnail), which the slim CSVs in <raw>/csv do not keep
  <area>-links.json       reviewed by hand: {"chosen": [place ids in order],
                          "links": {place id: {instagram, facebook, tiktok, whatsapp,
                          menu, website, order, reservations, phone, ar (the name in the
                          other alphabet, a search keyword), cuisine, more_cats}}}
Without --apply it writes <area>-plan.json and prints it as a table. With
--apply it copies each photo to the dashboard's image storage, creates the
places (no push notification) and writes <area>-created.json, the list to
delete if the import has to be undone.
"""
import argparse
import csv
import json
import os
import pathlib
import sys

csv.field_size_limit(10**9)

AREAS = {  # slug -> the area's name in each language ("in <area>")
    'zamalek': {'ar': 'الزمالك', 'en': 'Zamalek', 'de': 'Zamalek', 'fr': 'Zamalek', 'es': 'Zamalek', 'ru': 'Замалеке', 'zh': '扎马雷克'},
}
# What a place is called in its About text, by cuisine. `cats` are the app's category names it gets
# (the first one is the place's "specialty"); `keys` are extra search keywords.
CUISINES = {
    'restaurant': {'cats': ['Restaurant'], 'keys': ['مطعم'],
                   'ar': 'المطاعم', 'en': 'restaurants', 'de': 'Eines der besten Restaurants', 'ru': 'Один из лучших ресторанов',
                   'fr': "L'un des meilleurs restaurants", 'es': 'Uno de los mejores restaurantes', 'zh': '餐厅'},
    'egyptian': {'cats': ['Egyptian Food', 'Restaurant'], 'keys': ['أكل مصري', 'مصري', 'Egyptian'],
                 'ar': 'مطاعم الأكل المصري', 'en': 'Egyptian food restaurants', 'de': 'Eines der besten ägyptischen Restaurants',
                 'ru': 'Один из лучших ресторанов египетской кухни', 'fr': "L'un des meilleurs restaurants égyptiens",
                 'es': 'Uno de los mejores restaurantes de comida egipcia', 'zh': '埃及菜餐厅'},
    'fteer': {'cats': ['Fteer', 'Egyptian Food', 'Restaurant'], 'keys': ['فطير', 'فطاير', 'Feteer'],
              'ar': 'محلات الفطير', 'en': 'feteer (Egyptian pie) shops', 'de': 'Eine der besten Adressen für Feteer (ägyptische Pasteten)',
              'ru': 'Одно из лучших мест с фетиром (египетскими пирогами)', 'fr': "L'une des meilleures adresses de feteer (feuilleté égyptien)",
              'es': 'Uno de los mejores lugares de feteer (hojaldre egipcio)', 'zh': '埃及千层饼（Feteer）店'},
    'fast-food': {'cats': ['Fast Food', 'Restaurant'], 'keys': ['وجبات سريعة', 'ساندوتشات'],
                  'ar': 'مطاعم الوجبات السريعة', 'en': 'fast food places', 'de': 'Eines der besten Fast-Food-Restaurants',
                  'ru': 'Одно из лучших мест с фастфудом', 'fr': "L'une des meilleures adresses de fast-food",
                  'es': 'Uno de los mejores lugares de comida rápida', 'zh': '快餐店'},
    'burger': {'cats': ['Burger', 'Restaurant'], 'keys': ['برجر', 'Burgers'],
               'ar': 'أماكن البرجر', 'en': 'burger spots', 'de': 'Eine der besten Burger-Adressen', 'ru': 'Одно из лучших мест с бургерами',
               'fr': "L'une des meilleures adresses de burgers", 'es': 'Uno de los mejores lugares de hamburguesas', 'zh': '汉堡店'},
    'seafood': {'cats': ['Seafood', 'Restaurant'], 'keys': ['مأكولات بحرية', 'سمك', 'Fish'],
                'ar': 'مطاعم المأكولات البحرية', 'en': 'seafood restaurants', 'de': 'Eines der besten Fischrestaurants',
                'ru': 'Один из лучших ресторанов морепродуктов', 'fr': "L'un des meilleurs restaurants de fruits de mer",
                'es': 'Uno de los mejores restaurantes de mariscos', 'zh': '海鲜餐厅'},
    'italian': {'cats': ['Pasta', 'Restaurant'], 'keys': ['إيطالي', 'Italian', 'باستا'],
                'ar': 'المطاعم الإيطالية', 'en': 'Italian restaurants', 'de': 'Eines der besten italienischen Restaurants',
                'ru': 'Один из лучших итальянских ресторанов', 'fr': "L'un des meilleurs restaurants italiens",
                'es': 'Uno de los mejores restaurantes italianos', 'zh': '意大利餐厅'},
    'lebanese': {'cats': ['Restaurant'], 'keys': ['لبناني', 'Lebanese'],
                 'ar': 'المطاعم اللبنانية', 'en': 'Lebanese restaurants', 'de': 'Eines der besten libanesischen Restaurants',
                 'ru': 'Один из лучших ливанских ресторанов', 'fr': "L'un des meilleurs restaurants libanais",
                 'es': 'Uno de los mejores restaurantes libaneses', 'zh': '黎巴嫩餐厅'},
    'syrian': {'cats': ['Restaurant'], 'keys': ['سوري', 'Syrian'],
               'ar': 'المطاعم السورية', 'en': 'Syrian restaurants', 'de': 'Eines der besten syrischen Restaurants',
               'ru': 'Один из лучших сирийских ресторанов', 'fr': "L'un des meilleurs restaurants syriens",
               'es': 'Uno de los mejores restaurantes sirios', 'zh': '叙利亚餐厅'},
    'greek': {'cats': ['Restaurant'], 'keys': ['يوناني', 'Greek'],
              'ar': 'المطاعم اليونانية', 'en': 'Greek restaurants', 'de': 'Eines der besten griechischen Restaurants',
              'ru': 'Один из лучших греческих ресторанов', 'fr': "L'un des meilleurs restaurants grecs",
              'es': 'Uno de los mejores restaurantes griegos', 'zh': '希腊餐厅'},
    'yemeni': {'cats': ['Restaurant'], 'keys': ['يمني', 'Yemeni'],
               'ar': 'المطاعم اليمنية', 'en': 'Yemeni restaurants', 'de': 'Eines der besten jemenitischen Restaurants',
               'ru': 'Один из лучших йеменских ресторанов', 'fr': "L'un des meilleurs restaurants yéménites",
               'es': 'Uno de los mejores restaurantes yemeníes', 'zh': '也门餐厅'},
    'cafe': {'cats': ['Coffee shop'], 'keys': ['كافيه', 'قهوة', 'Coffee', 'Cafe'],
             'ar': 'الكافيهات', 'en': 'coffee shops', 'de': 'Eines der besten Cafés', 'ru': 'Одна из лучших кофеен',
             'fr': "L'un des meilleurs cafés", 'es': 'Una de las mejores cafeterías', 'zh': '咖啡店'},
    'dessert': {'cats': ['Dessert', 'Dessert shop'], 'keys': ['حلويات', 'Desserts'],
                'ar': 'محلات الحلويات', 'en': 'dessert shops', 'de': 'Eine der besten Konditoreien', 'ru': 'Одна из лучших кондитерских',
                'fr': "L'une des meilleures pâtisseries", 'es': 'Una de las mejores pastelerías', 'zh': '甜品店'},
    'bakery': {'cats': ['Bakery', 'Dessert', 'Dessert shop'], 'keys': ['مخبوزات', 'حلويات', 'Bakery'],
               'ar': 'المخابز', 'en': 'bakeries', 'de': 'Eine der besten Bäckereien', 'ru': 'Одна из лучших пекарен',
               'fr': "L'une des meilleures boulangeries", 'es': 'Una de las mejores panaderías', 'zh': '面包店'},
}
# Google's category text -> cuisine, first match wins. A place can name its own in links.json ("cuisine").
GOOGLE_CUISINE = [
    ('egyptian', 'egyptian'), ('hamburger', 'burger'), ('burger', 'burger'), ('seafood', 'seafood'), ('fish', 'seafood'),
    ('italian', 'italian'), ('lebanese', 'lebanese'), ('syrian', 'syrian'), ('greek', 'greek'), ('yemeni', 'yemeni'),
    ('fast food', 'fast-food'), ('coffee', 'cafe'), ('cafe', 'cafe'), ('bakery', 'bakery'), ('pastry', 'dessert'),
    ('dessert', 'dessert'), ('donut', 'dessert'), ('patisserie', 'dessert'),
]
LINK_KEYS = ['website', 'menu', 'facebook', 'instagram', 'tiktok', 'whatsAapp', 'order', 'reservations']


def grouped(n, sep):
    return f'{n:,}'.replace(',', sep)


def about_texts(cuisine, area, rating, reviews):
    """The About text in Arabic and its translations, in the wording the app's other places use."""
    c, a = CUISINES[cuisine], AREAS[area]
    dot, comma = f'{rating:.1f}', f'{rating:.1f}'.replace('.', ',')
    ru_reviews = 'отзыва' if reviews % 10 == 1 and reviews % 100 != 11 else 'отзывов'
    ar = f"من أفضل {c['ar']} في {a['ar']} حسب تقييمات جوجل: {dot} من 5 بناءً على {grouped(reviews, '٬')} تقييم."
    return ar, {
        'en': f"One of the best {c['en']} in {a['en']} according to Google reviews: {dot} out of 5 from {grouped(reviews, ',')} reviews.",
        'de': f"{c['de']} in {a['de']} laut Google-Bewertungen: {comma} von 5 bei {grouped(reviews, '.')} Bewertungen.",
        'ru': f"{c['ru']} в {a['ru']} по оценкам Google: {comma} из 5 на основе {grouped(reviews, ' ')} {ru_reviews}.",
        'fr': f"{c['fr']} à {a['fr']} selon les notes Google : {comma} sur 5 d'après {grouped(reviews, ' ')} avis.",
        'es': f"{c['es']} de {a['es']} según las reseñas de Google: {dot} de 5, con base en {grouped(reviews, ',')} reseñas.",
        'zh': f"据 Google 评价，{a['zh']}最佳{c['zh']}之一：评分 {dot}（满分 5 分），共 {grouped(reviews, ',')} 条评价。",
    }


def cuisine_of(google_category, kind):
    low = (google_category or '').lower()
    for needle, cuisine in GOOGLE_CUISINE:
        if needle in low:
            return cuisine
    return {'cafe': 'cafe', 'dessert': 'dessert'}.get(kind, 'restaurant')


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--raw', required=True)
    ap.add_argument('--area', required=True)
    ap.add_argument('--dashboard', required=True, help="the dashboard repository (its scripts/google-maps has the API helpers)")
    ap.add_argument('--api', default='http://localhost:3100')
    ap.add_argument('--env', default='prod')
    ap.add_argument('--apply', action='store_true')
    a = ap.parse_args()
    token = os.environ.get('DASHBOARD_API_TOKEN', '')
    if not token:
        raise SystemExit('DASHBOARD_API_TOKEN is not set (it is in the dashboard .env)')
    sys.path.insert(0, str(pathlib.Path(a.dashboard).expanduser() / 'scripts' / 'google-maps'))
    from hours import working_hours
    from import_places import abs_url, api, norm_name, rehost_photo

    work = pathlib.Path(a.raw) / 'app-import'
    candidates = {c['pid']: c for c in json.loads((work / f'{a.area}-candidates.json').read_text(encoding='utf-8'))}
    reviewed = json.loads((work / f'{a.area}-links.json').read_text(encoding='utf-8'))
    fresh = {}
    with open(work / f'{a.area}-fresh.csv', newline='', encoding='utf-8') as f:
        for r in csv.DictReader(f):
            if (r.get('place_id') or '').strip():
                fresh.setdefault(r['place_id'].strip(), r)

    cats = {c['name']: c['id'] for c in api(a.api, token, a.env, 'GET', '/categories?limit=300')['items']}
    existing = api(a.api, token, a.env, 'GET', '/places?limit=500')['items']
    taken_names = {norm_name(p.get('place_name', '')) for p in existing}
    taken_gids = {p.get('google_place_id') for p in existing if p.get('google_place_id')}

    plan, skipped = [], []
    for pid in reviewed['chosen']:
        c, extra = candidates[pid], reviewed['links'].get(pid, {})
        row = dict(c['row'])
        row.update({k: v for k, v in (fresh.get(pid) or {}).items() if (v or '').strip()})   # the fresh scrape wins
        name = (row.get('title') or c['name']).strip()
        key = norm_name(name)
        if pid in taken_gids or any(t and (key == t or key.startswith(t + ' ')) for t in taken_names):
            skipped.append((name, 'already in the app'))
            continue
        hours = working_hours(row.get('open_hours'))
        if not hours:
            skipped.append((name, 'no opening hours on Google'))
            continue
        photo = abs_url((row.get('thumbnail') or '').strip())
        if not photo:
            skipped.append((name, 'no photo'))
            continue
        cuisine = extra.get('cuisine') or cuisine_of(row.get('category'), c['kind'])
        cat_names = list(dict.fromkeys(CUISINES[cuisine]['cats'] + extra.get('more_cats', [])))
        missing = [n for n in cat_names if n not in cats]
        if missing:
            raise SystemExit(f'{name}: categories missing in {a.env}: {missing}')
        rating, reviews = float(row.get('review_rating') or c['rating']), int(float(row.get('review_count') or c['reviews']))
        ar, translations = about_texts(cuisine, a.area, rating, reviews)
        links = {}
        site = (extra['website'] if 'website' in extra else row.get('website') or '').strip()
        if site and not any(s in site for s in ('facebook.com', 'instagram.com', 'tiktok.com')):
            links['website'] = site
        for k in ('menu', 'facebook', 'instagram', 'tiktok', 'order', 'reservations'):
            if extra.get(k):
                links[k] = extra[k]
        if extra.get('whatsapp'):
            links['whatsAapp'] = extra['whatsapp']   # the app's own spelling of this key
        keys = list(dict.fromkeys([AREAS[a.area]['en']] + ([extra['ar']] if extra.get('ar') else []) + CUISINES[cuisine]['keys']))
        payload = {
            'place_name': name[:120],
            'description': ar,
            'translations': {lang: {'description': text} for lang, text in translations.items()},
            'imageurl': photo,
            'place_search_keys': keys,
            'locations': [{'name': AREAS[a.area]['ar'], 'address': (row.get('address') or '').strip(),
                           'latitude': (row.get('latitude') or '').strip(), 'longitude': (row.get('longitude') or '').strip(),
                           'phone': (extra.get('phone') or row.get('phone') or '').strip()}],   # Google writes a hotline as 02xxxxx
            'working_hours': hours,
            'category_ids': [cats[n] for n in cat_names],
            'social_links': links,
            'is_active': True,
            'google_rating': round(rating, 1),
            'google_reviews_count': reviews,
            'google_maps_url': (row.get('link') or '').strip()[:2000],
            'google_place_id': pid[:120],
        }
        empty = [k for k in ('website', 'menu', 'facebook', 'instagram', 'tiktok', 'whatsAapp') if not links.get(k)]
        if not payload['locations'][0]['phone']:
            empty.append('phone')
        plan.append({'cuisine': cuisine, 'categories': cat_names, 'empty': empty, 'payload': payload})

    (work / f'{a.area}-plan.json').write_text(json.dumps({'plan': plan, 'skipped': skipped}, ensure_ascii=False, indent=1), encoding='utf-8')
    for i, item in enumerate(plan, 1):
        p = item['payload']
        print(f"{i:2d}. {p['place_name'][:40]:40s} {p['google_rating']} ({p['google_reviews_count']}) | {', '.join(item['categories'])}"
              f" | {len(p['working_hours'])} days | links: {', '.join(k for k in LINK_KEYS if p['social_links'].get(k)) or '-'}"
              f" | empty: {', '.join(item['empty']) or 'none'}")
    for name, why in skipped:
        print(f'  skipped: {name} ({why})')
    if not a.apply:
        print(f'dry run: {len(plan)} places to create in {a.env}; see {work}/{a.area}-plan.json (add --apply to create)')
        return

    created_file = work / f'{a.area}-created.json'
    created = json.loads(created_file.read_text(encoding='utf-8')) if created_file.exists() else []
    done = {c['google_place_id'] for c in created}
    for i, item in enumerate(plan, 1):
        p = item['payload']
        if p['google_place_id'] in done:
            continue
        hosted = rehost_photo(a.api, token, a.env, p['imageurl'])
        if not hosted:
            print(f"{i:2d}. NOT created, the photo could not be copied: {p['place_name']}")
            continue
        p['imageurl'] = hosted
        res = api(a.api, token, a.env, 'POST', '/places', p)   # no ?notify=true: users get no push for these
        created.append({'id': res['item']['id'], 'name': p['place_name'], 'google_place_id': p['google_place_id']})
        created_file.write_text(json.dumps(created, ensure_ascii=False, indent=1), encoding='utf-8')
        print(f"{i:2d}. created {res['item']['id']} {p['place_name']}")
    print(f'{len(created)} places of {a.area} are in {a.env}; the list is in {created_file}')


if __name__ == '__main__':
    main()
