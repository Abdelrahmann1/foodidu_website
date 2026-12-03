#!/usr/bin/env python3
"""Adds the chosen places of one area to the Foodidu app through the dashboard API.

    DASHBOARD_API_TOKEN=... python3 tools/places/app_import.py --raw .places-raw --area zamalek \
        --dashboard ~/Documents/GitHub/foodidu-mobile-dashbaord [--env prod] [--apply]

The app's places live in the dashboard's database, not in data/places.json, so
a place on a /best/ page is not in the app until it is created there. This
script creates them with every field of the dashboard's place form filled:
logo, About (Arabic) with its 6 translations, search keywords, the branch
(address, phone, coordinates), opening hours, categories and links.

It reads three files from <raw>/app-import/:
  <area>-candidates.json  the places considered (app_pick.py). An entry marked "branch" is not
                          created: its address is added to the card of the place it is a branch of
  <area>-fresh.csv        a fresh scrape of exactly those places (app_photos.py): it has the photo
                          (thumbnail), which the slim CSVs in <raw>/csv do not keep
  <area>-links.json       {"chosen": [place ids in order], "links": {place id: {instagram,
                          facebook, tiktok, whatsapp, menu, website, order, reservations, phone,
                          name (the card's name when Google's carries a branch), ar (the name in
                          the other alphabet, a search keyword), cuisine, more_cats}}}
                          (app_links.py, or written by hand)
Without --apply it writes <area>-plan.json and prints it as a table. With
--apply it copies each photo to the dashboard's image storage, creates the
places (no push notification), adds the branches and writes <area>-created.json,
the list to delete if the import has to be undone.

The released app shows 500 places at most, so --max-total (450) stops the import
before the app's list is full.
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

# slug -> (Arabic name, English name, "in <area>" in English, German, Russian, French, Spanish, Chinese name)
AREAS = {
    'maadi': ('المعادي', 'Maadi', 'in Maadi', 'in Maadi', 'в Маади', 'à Maadi', 'de Maadi', '马阿迪'),
    'zahraa-el-maadi': ('زهراء المعادي', 'Zahraa El Maadi', 'in Zahraa El Maadi', 'in Zahraa El Maadi', 'в Захраа-эль-Маади',
                        'à Zahraa El Maadi', 'de Zahraa El Maadi', '扎赫拉马阿迪'),
    'zamalek': ('الزمالك', 'Zamalek', 'in Zamalek', 'in Zamalek', 'в Замалеке', 'à Zamalek', 'de Zamalek', '扎马雷克'),
    'downtown': ('وسط البلد', 'Downtown Cairo', 'in Downtown Cairo', 'in der Innenstadt von Kairo', 'в центре Каира',
                 'dans le centre-ville du Caire', 'del centro de El Cairo', '开罗市中心'),
    'garden-city': ('جاردن سيتي', 'Garden City', 'in Garden City', 'in Garden City', 'в Гарден-Сити', 'à Garden City', 'de Garden City', '花园城'),
    'manial': ('المنيل', 'El Manial', 'in El Manial', 'in El Manial', 'в Эль-Маньяле', 'à El Manial', 'de El Manial', '马尼亚尔'),
    'heliopolis': ('مصر الجديدة', 'Heliopolis', 'in Heliopolis', 'in Heliopolis', 'в Гелиополисе', 'à Héliopolis', 'de Heliópolis', '赫利奥波利斯'),
    'sheraton': ('شيراتون', 'Sheraton Heliopolis', 'in Sheraton Heliopolis', 'in Sheraton Heliopolis', 'в районе Шератон (Гелиополис)',
                 'à Sheraton Héliopolis', 'de Sheraton Heliópolis', '赫利奥波利斯喜来登区'),
    'el-nozha': ('النزهة', 'El Nozha', 'in El Nozha', 'in El Nozha', 'в Эн-Нузхе', 'à El Nozha', 'de El Nozha', '努兹哈'),
    'nasr-city': ('مدينة نصر', 'Nasr City', 'in Nasr City', 'in Nasr City', 'в Наср-Сити', 'à Nasr City', 'de Nasr City', '纳赛尔城'),
    'fifth-settlement': ('التجمع الخامس', 'Fifth Settlement', 'in the Fifth Settlement', 'im Fifth Settlement (Neu-Kairo)',
                         'в Пятом поселении (Новый Каир)', 'au Fifth Settlement (Nouveau Caire)', 'del Quinto Asentamiento (Nuevo Cairo)',
                         '新开罗第五居民区'),
    'first-settlement': ('التجمع الأول', 'First Settlement', 'in the First Settlement', 'im First Settlement (Neu-Kairo)',
                         'в Первом поселении (Новый Каир)', 'au First Settlement (Nouveau Caire)', 'del Primer Asentamiento (Nuevo Cairo)',
                         '新开罗第一居民区'),
    'rehab': ('الرحاب', 'Rehab City', 'in Rehab City', 'in Rehab City', 'в Рехаб-Сити', 'à Rehab City', 'de Rehab City', '拉哈布城'),
    'madinaty': ('مدينتي', 'Madinaty', 'in Madinaty', 'in Madinaty', 'в Мадинати', 'à Madinaty', 'de Madinaty', '马迪纳提'),
    'shorouk': ('الشروق', 'El Shorouk', 'in El Shorouk', 'in El Shorouk', 'в Эш-Шуруке', 'à El Shorouk', 'de El Shorouk', '舒鲁克'),
    'obour': ('العبور', 'El Obour', 'in El Obour', 'in El Obour', 'в Эль-Обуре', 'à El Obour', 'de El Obour', '奥布尔'),
    'mokattam': ('المقطم', 'Mokattam', 'in Mokattam', 'in Mokattam', 'в Мокаттаме', 'à Mokattam', 'de Mokattam', '穆卡塔姆'),
    'katameya': ('القطامية', 'Katameya', 'in Katameya', 'in Katameya', 'в Катамее', 'à Katameya', 'de Katameya', '卡塔梅亚'),
    'shubra': ('شبرا', 'Shubra', 'in Shubra', 'in Shubra', 'в Шубре', 'à Shubra', 'de Shubra', '舒布拉'),
    'abbassia': ('العباسية', 'Abbassia', 'in Abbassia', 'in Abbassia', 'в Аббасии', 'à Abbassia', 'de Abbassia', '阿巴西亚'),
    'ain-shams': ('عين شمس', 'Ain Shams', 'in Ain Shams', 'in Ain Shams', 'в Айн-Шамсе', 'à Ain Shams', 'de Ain Shams', '艾因夏姆斯'),
    'helwan': ('حلوان', 'Helwan', 'in Helwan', 'in Helwan', 'в Хелуане', 'à Helwan', 'de Helwan', '赫勒万'),
    'mohandessin': ('المهندسين', 'Mohandessin', 'in Mohandessin', 'in Mohandessin', 'в Мохандесине', 'à Mohandessin', 'de Mohandessin', '穆罕德辛'),
    'dokki': ('الدقي', 'Dokki', 'in Dokki', 'in Dokki', 'в Докки', 'à Dokki', 'de Dokki', '杜基'),
    'agouza': ('العجوزة', 'Agouza', 'in Agouza', 'in Agouza', 'в Агузе', 'à Agouza', 'de Agouza', '阿古扎'),
    'haram': ('الهرم', 'Haram', 'in Haram', 'in Haram', 'в Эль-Хараме', 'à Haram', 'de Haram', '哈拉姆（金字塔区）'),
    'faisal': ('فيصل', 'Faisal', 'in Faisal', 'in Faisal', 'в Фейсале', 'à Faisal', 'de Faisal', '费萨尔'),
    'hadayek-el-ahram': ('حدائق الأهرام', 'Hadayek El Ahram', 'in Hadayek El Ahram', 'in Hadayek El Ahram', 'в Хадаек-эль-Ахраме',
                         'à Hadayek El Ahram', 'de Hadayek El Ahram', '金字塔花园区'),
    'imbaba': ('إمبابة', 'Imbaba', 'in Imbaba', 'in Imbaba', 'в Имбабе', 'à Imbaba', 'de Imbaba', '因巴巴'),
    'sheikh-zayed': ('الشيخ زايد', 'Sheikh Zayed', 'in Sheikh Zayed', 'in Sheikh Zayed', 'в Шейх-Зайде', 'à Sheikh Zayed', 'de Sheikh Zayed', '谢赫扎耶德'),
    '6th-of-october': ('السادس من أكتوبر', '6th of October', 'in 6th of October City', 'in der Stadt des 6. Oktober', 'в городе 6 Октября',
                       'dans la ville du 6 Octobre', 'de la Ciudad 6 de Octubre', '十月六日城'),
}


def national(ar, en, de, ru, fr, es, zh, keys, cats=('Restaurant',)):
    """A cuisine named after a country: "Turkish restaurants" in every language."""
    return {'cats': list(cats), 'keys': keys, 'ar': f'المطاعم {ar}', 'en': f'{en} restaurants', 'de': f'Eines der besten {de} Restaurants',
            'ru': f'Один из лучших {ru} ресторанов', 'fr': f"L'un des meilleurs restaurants {fr}",
            'es': f'Uno de los mejores restaurantes {es}', 'zh': f'{zh}餐厅'}


# What a place is called in its About text, by cuisine. `cats` are the app's category names it gets
# (the first one is the place's "specialty"); `keys` are extra search keywords.
CUISINES = {
    'restaurant': {'cats': ['Restaurant'], 'keys': ['مطعم'],
                   'ar': 'المطاعم', 'en': 'restaurants', 'de': 'Eines der besten Restaurants', 'ru': 'Один из лучших ресторанов',
                   'fr': "L'un des meilleurs restaurants", 'es': 'Uno de los mejores restaurantes', 'zh': '餐厅'},
    'fine-dining': {'cats': ['Fine Dining', 'Restaurant'], 'keys': ['مطعم', 'Fine Dining'],
                    'ar': 'مطاعم الفاين داينينج', 'en': 'fine dining restaurants', 'de': 'Eines der besten Fine-Dining-Restaurants',
                    'ru': 'Один из лучших ресторанов высокой кухни', 'fr': "L'un des meilleurs restaurants gastronomiques",
                    'es': 'Uno de los mejores restaurantes de alta cocina', 'zh': '高级餐厅'},
    'egyptian': {'cats': ['Egyptian Food', 'Restaurant'], 'keys': ['أكل مصري', 'مصري', 'Egyptian'],
                 'ar': 'مطاعم الأكل المصري', 'en': 'Egyptian food restaurants', 'de': 'Eines der besten ägyptischen Restaurants',
                 'ru': 'Один из лучших ресторанов египетской кухни', 'fr': "L'un des meilleurs restaurants égyptiens",
                 'es': 'Uno de los mejores restaurantes de comida egipcia', 'zh': '埃及菜餐厅'},
    'koshary': {'cats': ['Koshary', 'Egyptian Food', 'Restaurant'], 'keys': ['كشري', 'Koshary'],
                'ar': 'محلات الكشري', 'en': 'koshary places', 'de': 'Eine der besten Adressen für Koshari',
                'ru': 'Одно из лучших мест с кошари', 'fr': "L'une des meilleures adresses de koshari",
                'es': 'Uno de los mejores lugares de koshari', 'zh': '库莎丽（Koshary）店'},
    'falafel': {'cats': ['Egyptian Food', 'Fast Food', 'Restaurant'], 'keys': ['فول', 'فلافل', 'طعمية', 'Falafel'],
                'ar': 'مطاعم الفول والفلافل', 'en': 'foul and falafel places', 'de': 'Eine der besten Adressen für Falafel',
                'ru': 'Одно из лучших мест с фалафелем', 'fr': "L'une des meilleures adresses de falafel",
                'es': 'Uno de los mejores lugares de falafel', 'zh': '法拉费店'},
    'fteer': {'cats': ['Fteer', 'Egyptian Food', 'Restaurant'], 'keys': ['فطير', 'فطاير', 'Feteer'],
              'ar': 'محلات الفطير', 'en': 'feteer (Egyptian pie) shops', 'de': 'Eine der besten Adressen für Feteer (ägyptische Pasteten)',
              'ru': 'Одно из лучших мест с фетиром (египетскими пирогами)', 'fr': "L'une des meilleures adresses de feteer (feuilleté égyptien)",
              'es': 'Uno de los mejores lugares de feteer (hojaldre egipcio)', 'zh': '埃及千层饼（Feteer）店'},
    'grills': {'cats': ['MEAT & BBQ', 'Restaurant'], 'keys': ['مشويات', 'كباب', 'كفتة', 'Grill', 'BBQ'],
               'ar': 'مطاعم المشويات', 'en': 'grill restaurants', 'de': 'Eines der besten Grillrestaurants',
               'ru': 'Один из лучших ресторанов с блюдами на гриле', 'fr': "L'un des meilleurs restaurants de grillades",
               'es': 'Uno de los mejores restaurantes de parrilla', 'zh': '烧烤餐厅'},
    'chicken': {'cats': ['Chicken-Based', 'Restaurant'], 'keys': ['فراخ', 'دجاج', 'Chicken'],
                'ar': 'مطاعم الفراخ', 'en': 'chicken restaurants', 'de': 'Eines der besten Hähnchen-Restaurants',
                'ru': 'Один из лучших ресторанов с блюдами из курицы', 'fr': "L'un des meilleurs restaurants de poulet",
                'es': 'Uno de los mejores restaurantes de pollo', 'zh': '鸡肉餐厅'},
    'fried-chicken': {'cats': ['Chicken-Based', 'Fast Food', 'Restaurant'], 'keys': ['فرايد تشيكن', 'فراخ مقلية', 'Fried Chicken'],
                      'ar': 'مطاعم الفرايد تشيكن', 'en': 'fried chicken places', 'de': 'Eine der besten Adressen für Fried Chicken',
                      'ru': 'Одно из лучших мест с жареной курицей', 'fr': "L'une des meilleures adresses de poulet frit",
                      'es': 'Uno de los mejores lugares de pollo frito', 'zh': '炸鸡店'},
    'fast-food': {'cats': ['Fast Food', 'Restaurant'], 'keys': ['وجبات سريعة', 'ساندوتشات'],
                  'ar': 'مطاعم الوجبات السريعة', 'en': 'fast food places', 'de': 'Eines der besten Fast-Food-Restaurants',
                  'ru': 'Одно из лучших мест с фастфудом', 'fr': "L'une des meilleures adresses de fast-food",
                  'es': 'Uno de los mejores lugares de comida rápida', 'zh': '快餐店'},
    'shawarma': {'cats': ['Fast Food', 'Restaurant'], 'keys': ['شاورما', 'Shawarma'],
                 'ar': 'مطاعم الشاورما', 'en': 'shawarma places', 'de': 'Eine der besten Adressen für Schawarma',
                 'ru': 'Одно из лучших мест с шаурмой', 'fr': "L'une des meilleures adresses de shawarma",
                 'es': 'Uno de los mejores lugares de shawarma', 'zh': '沙威玛店'},
    'crepe': {'cats': ['Fast Food', 'Restaurant'], 'keys': ['كريب', 'Crepe'],
              'ar': 'محلات الكريب', 'en': 'crepe places', 'de': 'Eine der besten Crêperien', 'ru': 'Одна из лучших блинных',
              'fr': "L'une des meilleures crêperies", 'es': 'Una de las mejores creperías', 'zh': '可丽饼店'},
    'burger': {'cats': ['Burger', 'Restaurant'], 'keys': ['برجر', 'Burgers'],
               'ar': 'أماكن البرجر', 'en': 'burger spots', 'de': 'Eine der besten Burger-Adressen', 'ru': 'Одно из лучших мест с бургерами',
               'fr': "L'une des meilleures adresses de burgers", 'es': 'Uno de los mejores lugares de hamburguesas', 'zh': '汉堡店'},
    'pizza': {'cats': ['Pizza', 'Restaurant'], 'keys': ['بيتزا', 'Pizza'],
              'ar': 'مطاعم البيتزا', 'en': 'pizza places', 'de': 'Eine der besten Pizzerien', 'ru': 'Одна из лучших пиццерий',
              'fr': "L'une des meilleures pizzerias", 'es': 'Una de las mejores pizzerías', 'zh': '披萨店'},
    'seafood': {'cats': ['Seafood', 'Restaurant'], 'keys': ['مأكولات بحرية', 'سمك', 'Fish'],
                'ar': 'مطاعم المأكولات البحرية', 'en': 'seafood restaurants', 'de': 'Eines der besten Fischrestaurants',
                'ru': 'Один из лучших ресторанов морепродуктов', 'fr': "L'un des meilleurs restaurants de fruits de mer",
                'es': 'Uno de los mejores restaurantes de mariscos', 'zh': '海鲜餐厅'},
    'sushi': {'cats': ['Sushi', 'Asian Cuisine', 'Restaurant'], 'keys': ['سوشي', 'Sushi'],
              'ar': 'مطاعم السوشي', 'en': 'sushi restaurants', 'de': 'Eines der besten Sushi-Restaurants',
              'ru': 'Один из лучших суши-ресторанов', 'fr': "L'un des meilleurs restaurants de sushi",
              'es': 'Uno de los mejores restaurantes de sushi', 'zh': '寿司店'},
    'japanese': national('اليابانية', 'Japanese', 'japanischen', 'японских', 'japonais', 'japoneses', '日本',
                         ['ياباني', 'سوشي', 'Japanese', 'Sushi'], ('Sushi', 'Asian Cuisine', 'Restaurant')),
    'asian': {'cats': ['Asian Cuisine', 'Restaurant'], 'keys': ['آسيوي', 'Asian'],
              'ar': 'المطاعم الآسيوية', 'en': 'Asian restaurants', 'de': 'Eines der besten asiatischen Restaurants',
              'ru': 'Один из лучших ресторанов азиатской кухни', 'fr': "L'un des meilleurs restaurants asiatiques",
              'es': 'Uno de los mejores restaurantes asiáticos', 'zh': '亚洲餐厅'},
    'chinese': national('الصينية', 'Chinese', 'chinesischen', 'китайских', 'chinois', 'chinos', '中', ['صيني', 'Chinese'], ('Asian Cuisine', 'Restaurant')),
    'thai': national('التايلاندية', 'Thai', 'thailändischen', 'тайских', 'thaïlandais', 'tailandeses', '泰国', ['تايلاندي', 'Thai'], ('Asian Cuisine', 'Restaurant')),
    'vietnamese': national('الفيتنامية', 'Vietnamese', 'vietnamesischen', 'вьетнамских', 'vietnamiens', 'vietnamitas', '越南',
                           ['فيتنامي', 'Vietnamese'], ('Asian Cuisine', 'Restaurant')),
    'indian': national('الهندية', 'Indian', 'indischen', 'индийских', 'indiens', 'indios', '印度', ['هندي', 'Indian'], ('Indian Cuisine', 'Restaurant')),
    'italian': national('الإيطالية', 'Italian', 'italienischen', 'итальянских', 'italiens', 'italianos', '意大利',
                        ['إيطالي', 'Italian', 'باستا'], ('Pasta', 'Restaurant')),
    'lebanese': national('اللبنانية', 'Lebanese', 'libanesischen', 'ливанских', 'libanais', 'libaneses', '黎巴嫩', ['لبناني', 'Lebanese']),
    'syrian': national('السورية', 'Syrian', 'syrischen', 'сирийских', 'syriens', 'sirios', '叙利亚', ['سوري', 'Syrian']),
    'greek': national('اليونانية', 'Greek', 'griechischen', 'греческих', 'grecs', 'griegos', '希腊', ['يوناني', 'Greek']),
    'yemeni': national('اليمنية', 'Yemeni', 'jemenitischen', 'йеменских', 'yéménites', 'yemeníes', '也门', ['يمني', 'مندي', 'Yemeni']),
    'turkish': national('التركية', 'Turkish', 'türkischen', 'турецких', 'turcs', 'turcos', '土耳其', ['تركي', 'Turkish']),
    'french': national('الفرنسية', 'French', 'französischen', 'французских', 'français', 'franceses', '法国', ['فرنسي', 'French']),
    'american': national('الأمريكية', 'American', 'amerikanischen', 'американских', 'américains', 'estadounidenses', '美式', ['أمريكي', 'American']),
    'moroccan': national('المغربية', 'Moroccan', 'marokkanischen', 'марокканских', 'marocains', 'marroquíes', '摩洛哥', ['مغربي', 'Moroccan']),
    'ethiopian': national('الإثيوبية', 'Ethiopian', 'äthiopischen', 'эфиопских', 'éthiopiens', 'etíopes', '埃塞俄比亚', ['إثيوبي', 'Ethiopian']),
    'cafe': {'cats': ['Coffee shop'], 'keys': ['كافيه', 'قهوة', 'Coffee', 'Cafe'],
             'ar': 'الكافيهات', 'en': 'coffee shops', 'de': 'Eines der besten Cafés', 'ru': 'Одна из лучших кофеен',
             'fr': "L'un des meilleurs cafés", 'es': 'Una de las mejores cafeterías', 'zh': '咖啡店'},
    'dessert': {'cats': ['Dessert', 'Dessert shop'], 'keys': ['حلويات', 'Desserts'],
                'ar': 'محلات الحلويات', 'en': 'dessert shops', 'de': 'Eine der besten Konditoreien', 'ru': 'Одна из лучших кондитерских',
                'fr': "L'une des meilleures pâtisseries", 'es': 'Una de las mejores pastelerías', 'zh': '甜品店'},
    'ice-cream': {'cats': ['Dessert', 'Dessert shop'], 'keys': ['آيس كريم', 'Ice Cream'],
                  'ar': 'محلات الآيس كريم', 'en': 'ice cream shops', 'de': 'Eine der besten Eisdielen', 'ru': 'Одно из лучших кафе-мороженых',
                  'fr': "L'un des meilleurs glaciers", 'es': 'Una de las mejores heladerías', 'zh': '冰淇淋店'},
    'juice': {'cats': ['Juices & Smoothies'], 'keys': ['عصير', 'عصائر', 'Juice'],
              'ar': 'محلات العصائر', 'en': 'juice bars', 'de': 'Eine der besten Saftbars', 'ru': 'Один из лучших фреш-баров',
              'fr': "L'un des meilleurs bars à jus", 'es': 'Uno de los mejores bares de jugos', 'zh': '果汁店'},
    'bakery': {'cats': ['Bakery', 'Dessert', 'Dessert shop'], 'keys': ['مخبوزات', 'حلويات', 'Bakery'],
               'ar': 'المخابز', 'en': 'bakeries', 'de': 'Eine der besten Bäckereien', 'ru': 'Одна из лучших пекарен',
               'fr': "L'une des meilleures boulangeries", 'es': 'Una de las mejores panaderías', 'zh': '面包店'},
}
# Google's category text -> cuisine, first match wins. A place can name its own in links.json ("cuisine").
GOOGLE_CUISINE = [
    ('egyptian', 'egyptian'), ('koshar', 'koshary'), ('falafel', 'falafel'), ('hamburger', 'burger'), ('burger', 'burger'),
    ('seafood', 'seafood'), ('fish', 'seafood'), ('pizza', 'pizza'), ('neapolitan', 'pizza'), ('italian', 'italian'),
    ('lebanese', 'lebanese'), ('syrian', 'syrian'), ('greek', 'greek'), ('yemeni', 'yemeni'), ('turkish', 'turkish'), ('sushi', 'sushi'),
    ('japanese confectionery', 'dessert'), ('japanese', 'japanese'), ('izakaya', 'japanese'), ('chinese', 'chinese'), ('thai', 'thai'),
    ('vietnamese', 'vietnamese'), ('indian', 'indian'), ('asian', 'asian'), ('french', 'french'), ('american', 'american'),
    ('moroccan', 'moroccan'), ('ethiopian', 'ethiopian'), ('fried chicken', 'fried-chicken'), ('chicken', 'chicken'),
    ('barbecue', 'grills'), ('kofta', 'grills'), ('kebab', 'grills'), ('steak', 'grills'), ('grill', 'grills'), ('shawarma', 'shawarma'),
    ('creperie', 'crepe'), ('fine dining', 'fine-dining'), ('fast food', 'fast-food'), ('sandwich', 'fast-food'), ('coffee', 'cafe'),
    ('cafe', 'cafe'), ('ice cream', 'ice-cream'), ('juice', 'juice'), ('bakery', 'bakery'), ('pastry', 'dessert'), ('dessert', 'dessert'),
    ('donut', 'dessert'), ('patisserie', 'dessert'), ('cake', 'dessert'), ('candy', 'dessert'), ('sweets', 'dessert'),
    ('confectionery', 'dessert'), ('chocolate', 'dessert'),
]
# When Google only says "Restaurant", the name often says more.
NAME_CUISINE = [
    ('كشر', 'koshary'), ('koshar', 'koshary'), ('koushar', 'koshary'), ('sushi', 'sushi'), ('سوشي', 'sushi'), ('burger', 'burger'),
    ('برجر', 'burger'), ('pizza', 'pizza'), ('بيتزا', 'pizza'), ('كبابج', 'grills'), ('حاتي', 'grills'), ('مشويات', 'grills'),
    ('kabab', 'grills'), ('kebab', 'grills'), ('grill', 'grills'), ('فسيخ', 'seafood'), ('سمك', 'seafood'), ('اسماك', 'seafood'),
    ('أسماك', 'seafood'), ('seafood', 'seafood'), ('fish', 'seafood'), ('شاورما', 'shawarma'), ('shawarma', 'shawarma'),
    ('shawerma', 'shawarma'), ('fried chicken', 'fried-chicken'), ('فطير', 'fteer'), ('feteer', 'fteer'), ('كريب', 'crepe'),
    ('crepe', 'crepe'), ('حلوان', 'dessert'), ('فول', 'falafel'), ('مندي', 'yemeni'),
]
# The /best/ lists a place is in (data/places.json), when neither Google's category nor the name is specific.
WEB_CUISINE = {'sushi': 'sushi', 'asian': 'asian', 'burger': 'burger', 'chicken': 'chicken', 'egyptian': 'egyptian', 'koshary': 'koshary',
               'grills': 'grills', 'italian': 'italian', 'pizza': 'pizza', 'seafood': 'seafood', 'indian': 'indian', 'fast-food': 'fast-food',
               'bakery': 'bakery', 'ice-cream': 'ice-cream', 'juice': 'juice'}
GENERIC_GOOGLE = ('restaurant', 'family restaurant', 'eclectic restaurant', 'takeout restaurant', 'western restaurant', 'buffet restaurant',
                  'arab restaurant', 'brunch restaurant', 'breakfast restaurant', 'middle eastern restaurant', '')
NOT_A_WEBSITE = ('facebook.com', 'instagram.com', 'tiktok.com', 'google.com', 'goo.gl', 'bit.ly', 'wa.me', 'whatsapp.com',
                 'm.me', 'yellowpages.', 'addarea.com')   # the last ones: a chat link and directory pages
MENU_HOSTS = ('elmenus.com', 'finedinemenu.com', 'menux.app', 'menu.ps.me')   # a Google "website" that is the menu
BOOKING = re.compile(r'reserv|book|eat2eat|servmeco|table', re.I)
LINK_KEYS = ['website', 'menu', 'facebook', 'instagram', 'tiktok', 'whatsAapp', 'order', 'reservations']


def grouped(n, sep):
    return f'{n:,}'.replace(',', sep)


def about_texts(cuisine, area, rating, reviews):
    """The About text in Arabic and its translations, in the wording the app's other places use."""
    c = CUISINES[cuisine]
    ar_name, _, en, de, ru_in, fr, es, zh = AREAS[area]
    dot, comma = f'{rating:.1f}', f'{rating:.1f}'.replace('.', ',')
    ru_reviews = 'отзыва' if reviews % 10 == 1 and reviews % 100 != 11 else 'отзывов'
    ar = f"من أفضل {c['ar']} في {ar_name} حسب تقييمات جوجل: {dot} من 5 بناءً على {grouped(reviews, '٬')} تقييم."
    return ar, {
        'en': f"One of the best {c['en']} {en} according to Google reviews: {dot} out of 5 from {grouped(reviews, ',')} reviews.",
        'de': f"{c['de']} {de} laut Google-Bewertungen: {comma} von 5 bei {grouped(reviews, '.')} Bewertungen.",
        'ru': f"{c['ru']} {ru_in} по оценкам Google: {comma} из 5 на основе {grouped(reviews, ' ')} {ru_reviews}.",
        'fr': f"{c['fr']} {fr} selon les notes Google : {comma} sur 5 d'après {grouped(reviews, ' ')} avis.",
        'es': f"{c['es']} {es} según las reseñas de Google: {dot} de 5, con base en {grouped(reviews, ',')} reseñas.",
        'zh': f"据 Google 评价，{zh}最佳{c['zh']}之一：评分 {dot}（满分 5 分），共 {grouped(reviews, ',')} 条评价。",
    }


def cuisine_of(google_category, kind, name='', web_cats=()):
    low = (google_category or '').lower().strip()
    if low not in GENERIC_GOOGLE:
        for needle, cuisine in GOOGLE_CUISINE:
            if needle in low:
                return cuisine
    for needle, cuisine in NAME_CUISINE:
        if needle in (name or '').lower():
            return cuisine
    for c in web_cats or ():
        if c in WEB_CUISINE:
            return WEB_CUISINE[c]
    return {'cafe': 'cafe', 'dessert': 'dessert'}.get(kind, 'restaurant')


def phone_of(raw):
    """Google writes a five-digit hotline as 0219414, 219414 or +20 16267: a Cairo or country code in front of 19414."""
    p = (raw or '').strip()
    m = re.fullmatch(r'(?:\+?20|0?2)[\s-]?(1[5-9]\d{3})', p)
    return m.group(1) if m else p


AR_DAYS = {'الأحد': 'Sunday', 'الاثنين': 'Monday', 'الإثنين': 'Monday', 'الثلاثاء': 'Tuesday', 'الأربعاء': 'Wednesday',
           'الخميس': 'Thursday', 'الجمعة': 'Friday', 'السبت': 'Saturday'}
AR_DIGITS = str.maketrans('٠١٢٣٤٥٦٧٨٩', '0123456789')
DIRECTION_MARKS = dict.fromkeys((0x200e, 0x200f, *range(0x202a, 0x202f)))


def english_range(text):
    """One range of an Arabic scrape in Google's English form: "٢:٠٠م–٢:٠٠ص" is "2:00 PM–2:00 AM"."""
    t = text.translate(AR_DIGITS).translate(DIRECTION_MARKS)
    if 'مغلق' in t:
        return 'Closed'
    if '24' in t and 'ساع' in t:
        return 'Open 24 hours'
    return re.sub(r'(\d)\s*م', r'\1 PM', re.sub(r'(\d)\s*ص', r'\1 AM', t))


def minutes(clock):
    """'1:30 PM' → 810."""
    hm, half = clock.split()
    h, m = (int(x) for x in hm.split(':'))
    return (h % 12 + (12 if half == 'PM' else 0)) * 60 + m


def one_range_a_day(raw_json, parse_range):
    """Google's hours as {English day: [one range]}, ready for the dashboard's working_hours().

    Google lists a day in parts when the place closes for a break (["8 AM–4 PM", "5:30–11 PM"]) or stays open
    past midnight (["12–4 AM", "10 AM–12 AM"]). The app holds one opening and one closing time a day, and
    working_hours() reads only the first part, which would leave the card with the morning or with the hours
    after midnight alone. So the parts become one span: opening to last closing, or for a night that runs past
    midnight the evening's opening to the morning's closing (24 hours when the pause is two hours or less).
    """
    try:
        data = json.loads(raw_json or '')
    except ValueError:
        return {}
    out = {}
    for day, ranges in (data or {}).items():
        parts = [english_range(str(r)) for r in (ranges if isinstance(ranges, list) else [ranges])]
        spans = [parse_range(p) for p in parts]
        day = AR_DAYS.get(day.strip(), day.strip())
        if len(parts) < 2 or None in spans:
            out[day] = parts[:1]
        elif spans[0][0] == '12:00 AM' and spans[-1][1] == '12:00 AM':
            pause = minutes(spans[-1][0]) - minutes(spans[0][1])
            out[day] = ['Open 24 hours'] if pause <= 120 else [f'{spans[-1][0]}–{spans[0][1]}']
        else:
            out[day] = [f'{spans[0][0]}–{spans[-1][1]}']
    return out


def first_link(raw_json):
    """The first link of the listing's "order online" or "reserve a table" list; Google wraps some as /url?q=<link>&…"""
    try:
        items = json.loads(raw_json or 'null') or []
    except json.JSONDecodeError:
        return ''
    items = items if isinstance(items, list) else [items]
    link = next((i.get('link', '') for i in items if isinstance(i, dict) and i.get('link')), '')
    if link.startswith('/url?'):
        link = (urllib.parse.parse_qs(urllib.parse.urlsplit(link).query).get('q') or [''])[0]
    return link if link.startswith('http') else ''


def host_of(url):
    return urllib.parse.urlsplit(url if '//' in url else 'http://' + url).netloc.lower().removeprefix('www.')


def listing_links(site, order, booking):
    """The card's links out of what the Google listing gives: its "website" and its order and booking links.
    A website that is really a menu, a chat link or a directory page goes where it belongs or is left out."""
    links, host = {}, host_of(site) if site else ''
    if any(h in host for h in MENU_HOSTS):
        links['menu'] = site
    elif 'talabat.com' in host or 'otlob' in host:
        links['order'] = site
    elif host == 'm.me' and urllib.parse.urlsplit(site).path.strip('/'):
        links['facebook'] = 'https://www.facebook.com/' + urllib.parse.urlsplit(site).path.strip('/')   # m.me/<page> is that page's chat
    elif site and not any(h in host for h in NOT_A_WEBSITE):
        links['website'] = site
    same = lambda a, b: a.rstrip('/').removeprefix('http://').removeprefix('https://').removeprefix('www.') == \
        b.rstrip('/').removeprefix('http://').removeprefix('https://').removeprefix('www.')   # noqa: E731
    for key, link in (('order', order), ('reservations', booking)):
        h = host_of(link) if link else ''
        if not link or 'chat.whatsapp.com' in h or any(same(link, known) for known in (site, links.get('website', '')) if known):
            continue   # nothing, a group invitation, or the website again
        if h in ('wa.me', 'api.whatsapp.com'):
            number = re.sub(r'\D', '', urllib.parse.urlsplit(link).path) or re.sub(r'\D', '', (urllib.parse.parse_qs(urllib.parse.urlsplit(link).query).get('phone') or [''])[0])
            if 10 <= len(number) <= 14:
                links.setdefault('whatsAapp', f'https://wa.me/{number}')   # the app's own spelling of this key
            continue
        parts = urllib.parse.urlsplit(link)
        if 'website' not in links and not site and parts.path in ('', '/') and not parts.query and not BOOKING.search(link):
            links['website'] = link   # the listing has no website but orders through the place's own site
            continue
        links[key] = link
    if links.get('order') and links.get('reservations') and same(links['order'], links['reservations']):
        del links['order' if BOOKING.search(links['reservations']) else 'reservations']   # one link listed twice
    return links


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('--raw', required=True)
    ap.add_argument('--area', required=True)
    ap.add_argument('--dashboard', required=True, help="the dashboard repository (its scripts/google-maps has the API helpers)")
    ap.add_argument('--api', default='http://localhost:3100')
    ap.add_argument('--env', default='prod')
    ap.add_argument('--max-total', type=int, default=450, help='stop creating when the app has this many places (it shows 500 at most)')
    ap.add_argument('--apply', action='store_true')
    a = ap.parse_args()
    token = os.environ.get('DASHBOARD_API_TOKEN', '')
    if not token:
        raise SystemExit('DASHBOARD_API_TOKEN is not set (it is in the dashboard .env)')
    sys.path.insert(0, str(pathlib.Path(a.dashboard).expanduser() / 'scripts' / 'google-maps'))
    from hours import parse_range, working_hours
    from import_places import abs_url, api, norm_name, rehost_photo

    work = pathlib.Path(a.raw) / 'app-import'
    entries = json.loads((work / f'{a.area}-candidates.json').read_text(encoding='utf-8'))
    candidates = {c['pid']: c for c in entries}
    reviewed = json.loads((work / f'{a.area}-links.json').read_text(encoding='utf-8'))
    fresh = {}
    with open(work / f'{a.area}-fresh.csv', newline='', encoding='utf-8') as f:
        for r in csv.DictReader(f):
            if (r.get('place_id') or '').strip():
                fresh.setdefault(r['place_id'].strip(), r)

    cats = {c['name']: c['id'] for c in api(a.api, token, a.env, 'GET', '/categories?limit=300')['items']}

    def app_places():
        items, offset = [], 0
        while True:
            page = api(a.api, token, a.env, 'GET', f'/places?limit=500&offset={offset}')
            items += page['items']
            offset += 500
            if offset >= page.get('total', 0):
                return items

    existing = app_places()
    done_before = [c for f in work.glob('*-created.json') for c in json.loads(f.read_text(encoding='utf-8'))]
    imported = {c['id'] for c in done_before if 'id' in c}
    # An import's own places are told apart by their Google place id; the owner's by name as well.
    taken_gids = {p.get('google_place_id') for p in existing if p.get('google_place_id')} | {c['google_place_id'] for c in done_before}
    taken_names = {norm_name(p.get('place_name', '')) for p in existing if p['id'] not in imported} - {''}

    plan, branches, skipped = [], [], []
    for c in entries:
        if c.get('action') == 'branch':
            branches.append(c)
    for pid in reviewed['chosen']:
        c, extra = candidates[pid], reviewed['links'].get(pid, {})
        if c.get('action', 'new') != 'new':
            continue
        row, area = dict(c['row']), c.get('area', a.area)
        # English rows keep their text; the fresh scrape adds the photo, the current rating and hours, and the
        # rest when it is in English too ("open 24 hours" in Arabic has no Arabic digit).
        new = fresh.get(pid) or {}
        latin = not re.search(r'[؀-ۿ]', (new.get('open_hours') or '') + (new.get('category') or ''))
        row.update({k: v for k, v in new.items() if (v or '').strip() and (
            k in ('thumbnail', 'review_count', 'review_rating') or latin or (k in ('phone', 'website') and not (row.get(k) or '').strip()))})
        name = (extra.get('name') or row.get('title') or c['name']).strip()
        key = norm_name(name)
        if pid in taken_gids or any(key == t or key.startswith(t + ' ') for t in taken_names):
            skipped.append((name, 'already in the app'))
            continue
        hours = working_hours(one_range_a_day(new.get('open_hours') or row.get('open_hours'), parse_range))
        if not hours:
            skipped.append((name, 'no opening hours on Google'))
            continue
        photo = abs_url((row.get('thumbnail') or '').strip())
        if not photo:
            skipped.append((name, 'no photo'))
            continue
        cuisine = extra.get('cuisine') or cuisine_of(row.get('category'), c['kind'], c['name'], c.get('web_cats'))
        cat_names = list(dict.fromkeys(CUISINES[cuisine]['cats'] + extra.get('more_cats', [])))
        missing = [n for n in cat_names if n not in cats]
        if missing:
            raise SystemExit(f'{name}: categories missing in {a.env}: {missing}')
        rating, reviews = float(row.get('review_rating') or c['rating']), int(float(row.get('review_count') or c['reviews']))
        ar, translations = about_texts(cuisine, area, rating, reviews)
        site = (extra['website'] if 'website' in extra else row.get('website') or '').strip()
        links = listing_links(site, first_link(row.get('order_online')), first_link(row.get('reservations')))
        for k in ('menu', 'facebook', 'instagram', 'tiktok', 'order', 'reservations'):
            if extra.get(k):
                links[k] = extra[k]
        if extra.get('whatsapp'):
            links['whatsAapp'] = extra['whatsapp']   # the app's own spelling of this key
        keys = list(dict.fromkeys([AREAS[area][1]] + ([extra['ar']] if extra.get('ar') else []) + CUISINES[cuisine]['keys']))
        payload = {
            'place_name': name[:120],
            'description': ar,
            'translations': {lang: {'description': text} for lang, text in translations.items()},
            'imageurl': photo,
            'place_search_keys': keys,
            'locations': [{'name': AREAS[area][0], 'address': (row.get('address') or '').strip(),
                           'latitude': (row.get('latitude') or '').strip(), 'longitude': (row.get('longitude') or '').strip(),
                           'phone': (extra.get('phone') or phone_of(row.get('phone'))).strip()}],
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
    for c in branches:
        print(f"  branch: {c['name'][:40]} -> {c['branch_of_name'][:40]}")
    for name, why in skipped:
        print(f'  skipped: {name} ({why})')
    if not a.apply:
        print(f'dry run: {len(plan)} places to create and {len(branches)} branches to add in {a.env}; '
              f'see {work}/{a.area}-plan.json (add --apply to create)')
        return

    created_file = work / f'{a.area}-created.json'
    created = json.loads(created_file.read_text(encoding='utf-8')) if created_file.exists() else []
    done = {c['google_place_id'] for c in created}
    total = len(existing)

    def save(record):
        created.append(record)
        created_file.write_text(json.dumps(created, ensure_ascii=False, indent=1), encoding='utf-8')

    for i, item in enumerate(plan, 1):
        p = item['payload']
        if p['google_place_id'] in done:
            continue
        if total >= a.max_total:
            print(f"{i:2d}. NOT created, the app has {total} places (--max-total): {p['place_name']}")
            continue
        hosted = rehost_photo(a.api, token, a.env, p['imageurl'])
        if not hosted:
            print(f"{i:2d}. NOT created, the photo could not be copied: {p['place_name']}")
            continue
        p['imageurl'] = hosted
        res = api(a.api, token, a.env, 'POST', '/places', p)   # no ?notify=true: users get no push for these
        save({'id': res['item']['id'], 'name': p['place_name'], 'google_place_id': p['google_place_id']})
        total += 1
        print(f"{i:2d}. created {res['item']['id']} {p['place_name']}")

    if branches:
        by_gid = {p.get('google_place_id'): p for p in app_places() if p.get('google_place_id')}
        for c in branches:
            if c['pid'] in done:
                continue
            main, row, area = by_gid.get(c['branch_of']), c['row'], c.get('area', a.area)
            if main is None:
                print(f"  branch NOT added, {c['branch_of_name']} is not in the app: {c['name']}")
                continue
            spot = (str(row.get('latitude') or '').strip()[:8], str(row.get('longitude') or '').strip()[:8])
            locations = main.get('locations') or []
            if any((str(b.get('latitude', ''))[:8], str(b.get('longitude', ''))[:8]) == spot for b in locations):
                save({'branch_of': main['id'], 'name': c['name'], 'google_place_id': c['pid']})
                continue
            fields = ('id', 'name', 'address', 'phone', 'latitude', 'longitude')
            locations = [{k: b[k] for k in fields if b.get(k) not in (None, '')} for b in locations]
            locations.append({'name': AREAS[area][0], 'address': (row.get('address') or '').strip(),
                              'latitude': (row.get('latitude') or '').strip(), 'longitude': (row.get('longitude') or '').strip(),
                              'phone': phone_of(row.get('phone'))})
            keys = list(dict.fromkeys((main.get('place_search_keys') or []) + [AREAS[area][1], AREAS[area][0]]))[:60]
            api(a.api, token, a.env, 'PATCH', f"/places/{main['id']}", {'locations': locations, 'place_search_keys': keys})
            main['locations'], main['place_search_keys'] = locations, keys
            save({'branch_of': main['id'], 'name': c['name'], 'google_place_id': c['pid']})
            print(f"  branch added to {main['id']} {main['place_name']}: {AREAS[area][1]}")
    print(f"{sum('id' in c for c in created)} places and {sum('branch_of' in c for c in created)} branches of {a.area} are in {a.env}; "
          f'the list is in {created_file}')


if __name__ == '__main__':
    main()
