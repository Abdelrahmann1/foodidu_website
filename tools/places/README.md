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

## Putting places into the app (`app_*.py`)

A place on a `/best/` page is not in the Foodidu app: the app reads its places
from the dashboard's database, and these pages are a static list. The `app_*`
tools create chosen places there, through the dashboard API (running on :3100),
with every field of the dashboard's place form filled (logo, About with its 6
translations, search keywords, branch, hours, categories, links). No push
notification is sent.

**The app shows 500 places at most.** Up to version 1.2.2 it reads all active
places in one cached read capped at 500 (`PlaceRepositoryImpl.maxPlacesPerRead`);
past that, places drop out at random, the owner's partner places included. So a
whole city does not fit: `app_pick.py` takes the top 10 of each area, and
`app_import.py` stops at `--max-total` (450). Version 1.2.3 has no cap, but more
than 450 places needs every phone on it first (the forced update raised to 1.2.3).

All working files are in `.places-raw/app-import/` (not in git). `TOKEN` below is
the dashboard's `DASHBOARD_API_TOKEN`, read from its `.env` into the environment.

1. **Pick** (`app_pick.py --hub cairo --per-area 10 --dashboard …`): 8 restaurants,
   1 cafe, 1 dessert shop per area → `<area>-candidates.json`. A place that is
   closed, has no hours, is in the app already, or belongs to a brand of the
   owner's own places is left out (`<hub>-left-out.json` says why). A chain is
   one card: its later listings become `branch` entries of the first one, when
   they share a website, social page or phone. What the rules cannot see is
   written by hand into `<hub>-review.json` after reading the first run
   (`--keys` prints the brand keys): `same_brand`, `alike`, `area`, `drop`,
   and for step 3 `name` and `links`. The file's keys are explained at the top
   of `app_pick.py` and `app_links.py`.
2. **Photos** (`app_photos.py --hub cairo --ports 8081,8082 --lang ar`): scrapes
   exactly those places again, one keyword per place
   (`"<name>, <address> #!#<place id>"`, depth 1) → `<area>-fresh.csv`. The slim
   CSVs keep no photo. In Arabic the title is the place's Arabic name, which
   becomes a search keyword, and the hours are read from it too (they are the
   current ones). `--retry` scrapes again only what is still missing.
   `app_sheets.py --hub cairo` writes contact sheets of those photos
   (`app-import/sheets/sheet-N.html`, 20 places each) to look through.
3. **Links** (`app_links.py sites | search | merge`): `sites` reads each place's
   own website; `search` writes the jobs for the places still lacking a link;
   they run in a bing.com tab of the in-app browser with `app_links_search.js`
   (Bing answers `fetch('/search?q=…&setlang=en&cc=EG')` there and blocks
   scripts elsewhere). `app_links_relay.py` carries the jobs into that tab and
   the results back into `<hub>-search-results.json` (the one line to run in
   the tab is in its header; a place takes 10 to 20 seconds);
   `merge` writes `<area>-links.json`. A link is taken only when the account's
   own page carries the place's name and names Egypt, Cairo, Giza or the area;
   read the picked titles (`<hub>-search-titles.json`) before the merge, and put what is
   wrong into the review file's `links` (`""` takes a link away). Empty stays
   empty: `app_import.py` lists the empty fields per place.
4. **Import**, one area at a time, in the hub's order so that a chain's first
   listing exists before its branches:
   ```bash
   DASHBOARD_API_TOKEN=… python3 tools/places/app_import.py --raw .places-raw --area maadi \
     --dashboard ~/Documents/GitHub/foodidu-mobile-dashbaord            # add --apply to create
   ```
   A day that Google lists in parts (a break, or open past midnight) becomes
   one opening and one closing time, which is all a card holds.
   The dry run prints each card (categories, links, empty fields) and writes
   `<area>-plan.json`: read it, and look at the photos, before `--apply`. A
   branch is added to its card's address list (`PATCH`), only on cards an import
   created. It can be run again after a failure. `<area>-created.json` lists
   what it created (the ids to delete to undo it).

   Every write tells the open apps to read the place list again. An app that
   stays open through a long import spends its daily read budget (1,500 reads)
   on that and shows its saved copy until midnight, so import a whole city when
   few people use the app, not in the evening.
5. **Website links** (`app_export.py --raw .places-raw --dashboard …`): writes
   `app_places.json` again from the app's places, then steps 3 and 4 of
   "Refreshing the data", so the `/best/` pages link the new cards ("Open in
   the Foodidu app").

Done so far (2026-12-03): Zamalek, 20 places; the other 30 Cairo areas, 10 per
area: 249 places and 41 branches. The app has 397 places, so about 50 more fit
before `--max-total`. A new city needs its areas' names in `AREAS` and, for a
cuisine not listed yet, an entry in `CUISINES`.

A second batch takes the next places of the same lists. Move the first batch's
`<area>-candidates.json`, `-fresh.csv`, `-links.json`, `-plan.json` and the
hub's sites and search files into a folder of their own (`app-import/batch1/`),
leave `*-created.json` and `<hub>-review.json` where they are, and start again
at step 1: places already in the app are skipped.

Paused on 2026-12-07: a second batch for Cairo (243 places and 25 branches
picked, 16 areas scraped, 46 places searched) was stopped at the owner's word,
who keeps the app at its 397 places for now. Nothing of it was written to the
app. Its files are in `.places-raw/app-import/batch2-paused/`, with its own
`cairo-review.json`; `app-import/` itself is as the first batch left it.

Adding an area: one entry in `areas.json` (`tier` `a` = a district searched with
the long keyword list, `b` = a whole town), then steps 2 to 4. A new category:
one line in `CATEGORIES` plus its words; its slug must not be an area's slug.
