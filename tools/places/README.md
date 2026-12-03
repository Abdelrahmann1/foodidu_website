# Best places pages (`/best/…`)

Pages like "Best sushi in Maadi" for every area of Egypt in `areas.json` and every
food category, in English and Arabic. `tools/build.pl` makes them from
`data/places.json`; this folder makes that file from Google Maps listings.

| URL | What it lists |
|---|---|
| `/best/` | Egypt: the top restaurants, every city, every category |
| `/best/<category>/` | one category in Egypt (`/best/sushi/`) |
| `/best/cairo/`, `/best/alexandria/` | a city with several areas (Giza's areas are under Cairo) |
| `/best/cairo/maadi/` | an area: its top restaurants |
| `/best/cairo/maadi/sushi/` | one category in an area |
| `/best/luxor/`, `/best/luxor/seafood/` | a town that is one area |

## Refreshing the data

1. Start the scraper (Docker). The image's own Playwright path is wrong, so set it:
   ```bash
   docker run -d --name foodidu-places-scraper -p 127.0.0.1:8081:8080 \
     -e PLAYWRIGHT_DRIVER_PATH=/opt/ms-playwright-go/1.57.0 \
     -v "$PWD/.places-raw/jobs:/gmapsdata" gosom/google-maps-scraper:v1.15.0 -web -data-folder /gmapsdata
   ```
2. Collect: `python3 tools/places/scrape.py --raw .places-raw --port 8081`
   (one job per area, about a minute per search, 1,137 searches in all). It is
   resumable: an area whose CSV is in `.places-raw/csv/` is skipped, so delete a
   CSV to collect that area again. A second container on another port and a
   second worker halve the time. `--only maadi,zamalek` limits it to some areas.
   Google slows down or blocks an IP that asks too much; the worker waits and
   retries, and lists what it gave up on in `.places-raw/failed/`.
3. Build the data: `python3 tools/places/build_data.py --raw .places-raw`
   writes `data/places.json` and prints how many areas, places and pages came out.
4. `perl tools/build.pl && perl tools/seo-audit.pl`, preview, commit `data/places.json`.

`.places-raw/` (the CSVs) is not in git; `data/places.json` is.

## Rules (in `build_data.py`)

- A place belongs to the nearest area whose centre is within that area's reach
  (`REACH`), whatever search returned it.
- Categories come from Google's category text and the place name (`GOOGLE_WORDS`,
  `NAME_WORDS`). Anything Google does not call a place to eat is left out.
- A list takes places with 4.0 stars or more from at least 30 reviews, ordered by
  a score that weighs the rating by the number of reviews, one branch per brand.
- A list needs 5 places to become a page, and an area 8 to get pages at all, so
  thin pages are never made. Area pages show up to 20 places, city and country
  pages up to 30.
- Google sees Egypt, the cities, the areas, and the categories of Egypt and of a city.
  A category inside an area or a town (`/best/cairo/maadi/sushi/`, `/best/10th-of-ramadan/bakery/`)
  is built with `hold`: `noindex,follow`, no canonical, out of the sitemap, but still
  linked and still showing the app banners (since 3 Dec 2026). Releasing all of them at
  once would spread Google's crawl over a young site and risk a scaled-content verdict on
  the whole site. Release them in steps (the `$hold` line in `tools/build.pl`) once the
  area pages are indexed and get impressions in Search Console.
- Only facts are used (name, category, rating, review count, address, hours,
  phone, website). No review texts and no photos.
- A place that is in the Foodidu app (`app_places.json`, matched by Google place
  id) gets an "Open in the Foodidu app" link; a brand with a promo-code page
  gets a link to it.

## Putting places into the app (`app_import.py`)

A place on a `/best/` page is not in the Foodidu app: the app reads its places
from the dashboard's database, and these pages are a static list. `app_import.py`
creates reviewed places of one area there, through the dashboard API, with every
field of the dashboard's place form filled (logo, About with its 6 translations,
search keywords, branch, hours, categories, links). No push notification is sent.

1. Pick the places from `data/places.json` into `.places-raw/app-import/<area>-candidates.json`.
2. Scrape exactly those places again for their photo (the slim CSVs do not keep it):
   one keyword per place, `"<name>, <address> #!#<place id>"`, `depth` 1, on a
   scraper container started as in step 1 above → `<area>-fresh.csv`.
3. Find each place's Instagram, Facebook, TikTok and menu and write them, with the
   chosen place ids, into `<area>-links.json`. Take a link only from the place's
   own website or from a result that names the place and its address; leave the
   rest empty. Search engines block scripts; Bing answers `fetch('/search?q=…')`
   from a bing.com tab of the in-app browser (see the dashboard's
   `scripts/places-enrich/README.md`).
4. Dashboard running on :3100, then a dry run and the real one:
   ```bash
   DASHBOARD_API_TOKEN=… python3 tools/places/app_import.py --raw .places-raw --area zamalek \
     --dashboard ~/Documents/GitHub/foodidu-mobile-dashbaord            # add --apply to create
   ```
   It skips a place that is already in the app (Google place id or brand name),
   has no opening hours or no photo, and can be run again after a failure.
   `<area>-created.json` lists what it created (the ids to delete to undo it).

Done so far: Zamalek, 20 places (2026-12-03). A new area needs its names in
`AREAS` and, for a cuisine not listed yet, an entry in `CUISINES`.

Adding an area: one entry in `areas.json` (`tier` `a` = a district searched with
the long keyword list, `b` = a whole town), then steps 2 to 4. A new category:
one line in `CATEGORIES` plus its words; its slug must not be an area's slug.
