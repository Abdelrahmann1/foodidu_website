# Foodidu website

Static, pre-rendered site for [foodidu.com](https://foodidu.com): promo codes for restaurants, groceries and online shopping in Egypt and the GCC. English lives at `/`, Arabic at `/ar/`. Every page is plain HTML generated at build time, so Google reads the full content without running JavaScript.

## Folders

| Path | What it is |
|---|---|
| `data/brands.json` | **All codes and offers** (English + Arabic). Edit this file to change a code. |
| `content/` | Privacy policy, terms and refund policy, one file per language. |
| `data/contact.json` | The email and address on the contact, refund and pay pages. |
| `static/` | CSS, JS and images, copied into `public/` on build (CSS/JS get a content hash for long caching). |
| `tools/build.pl` | Generates every page, `sitemap.xml`, `robots.txt` and `site.webmanifest` into `public/`. |
| `tools/seo-audit.pl` | Checks every built page for SEO problems. |
| `tools/serve.pl` | Local preview server that behaves like foodidu.com (redirects, headers, 404). |
| `tools/assets.html` | Browser tool that renders brand logos, app icons and social-share (Open Graph) images. |
| `tools/banners.html` | Browser tool that renders partner banners and ad creatives into `banners/` (not in git, not deployed). |
| `tools/art.js` | Canvas helpers (tickets, colours, saving) shared by the two browser tools. |
| `public/` | Build output, made by every build. Don't edit by hand. |
| `legacy/` | Snapshot of the old live site, kept for reference only. Not deployed. |

Only Perl is needed (Git for Windows ships it). No Node, no npm packages.

## Everyday workflow

```bash
perl tools/build.pl        # rebuild public/
perl tools/seo-audit.pl    # must say "All checks passed."
perl tools/serve.pl        # preview at http://localhost:5000/
git push                   # publishes, see below
```

**Publishing:** every push to `main` that touches the site starts "Build and deploy" at GitHub (`.github/workflows/deploy.yml`): build, SEO audit, then foodidu.com's own server fetches the build, 1 to 3 minutes later. https://foodidu.com/.well-known/build.json says which commit is shown. Firebase Hosting gets nothing any more since 28 December 2026; `firebase.json` kept its name and is what our server reads its redirects and headers from. Should the server be lost: the release `server-build` holds the newest three builds as archives (`public/` and `firebase.json`), which any host for static files can show.

While designing, `QUICK=1 perl tools/build.pl` builds everything but the best-places pages, in a fraction of the time. It is for previews only: the audit and the deploy need the full build.

### The home page: codes first, then offers

The website's main focus is codes and offers (the owner's choice, December 2026), so the home page is in this order: the headline with the search box, links to the codes and offers with how many each holds, and the three code cards (`heroCodes` in `data/home.json`: noon Egypt, Rabbit and Waffarha, the owner's choice on 24 December 2026); the featured partner, if any; the top codes; the season's banner; the offers, with a link per kind of food; the day deals; every brand; WhatsApp; the best places by area; the app; the blog, when it has an article about food; the note to restaurants; and the FAQ. Keep anything else below the offers. The FAQ is the last section of a page (the owner's choice, December 2026).

- **Top codes** are the brands marked `featured` in `brands.json` and as many restaurants, in turns, so the list is not all shopping: 12 on a computer, 8 on a phone. On phones and tablets the three hero cards are right above them, so the list leaves those out and shows the codes that follow.
- **Search** finds the codes (in the page), the offers and the best-places pages ("pizza maadi"): `/js/offers-<language>.<hash>.json`, written by the build from `data/offers.json` and `data/places.json` and fetched when someone uses the search box. "All results" opens `/offers/?q=…`.
- **The message after copying a code** has a button to the brand's site when the brand has a `url` in `brands.json`. For the app pop-up's timing see "The app pop-up" below.
- **The blog** is on the home page only while it has articles about a restaurant or grocery brand, because the page is about food; the ones about shopping stay on `/blog/`. A post with `seasonEnd` in the past also leaves the home page. A post with `"region": "gcc"` is about the Gulf: it is linked from the Saudi page until its `seasonEnd` and shows no Cairo places.
- **The best places** (`guide_home` in `tools/build.pl`) are eight areas, each with the first place of its list, and links to ten kinds of food, all from `data/places.json`.
- **The day deals** (`dd_home`) stand on a yellow band with the week on top, one calendar leaf per day that has a deal, so they do not look like more of the offers above. A leaf opens that day on `/day-deals/`; `site.js` marks today's and puts today's deals first.
- **The app** (`app_section`, also on the `/best/` pages) says what only the app does, in one line and four labels; on a phone only the line, one screen and the store buttons are left. Keep it short: the owner found the first version too long. The app has places in Cairo only, and the line says so; change `app_sub` when that changes.
- **The offers** are the best saving of each kind of food, one per place, places whose logo we have first. The biggest savings of all are at the top of `/offers/`.

### Change or add a code

1. Edit the brand in `data/brands.json` (`code`, `badge`, `offer`, `terms`, `seo` for both `en` and `ar`).
2. When you personally re-check a code, set `"lastVerified": "YYYY-MM-DD"`. For 45 days the page title shows the month (for example "(Sep 2026)") and the page shows "Checked by Foodidu on …". Titles with a current month get more clicks in Google.
3. A new brand needs a unique `key` and `slug` (the URL, e.g. `KFC-PromoCode`), a logo in `static/img/brands/`, and share images. Run `perl tools/serve.pl`, open `http://localhost:5000/__tools/assets.html`, add the logo to the `LOGOS` list and click **Generate all**.
4. Build, audit, preview, deploy. (Or do all of this from foodidu.com/dashboard/ > إدارة المحتوى, see below.)

**A code that changes or ends on a known day** gets a `next` block in its brand: `"from": "YYYY-MM-DD"` and only the fields that change (`code`, `badge`, `offer`, `terms`, `about`, `seo` …). The nightly build puts them in place of the current ones on that day (Cairo time).

- A code that ends with no new one after it: `"ended": true`, with an `offer`, `terms`, `about`, `faq` and `seo` that say so. The page keeps its address and says that there is no code now; the brand leaves every list, the search, the articles' code cards and the app's feed.
- `"after": "CODE"`: the block works only while `CODE` is still the brand's code, so it never replaces a newer one.
- `"og": "rabbit-rabbit20"`: the new code's share images, which can't be drawn at night. With this line in the block, **Generate all** (see above) also draws `static/img/og/rabbit-rabbit20-en.png` and `-ar.png`, and the brand's pages use them from the day of the switch. Every build stops if they are missing.
- The dashboard keeps a `next` block but has no field for it, so after the switch it still shows the old code. Move the new fields into the main ones, delete the block, and draw the share images again.

### Add a day deal (an offer that repeats on a weekday)

Add an entry to `data/day-deals.json`: `days` (`sat sun mon tue wed thu fri`), `brand` (a key from `brands.json`, or `name`/`logo` for a brand without a page), `title`, `details`, the official `source` link and `lastChecked`. The deal shows on the home page, on `/day-deals/` (grouped by day, with FAQ) and on the brand's page, and is highlighted automatically on its day (Cairo time). Only add deals you can link to an official source. The card is the offer card described below, with the day in a small calendar; the logo of a brand without a page comes from `data/vendor-logos.json`.

### Offers collected from the internet (`/offers/`)

`data/offers.json` drives `/offers/`, one page per kind of food (`/offers/burgers-chicken/` …) and `/offers/bank-cards/`, plus a short section on the home page. `coupons` are bought from Waffarha before they are used, and the pages say so; `banks` need that bank's card; `events` are dated dinners. `instagram` are offers from the restaurants' own posts; one with no announced end date has `drop`, the day it leaves the site. All of them are in the site search. Each offer has its source link. An offer with `until` (or `date`) leaves the site by itself the day after. Change `lastChecked` only after checking the sources again: the pages show it as the day the prices were checked. The kinds of food (`cat`) and areas are listed at the top of `tools/build.pl`.

**The mobile app shows these offers too.** Every build writes `/feed/app-deals-v1.json`: all live offers, menu offers, codes and day deals, with their texts in English and Arabic, prices, dates, areas, links, logo and photo. The app shows the deals from its own dashboard first and adds the ones that are only here, so an offer added to `offers.json`, `restaurant-offers.json`, `day-deals.json` or `brands.json` reaches the app with the next deploy, and nothing has to be entered twice. Apps already on people's phones read this file: fields may be added, but never rename or remove one, and never change what an `id` is made of (people save offers by it). A change that would break them needs a second file, `app-deals-v2.json`, next to this one. The audit checks the file, and a mistake in it stops the deploy.

**The offer card** has the restaurant's logo next to Foodidu's. `data/vendor-logos.json` lists the logos by the restaurant's English name as written in `offers.json`: `img` is the file under `static/img/` (192x192 WebP in `logos/`, or the brand's own in `brands/`) and `from` says where it came from. A place without one shows its first letter.

- Before adding a logo, compare it with the one on the restaurant's coupon page: places share names (JOE'S in Cairo is not joestwist.com, and "Mo'men" in the App Store is another app). Take the file from the restaurant's own website or app, not from Waffarha, whose terms don't allow copying.
- The card says "Picked by Foodidu" in the short lists and "On Foodidu" in the full ones. It claims no partnership, because no agreement with the restaurants is known. If there is one, change `of_pick` in `tools/build.pl`.
- The short lists (home page, top of `/offers/`) also have a food photo: the free Unsplash photos of the Business page and the menu demo, cut to 576x300 in `static/img/of/`. `of_photo` in `tools/build.pl` picks one: the first dish the offer names decides (`@OFPH`; of "Pizza/Pasta/Burger meal" the one that fits the restaurant's kind of food), then the kind of food (`%OFPH`). They are not the restaurant's own dishes, and a line under the list says so.
- **The codes pages** (`/promo-codes/`, `/first-order-promo-codes/`) use the same card. `%BRPH` in `tools/build.pl` gives each brand its photos, one per code in the order of the codes, and `%CATPH` the photo of a new brand by its category.
- When the last row of a list has room, `of_add` fills it with a card that leads on: to Foodidu Business, the first-order codes or the code finder.

The photos in `static/img/of/` that are not in the Business page's table (Unsplash License, chosen without brand logos):

| File | Photo on images.unsplash.com |
|---|---|
| `pizza-board` | photo-1724734333243-17c38ef0cdfd |
| `pizza-family` | photo-1595708684082-a173bb3a06c5 |
| `pizza-slice` | photo-1617002125368-64d671e9a4cc |
| `pizza-olive` | photo-1604382353954-7d61d1db1f9e |
| `seafood` | photo-1654095221806-4340755b9922 |
| `salad-bowl` | photo-1547496502-affa22d38842 |
| `croissant-latte` | photo-1763647872237-c76e660cf38b |
| `mezze` | photo-1777891257688-cdf5c386bbb2 |
| `delivery-rider` | photo-1727890193720-c1f19c60e966 |
| `groceries-bags` | photo-1652262968340-b735524f9ae4 |
| `groceries-box` | photo-1588964895597-cfccd6e2dbf9 |
| `groceries-basket` | photo-1418669112725-fb499fb61127 |
| `market-aisle` | photo-1578916171728-46686eac8d58 |
| `bread-milk` | photo-1595275522477-c3ce3ca9714b |
| `nuts-mix` | photo-1543158181-1274e5362710 |
| `cheese-board` | photo-1677476155176-d2595a4eb9e2 |
| `spices` | photo-1716816211590-c15a328a5ff0 |
| `coffee-roast` | photo-1607681034540-2c46cc71896d |
| `fruit-market` | photo-1488459716781-31db52582fe9 |
| `veg-fresh` | photo-1591586116988-62fe65164f8d |
| `shop-bags` | photo-1760565030346-4b947220fe3a |
| `phone-shop` | photo-1698128255721-f9a9ad2da830 |
| `parcel` | photo-1772546553887-acf215214154 |
| `capsules` | photo-1664956618021-73c47736845e |
| `protein` | photo-1693996046865-19217d179161 |
| `chicken-crispy` | photo-1569058242253-92a9c755a0ec |
| `chicken-pile` | photo-1742936401708-dd1b132f06db |

**The app pop-up** (`#app-pop` in `layout()`, `static/js/site.js`): one small banner on every page, the owner's choice (a bigger sheet with Didu was tried and dropped on 27 December 2026). On a computer it is a card with a QR code. It comes 5 seconds after arrival, after a long scroll, or 4 seconds after a copied code, never at once and never over the whole page (Google lowers pages that do that). Closed, it stays away for 3 days; after a tap on the store button, for 60. **The phone menu** (`.is-home .nav` in `site.css`): six colour tiles, then rows, then the app. **`/offers/`** opens with the biggest savings; the kinds of food come after them. On a phone the top of `/offers/` and of the `/best/` pages is short, so the first cards show on the first screen (the owner's choice): keep new things below them.

### Best places pages (`/best/…`)

`data/places.json` drives the "Best sushi in Maadi" pages: Egypt, each city, each area, and every food category in each of them, in English and Arabic. The file is generated, not edited by hand: `tools/places/` collects the places from Google Maps and builds it (steps and rules in `tools/places/README.md`). Without the file the site builds as before, with no `/best/` pages.

The look of a list (`$card`, `$shots`, `%KPH`, `%TINT` in `tools/build.pl`, `.best-*` in `site.css`): the category chips, then the list at once. The first three places are photo cards, the others are tickets in the colour of their food; every area, the nearby lists and the method come after. The photos are stock photos from `static/img/of/`, never the place's own, and the page says so; no photo shows twice in the hero and the first three, and a food with too few photos gets emoji tiles. Between the first three and the rest, a page with offers at eight places or more also shows Foodidu's offers and codes; a city and the country take the offers of all their areas, and the latest review of the Foodidu team in one of them. The pages say the list is made by the Foodidu team from Google ratings: never write that the team rated or visited a place it did not. `static/js/site.js` marks what is open now from the hours in `data-h` (Cairo time), and a phone shows the first ten places until "Show the other …" is tapped.

Which offers belong to an area comes from `data/offer-branches.json`: the branches on each coupon's own page, by neighbourhood. **After adding coupons to `data/offers.json`, run `python3 tools/offer-branches.py`** (it reads the new ones only); a coupon without a line there shows on `/offers/` but on no area page. A coupon whose text is for certain branches ("- Rehab branch") needs a line in `ONLY` in that file. `data/guide-extras.json` holds what a person checked: which place of a list has which coupon (same restaurant, same address), and the reviews of the Foodidu team. Never invent a review.

The code, offer, restaurant and blog pages link to the guide (`guide_more` and `guide_for` in `tools/build.pl`): the same kind of food as the page (`%GFOOD` per brand or restaurant, `%OFGUIDE` per offers page), then areas where the guide has a branch of the brand, or areas in turn so each one gets links. **Add a new restaurant to `%GFOOD`**; without a line there it links to areas only. Codes for the Gulf only get no links. Never link a category of a single area here: those pages are kept out of Google.

Every area and town links to the same list close by (`$nearby` in `tools/build.pl`): an area of Cairo or Alexandria to six areas around it, a town to its nearest towns and cities, and the page of a city to the towns around it. The distance is a straight line, so the Red Sea and Sinai towns are set by hand in `%NEAR_BY_HAND`; a new town there needs a line of its own.

### Texts of a store's own (noon GCC)

In `brands.json` a store with a code can replace the general texts of its page: `codeSteps` (its three steps), `whyNot` (the answer to "why isn't the code working"), `tips` with `tipsTitle`, `note` and `faq`. `saudi` (`title`, `points`, `btn`) is a short section for shoppers in Saudi Arabia on a page shared with other countries (iHerb, Dr. Nutrition); its button opens the address in `ksa.json`, so it shows only while the store is on `/ksa/`. noon GCC uses them because its code gives cashback, not money off; how the cashback works comes from noon's help page (help.noon.com, "Coupon Cashback: How It Works"), and the tried cart in its FAQ is from 2026-12-27.

### Saudi code pages

Every code page with the Saudi header has one design (`sa_body` in `tools/build.pl`, `.sp-` in `site.css`): the brands of `/ksa/`, and one page for each store and bank code of `shown` and `apps` in `ksa.json`. The words of the latter are in `data/ksa-pages.json` (its `_help` explains the fields); only facts read on the store's or bank's own site, `short` where the name in `ksa.json` is too long for a button, and `cart` only for a code tried in a Saudi cart. When the code leaves `/ksa/` the page stays, says there is no confirmed code and gets `noindex`. `ksaPage` in `brands.json` gives a brand shared with Egypt (iHerb, Dr. Nutrition) a second page for Saudi Arabia, tied to the main one by hreflang. A new address needs its lowercase 301s in `firebase.json`.

### noon Food page

`/noon-food-offers/` (and Arabic) comes from `data/noon-food.json`: codes and restaurant discounts read on noon Food's own site for a Dubai address, never from a coupon site. A code leaves after its `until` day, codes without one 30 days after `checked`, the restaurant list 14 days after it. To renew: open noon Food, correct the file, set `checked`. noon Food's site does not serve Saudi Arabia (its server answers "unserviceable country: sa", 2026-12-27).

The Saudi page has two more lists. `apps` in `data/ksa.json`, codes for Al Rajhi card holders, each with its official `source` and an `until` day. `shown`: codes the stores show on their own Saudi sites (no commission; `"tried": true` for the ones that worked in a Saudi cart, and those come first); each leaves 30 days after its `checked` day, or after its `until` day when the store gives one, so read them again before that.

### Saudi Arabia page

`/ksa/` and `/ar/ksa/` list the codes that work in Saudi Arabia. `data/ksa.json` holds the stores (keys of `brands.json`), their Saudi wording and the page's texts; codes, names and logos come from `brands.json`. When a listed brand gets a new code the build stops until its Saudi offer is written again and `forCode` is changed, and a brand that is `ended` leaves the page by itself. Add a store only after its code was seen working in a Saudi cart.

A visitor from Saudi Arabia stays on Saudi pages: `/ksa/`, the pages of its Gulf-only brands (`"region": "gcc"`) and the posts with `"region": "gcc"` have their own menu, logo link and footer (`sa_chrome` in `tools/build.pl`, words in `menu` of `data/ksa.json`), without the app pop-up. Only "Foodidu Egypt" in the footer leads out. The contact, privacy and terms pages are shared; opened from there (`#sa` in the address) they show the Saudi menu too.

### Amazon picks (affiliate)

`data/amazon-picks.json` lists products the owner chose on amazon.eg (product ID `asin`, `name` and a short `note` in English and Arabic). They show on the Amazon Egypt page. Every link gets the Associates tag and `rel="nofollow sponsored"`, with an affiliate disclosure above the list. Never add prices: Amazon allows only prices that update from Amazon itself. Edit them from the dashboard (إدارة المحتوى > اختيارات أمازون); the sections are hidden while the list is empty.

### Amazon deals (flash sale and deals by category)

`data/amazon-deals.json` adds a section on the Amazon Egypt page (`#amz-deals`): a flash-sale card that opens an amazon.eg page (`flash`, normally Today's Deals) and a "See the deals" button per category (`categories`: `key`, `node`, `icon`, `name` and `note` in English and Arabic). A button opens Amazon's search for that category with the `p_8` discount filter (`$AD_FILTER` in `tools/build.pl`, 20), the affiliate tag from `amazon-picks.json` and the page's language. **Never show that percentage or promise a discount:** the filter is loose. On 2026-11-22 about 69% of first-page products met a 20% filter and about 14% met a 50% filter, going by the prices Amazon showed. `node` is the number after `node=` (or `n:`) in an amazon.eg category link; check that it lists products, because some category pages are landing pages with no search behind them (the phones card uses "Mobile Phones & Communication" for that reason). Clicks are `brand_link_click` with `deal` = `flash` or the category's `key`. Edit it from the dashboard (إدارة المحتوى > عروض أمازون): add, edit, reorder and remove categories (paste an amazon.eg category link and press «جرّب اللينك»; test links carry no tag) and change the flash page.

`data/business.json` is Foodidu Business, the site for restaurants: the landing page `/business/` (laid out like a media agency's page: a wall of photos behind the headline, the marketing services, a photo gallery, our work, then the tools and the plans in short, the application form and FAQ) and one page per service with `"page"` not set to `false` (`/business/loyalty-program/`, `/business/qr-menu/`, `/business/restaurant-website/`, `/business/google-maps/`, `/business/visibility/`). A service can list real Foodidu brand pages as `examples` (brand keys from `brands.json`), shown right under its hero. Every text is `{ "en": …, "ar": … }`. Plans carry no prices on purpose ("monthly plan", "custom quote"); only promise what the team can deliver. The form saves on our own server and in the Google Sheet; the chosen services and plan are added at the top of `description`. The old `/partners/` URLs redirect here (`firebase.json`). These pages have their own look, like a media agency's site rather than the deals site: `layout(skin => 'biz')` swaps in their own header and footer (`biz_chrome`) and loads `static/css/biz.css`. The example pictures of each service (QR menu on a phone, loyalty card, QR stand, ordering website, code on Foodidu) are HTML drawn by `biz_mock` in `tools/build.pl`; the QR code on the stand is real and opens `/business/` (made by `node tools/qr.js`, checked with `node tools/qr.js --test`). The free tool `/business/qr-menu-generator/` (texts in `business.json` under `tool`) makes a code and a table card from any menu link in the browser: `static/js/qr.js` is the QR encoder (versions 1-10, level M, links up to 213 bytes, shared with tools/qr.js) and `static/js/qr-tool.js` draws the card as SVG, saves PNGs and prints 4 cards per A4 page. Nothing is sent to a server. Their share images (`static/img/og/biz-*.jpg`, in the agency look: the night, the page's photo behind its drawn example, and for the landing page a corner of its photo wall; JPEG because of the photos) and the social post and story for the free tool (`banners/business/`) are drawn by `http://localhost:5000/__tools/biz-art.html`; run it again after changing the business texts (the share images have their own short texts, `COPY` in that file). The owner's WhatsApp (`whatsapp` in `business.json`) shows as a floating button, next to the form, in the footer and on the free tool.

The pages per kind of place and the guides have a quick request in their hero (business name, contact person, phone) that saves like the full form, with a fixed note in `description`; the server therefore requires only the name, contact and phone. `audiences` in `business.json` adds one page per kind of place (`/business/cafes/`, `/business/cloud-kitchens/`): what is different about it, which services fit (each `tools` entry names a service key), FAQ and the quick form, which sets `businessType`. Write each one for a real difference; never make near-copies per city or cuisine. `guides` adds an article for restaurant owners at `/business/<key>/`, built from `sections` of these types: `cards` (with an optional `example`), `ideas` (each may link a `service`), `weeks`, `phrases`, `table` and `sheet`; a section with `print` gets a button that prints only that section. A guide with `for` (a service key) is shown as a band on that service page. Guides so far: the restaurant marketing plan and restaurant menu design; the landing page links it from the journey section, the cafés page has its own marketing ideas (`ideas` on an audience). Add a guide only when it answers real searches with real advice. The demo QR menu `/business/menu-demo/` (noindex, not in the sitemap; `data/menu-demo.json`, `static/js/menu-demo.js`, `static/css/menu-demo.css`) is a made-up restaurant, Didu Grill, that shows every QR menu feature: real food photos (free Unsplash photos in `static/img/menu-demo/`, 600×600, no brand logos), dish details, most ordered, prices in Arabic and English, the offer at the top, the table number from `?t=7`, search, a suggestion that completes the order (`suggest` on a dish), a group order with split bill, the waiter screen, loyalty stamps and Rate us. It says at the top that it is a demo. A group order works for a day on our own server (its backups hold it for ten days more) and every phone at the table asks for it every 2.5 seconds; when the server cannot be reached the group lives on one phone. On a computer it shows a QR code to open it on a phone. It uses `layout(bare => 1)`: no site header and footer. Every business page carries Foodidu Business as an `Organization` in its JSON-LD (`biz_org`, logo `static/img/biz/logo.png`); put the Google Business Profile link in `org.gbp` once the profile is verified. For search engines and AI assistants: the landing page is for restaurants anywhere in the world and names no country (the owner's choice, 2026-12-22), while the pages per service, per kind of place and the guides still name Egypt in their titles; the business pages do not show the "Get the app" card (`app-pop`), which is for diners; the landing page FAQ answers what Foodidu Business is, what it costs and what the free plan holds, in words that match the plans; its JSON-LD lists the plans as an `OfferCatalog` (a price only for the plan whose price text is "Free"); and the footer of every business page shows the page's own "Last updated" date (the same date as its `dateModified`), so editing one service moves only that page's date.

### Featured partner slot (can be sold)

`data/featured.json` puts one partner in a banner right under the home-page hero (English and Arabic). Set `partner` to a restaurant key from `restaurant-offers.json` or a brand key from `brands.json`; wording, logo and link are filled in from that partner, or write your own `title` / `text` / `cta` (`{ "en": …, "ar": … }`) and `url`. Set `"sponsored": true` when the partner pays: the label becomes **Sponsored / إعلان** and outside links get `rel="sponsored"`, as Google requires for paid links. The banner disappears after `until` (Cairo time) even if nobody rebuilds; set `"active": false` to remove it sooner. An unpaid partner whose code is already one of the three hero cards is not repeated here; a paid one always shows.

### Banners for social media and ads

Run `perl tools/serve.pl`, open `http://localhost:5000/__tools/banners.html`, tick what you need and click **Generate**. Everything is drawn from the data files, so after changing a code or an offer just generate again.

| Folder | Sizes | Use |
|---|---|---|
| `banners/partners/<key>/` | post 1080×1080, story 1080×1920 | "Now on Foodidu" banners to send to a partner to repost; each points to its Foodidu page. |
| `banners/ads/meta/` | feed 1080×1080, portrait 1080×1350, story 1080×1920, link 1200×628 | Facebook and Instagram ads. The story size is also the TikTok size. |
| `banners/ads/google/` | 300×250, 336×280, 728×90, 970×250, 300×600, 160×600, 320×100, 320×50 | Google Display image ads: JPEG under Google's 150 KB limit. |

Story layouts keep text out of the top 250 px and bottom 330 px that Instagram and TikTok cover. The ad tickets only offer partners with an exclusive code (`"exclusive": true` in `brands.json`), Rabbit and noon by default, because ad platforms can reject ads that show another company's logo without permission.

## Statistics, partner reports and what the pages send

**No cookies, so no cookie banner** (the owner's choice, December 2026). `static/js/site.js` ("statistics without cookies") sends page views and events to Google Analytics 4 itself instead of loading Google's gtag.js: gtag.js writes its `_ga` cookies whatever the settings (`client_storage: "none"` is ignored in GA4), and with consent "denied" its visits are left out of the reports. The hits have the same fields as gtag.js, but this way of sending them is not documented by Google: if the dashboard's visitor numbers ever drop to zero, look there first. A random number in `sessionStorage` ties the pages of one visit together and goes away with the tab, so a person who returns another day counts as a new visitor. Microsoft Clarity gets `consentv2` "denied" and sets no cookies either; every page view is a session of its own there. Nothing is counted on localhost, in a browser with Global Privacy Control, or after the "Don't count my visits" button on the privacy page (`localStorage.noStats`). Up to 22 December 2026 only visitors who accepted the old banner were counted, so don't compare numbers across that date. Anything new that sets a cookie needs the privacy policy (`content/privacy.*.html`) changed first.

**Events for partner reports** (Google Analytics 4). Each event carries `placement` (`home_hero`, `page_top`, `sidebar`, `featured`, `header`, `footer`, `app_section`, `page`):

| Event | Extra parameters | Use it for |
|---|---|---|
| `promo_code_copied` | `brand`, `code` | Codes copied per brand: the main number for a partner. |
| `brand_link_click` | `brand`, `link_domain` | Visits sent to the brand's own site. |
| `restaurant_order_click`, `restaurant_call_click` | `brand` | Restaurant pages: menu/order clicks and phone calls. |
| `featured_view`, `featured_click` | `brand`, `sponsored` | Views and clicks of the featured banner (proves what the slot is worth). |
| `day_deal_source_click` | `deal` | Clicks to a deal's official source. |
| `app_download_click` | `store` | Google Play button clicks. |
| `search`, `search_no_results` | `search_term` | What people look for; no-result searches are brands worth signing up. |
| `vendor_application_submitted` | `form`, `business_type`, `plan`, `saved_to` | Foodidu Business requests: `form` is `full` (the form at #join) or `quick` (the hero form); `saved_to` is `sheet`, `server` or both (`firestore` until December 2026). |
| `business_form_start` | `form` | Someone started typing in a business form; compare with the requests sent. |
| `business_whatsapp_click` | `placement` | WhatsApp clicks on the business pages (`header`, `page_top`, `floating_button`, `form_section`, `footer`, …). |
| `business_plan_click` | `plan` | "Choose this plan" clicks. |
| `qr_tool_download` | `kind` | The free QR tool: `card`, `code` or `print`. |

One-time setup in Google Analytics (Admin > Data display > Custom definitions > Create custom dimension, scope Event): add `brand`, `placement`, `code`, `sponsored`, `store`, `deal`, `search_term`, `form`, `business_type`, `plan`, `kind`. Then mark `promo_code_copied`, `vendor_application_submitted` and `business_whatsapp_click` as key events (Admin > Events; an event is listed there after it happens once). A partner's monthly number: Explore > Free form, rows `brand`, values `Event count`, filter `Event name = promo_code_copied`.

**Partner requests and the demo menu's group order go to our own server** (`https://app.foodidu.com/api/site/v1`, in the dashboard's repository: `src/server/site-api/`, described in its `docs/WEBSITE.md`). `static/js/site.js` sends every request there and to the Google Sheet, so none is lost; the team reads them at app.foodidu.com/website/requests. The address is `$SITE_API` in `tools/build.pl`; to try the forms on this computer: `SITE_API=http://localhost:3100/api/site/v1 FORM_URL=http://localhost:3100/none perl tools/build.pl`, with the dashboard running next to it and `DATABASE_FILE` set for it. Without `FORM_URL` the trial goes into the real Google Sheet, which writes to the owner.

**Firebase is out of the website** since 28 December 2026 (the owner's choice): no hosting, no database. What is left of it: `firebase.json` holds the redirects and headers our own server reads, and the old page `/dashboard/` uses "Sign in with Google" from Firebase Authentication. The old records in the Firebase project (`vendorApplications`, `demoGroups`, `cookieConsent`, `userSessions`) are no longer written or read; `firestore.rules` stays in force there until the project is closed.

**The agency look:** since December 2026 the business pages look like a media agency's site, at the end of `static/css/biz.css` (`body.bz-ag`, set by `layout()` for the biz skin, not for the bare demo menu): a night-dark header, hero and footer, cream paper sections, big Lalezar headlines, and photos of people eating. The landing page (`body.bz-home`) is built part by part in `tools/build.pl` ("the landing page"): (1) the hero, a wall of 20 small photos drifting behind the headline (`hero.wall` in `business.json`; the *starred* words of `h1` are the yellow ones), with links to the three marketing services and to the software (the tools section) under its buttons, a turning "start free" sticker and a marquee of the services; (2) `manifesto`, one big sentence with photos between the words (`{name}`); (3) the marketing services (the services with `"agency": true` and `"page": false`: social media, ads, video) as three photo panels, the one under the pointer opens, each with a WhatsApp button that sends its own `wa` message; (4) the gallery (`gallery.items`, each photo of one `cat`; `static/js/site.js` shows one kind, and the first twelve until "show all"); (5) our work as cards; (6) the tools in short: a card per tool that opens its page, the `journey` as one strip, and links to the free QR tool, the first guide and the pages per kind of place; (7) the plans, whose lists fold open, and `plansNote` under them; then the form and the FAQ. A service page shows the service's `photo` behind its drawn example. Only write a marketing service's promises (`short`, `features`) when the team delivers them. The old preview address /business/v2/ redirects to /business/.

**Video for social media:** `http://localhost:5000/__tools/biz-video.html` makes the Foodidu Business promo for Reels, TikTok, Stories and Shorts (1080x1920, 22 seconds, no sound, Arabic and English) in the same look: the photo wall with the headline, the three marketing services over a full photo each, the software as a list, and "start free" with the address and the WhatsApp number. Its words come from `data/business.json`, so make it again after changing them. Every frame is encoded with the browser's WebCodecs, so nothing extra to install, and the file is saved as `banners/business/foodidu-agency-<lang>.mp4` (not in git, not deployed); "Contact sheet" saves eight frames as one picture to check the layout first. The full-screen photos are read from `banners/business/video-src/` when they are there (the comment at the top of the tool says how to get them), else the smaller ones of the site are used. It replaces `tools/anim-video.html`, whose animation left the site in December 2026.

**Photos:** `static/img/biz/ph/` holds the photos (WebP, up to 1200 px) and `static/img/biz/ph/wall/` small 480x640 copies of 20 of them for the hero wall and the sentence under it. They are free photos from unsplash.com (Unsplash License: free to use, no credit needed; never Unsplash+), chosen without brand logos and without alcohol. They are stock photos, not our shoots: never caption one as our work or as a client, and the gallery says they show the style we aim for. When the team has its own photos and videos, put them in the same folders and name them in `business.json`; a replaced photo needs a new file name, because browsers keep `/img/` files for 30 days. To add one from Unsplash, save `https://images.unsplash.com/<photo id>?w=1200&h=1200&fit=max&q=72&fm=webp`, and for the wall `?w=480&h=640&fit=crop&crop=faces,entropy&q=55&fm=webp`. Where each came from (unsplash.com/photos/…):

| File | Unsplash page |
|---|---|
| `pizza-pull` | images.unsplash.com/photo-1712652080841-9e480a2c43ec |
| `burger-wow` | images.unsplash.com/photo-1619683257259-8c27ee530308 |
| `chocolate-pour` | images.unsplash.com/photo-1541783245831-57d6fb0926d3 |
| `chef-lamps` | images.unsplash.com/photo-1577219491135-ce391730fb2c |
| `steak-fire` | images.unsplash.com/photo-1614119068601-483274e9dcb7 |
| `sushi-row` | images.unsplash.com/photo-1617196034796-73dfa7b1fd56 |
| `shawarma-spit` | images.unsplash.com/photo-1530469912745-a215c6b256ea |
| `latte-pour` | images.unsplash.com/photo-1507915135761-41a0a222c709 |
| `burger-cheese` | images.unsplash.com/photo-1773394985083-48ebbd05de99 |
| `pasta-fork` | images.unsplash.com/photo-1556761223-4c4282c73f77 |
| `camera-kitchen` | images.unsplash.com/photo-1796785570248-4eda1ee520f2 |
| `wings-sauce` | images.unsplash.com/photo-1766589221606-08bc21fa1acd |
| `burger-suit` | images.unsplash.com/photo-1529973565457-a60a2ccf750d |
| `pizza-steam` | images.unsplash.com/photo-1662938979428-ab8f34fff816 |
| `table-spread` | images.unsplash.com/photo-1755811248324-c70c1f10a7fd |
| `fudge-icecream` | images.unsplash.com/photo-1642220618391-72214d19711c |
| `chef-garnish` | images.unsplash.com/photo-1572715376701-98568319fd0b |
| `burger-lunch` | images.unsplash.com/photo-1708968975117-1780bea81f4a |
| `burger-wood` | images.unsplash.com/photo-1767065703793-7012f5fced19 |
| `sushi-boat` | images.unsplash.com/photo-1553621042-f6e147245754 |
| `latte-hold` | images.unsplash.com/photo-1550731358-491ded4af838 |
| `burger-booth` | images.unsplash.com/photo-1615525155940-ceda4d065bf4 |
| `chicken-dip` | images.unsplash.com/photo-1562967916-eb82221dfb92 |
| `chef-line` | images.unsplash.com/photo-1581349485608-9469926a8e5e |
| `burger-tower` | images.unsplash.com/photo-1761315413256-e149b40f577b |
| `plate-sauce` | images.unsplash.com/photo-1663530761401-15eefb544889 |
| `phone-food-photo` | person-taking-photo-of-food-ppUF8PVd-MA |
| `burger-floating` | floating-deconstructed-burger-with-ingredients-hyIE90CN6b0 |
| `filming-chef` | two-men-in-a-kitchen-preparing-food-on-a-plate-dHUWfL8e3Xk |
| `barista` | man-holding-teacup-YQ-m5BpbLNQ |
| `waiter-order` | waiter-taking-order-from-couple-in-restaurant-deEt6Xfk78M |
| `chef-serving` | a-person-standing-in-a-crowd-zkHjWgIrKpQ |
| `friends-table` | a-group-of-people-sitting-at-a-table-RS95hI7vPjM |
| `wrap-hand` | tortilla-wrap-with-vegetables-and-sauce-VYqqum8hJiI |
| `cafe-cake` | young-woman-with-blonde-hair-smiles-at-cafe-4WOjzrOME6o |
| `burger-hands` | a-person-holding-a-large-juicy-cheeseburger-with-bacon-PYvKy9IuAq4 |

**Our work:** `static/business/work/` holds websites we designed and built, to show restaurants what we can make, copied to the site as they are (their own HTML, CSS and JS). OVERFLOW, our best work (a burger ordering website with a full operations dashboard: kitchen display, orders, menu and prices, analytics, customers and stores, all sharing `localStorage` with the site), `/business/work/overflow/`, `/business/work/overflow/ar/` and `/business/work/overflow/dashboard/` (the dashboard is in English only; `best: true` and `flow` in `data/business.json` give it its own card), KOBAYA (a playful juice bar website: a first screen that changes colour with every drink, a machine to mix your own cup, a wheel of cups and a stamp card), `/business/work/kobaya/` and `/business/work/kobaya/ar/`, NILO gelato (a restaurant website), `/business/work/nilo/` (English) and `/business/work/nilo/ar/` (Arabic), KHABTA (a smash-burger restaurant website), `/business/work/khabta/` and `/business/work/khabta/ar/`, and TALG (an online store for ice cream bars), `/business/work/talg/` and `/business/work/talg/ar/`: every page is noindex (it is a showcase copy), says in its footer that the site is by Foodidu Business, has a pill back to /business/, and shares with the preview image `og.jpg`. Their forms and checkout send nothing and say so. NILO also has an owner's dashboard, `/business/work/nilo/dashboard/` and `/business/work/nilo/ar/dashboard/` (`assets/js/dashboard.js`, `assets/css/dashboard.css`): overview, the orders board, all orders (the last 14 days, with search, filters and a CSV download), a page for every order (`#order/<number>`: items, customer, branch, steps, cancel, print the receipt), flavors and branches. Its orders and numbers are sample data made in the browser (localStorage `nilo-dash`) and the page says so; the flavors sold out today, the "new" mark, branch hours and closures it sets are kept in localStorage `nilo-admin`, which `assets/js/data.js` applies on the NILO pages (they reload when it changes). `dash` in a `work` item adds a dashboard button to its card, and `dashboard` in `business.json` is a card of its own (picture `nilo/dashboard-cover.webp`, what it does, "Try the dashboard") after the websites of its service, on the landing page and on that service page. The covers are a laptop and a phone made from screenshots of the pages. `work` in `data/business.json` lists them: all of them as cards in "Our work" on the landing page (the first is the wide one), and the ones for a service (`service`) in full right under the hero of that service's page (`#work`, every other one with the screenshot on the other side). Present them as our work; never add claims that are not true (client names, results, numbers).

**Pages to try:** `static/test/` holds ideas to look at on a phone before they are built: copied to the site as they are, noindex, linked from nowhere. `/test/wheel/` is the turning table «ناكل إيه النهارده؟»: it stops at a kind of food and shows one of the Waffarha offers of `/feed/app-deals-v1.json` for the chosen area and up to 200 EGP (never an offer that needs one wallet, never one past its end; `K` in the page says which photos belong to which plate, so a chicken meal does not come as a burger). Delete a page once it is built or dropped.

**Email for every request:** `tools/apps-script-notify.gs` goes into the Apps Script of the "Vendor Requests" sheet (Extensions > Apps Script, a new file, then run `setupNotify` once). Every 5 minutes it emails each new row to the owner, with a WhatsApp link to the restaurant and a link to the dashboard. The dashboard marks requests that came in since the last visit as new.

## Dashboard: foodidu.com/dashboard/

An internal page (noindex, not in the sitemap) built by `tools/build.pl` with `static/js/dashboard.js` and `static/css/dashboard.css`.

- **Overview and Content** come from the data files at build time: every code with its last check (warns after 30 days, flags 45+), restaurant offers and when they end, day deals, the featured slot, and setup warnings. Anyone with the link can see this part; it is the same information the site already shows.
- **Visitors** (Google Analytics 4) and **Google** (Search Console) load only after signing in with Google; the data are protected by Google's own permissions. **Partner applications** are on the new dashboard, app.foodidu.com/website/requests.

One-time setup:
1. Firebase console > Authentication > Get started > Sign-in method > Google > Enable. Then Settings > Authorized domains > Add domain: `foodidu.com`.
2. Enable these APIs for the `foodidu-website` Google Cloud project: Google Analytics Data API, Google Analytics Admin API, Google Search Console API.
3. In Google Analytics, register the custom dimensions listed in the section above, so the per-brand report and searches appear.

Google's sign-in token lasts an hour; after that the dashboard shows "Reconnect Google".

### Manage content (إدارة المحتوى)

Add, edit and delete codes (with extra codes), restaurant offers, day deals, the featured slot and the 3 home code cards from the dashboard, no code editor needed. `static/js/admin.js` reads `data/*.json` and `firebase.json` from GitHub, checks every field (required English and Arabic text, unique key and URL, Google title and description lengths, no duplicate titles), draws the logo tile and the share images in the browser with `static/js/art.js`, and saves all changes as one commit on `main`. The **Build and deploy** GitHub Action (`.github/workflows/deploy.yml`) then builds, runs the SEO audit and hands the build to foodidu.com's own server; the dashboard shows when it is live (about 2 minutes). If the audit fails, nothing is deployed.

- A page's `key` and URL never change after it is added (Google rankings). Deleting a brand or restaurant adds 301 redirects for its old URLs to the codes page; something still used by a day deal, the featured slot or the home cards cannot be deleted until that is changed.
- Uploaded logos get a new file name each time (`kfc-1a2b3c.webp`), because browsers keep `/img/` files for 30 days.
- The data files are written in one format (short objects on one line). Local edits are fine; **run `git pull` before editing locally**, because the dashboard commits to `main` too.

One-time setup:
- **GitHub token for the dashboard (per browser):** github.com/settings/personal-access-tokens/new, Repository access: only `foodidu_website`, Permissions: Contents = Read and write, Actions = Read-only. Paste it in the dashboard under إدارة المحتوى. It stays in that browser only; **Disconnect GitHub** removes it.

## Watch: is foodidu.com up?

`.github/workflows/watch.yml` opens the website and app.foodidu.com from outside about every 15 minutes (`tools/watch.py`): home page, sitemap, robots.txt, www, the dashboard, the app's codes, offers and places. When something is still down after four tries in 2.5 minutes, it opens an issue that names the owner, and GitHub sends that as an e-mail. When everything answers again, it closes the issue: one more e-mail. While it stays down, a reminder every 3 hours. It also warns when a certificate has less than 14 days left or no new build has come for 3 days.

- **The nightly build:** each look also starts "Build and deploy" when none has run yet that day in Cairo (`tools/nightly.py`), so codes and offers change within half an hour after midnight. The schedule in `deploy.yml` stays as the second way; GitHub brings it 5 hours late on average.
- GitHub starts scheduled jobs of this repository hours late, so each run starts the next one after 15 minutes (the wait timer of the environment `watch-pause` in the repo's Settings > Environments). The schedule in the file only sets the chain going again if it breaks.
- Test the e-mail: `gh workflow run watch.yml -f test_alarm=true`, or Actions > Watch foodidu.com > Run workflow with the box ticked. The test closes by itself with the next look.
- Stop it: Actions > Watch foodidu.com > ... > Disable workflow.

## AI assistants (ChatGPT, Gemini, Perplexity)

AI assistants describe Foodidu from what they find on the web. Three things on the site give them the facts first-hand:

- **`/about/` and `/ar/about/`**: what Foodidu is (the website and the iPhone/Android app), how codes are checked, Foodidu Business, every official link, the official logo, a row of real app screens and an FAQ. JSON-LD: `AboutPage` about the `Organization`, the app (`MobileApplication`) and the FAQ. Texts are the `ab_*` strings in `tools/build.pl`.
- **The app in JSON-LD** (`app_ld` in `tools/build.pl`, on the home page and `/about/`): both stores, the logo, and the screens in `static/img/app/<lang>/` as `screenshot`. These come from the App Store screenshots (`store_assets/screenshots/` in the app repo), resized to 540 px WebP; replace them when the app looks different (their address in the pages changes with the picture, so visitors get the new one at once). The `Organization` lists the stores and YouTube in `sameAs`.
- **`/llms.txt`**: a plain-text summary with the main pages, every Foodidu Business page (with the plans in one line), every brand's code page and every indexable best-places list, rebuilt from the data and the pages on every build (the business and best-places lines come from the titles and descriptions of the pages just built, kept in `@PAGES`).

Keep the same logo, name and description everywhere else too (App Store, Google Play, social profiles): assistants trust facts that agree across sources.

## SEO already in place

- Pre-rendered HTML for all 34 pages (no JS needed to read content).
- English/Arabic pairs linked with `hreflang` (+ `x-default`), canonical URLs, unique titles and descriptions per page and language, Arabic titles that target Arabic searches ("كود خصم كنتاكي").
- JSON-LD: Organization, WebSite, WebPage, BreadcrumbList, FAQPage, ItemList.
- Open Graph + Twitter images (1200×630) for every page in both languages.
- `sitemap.xml` with language alternates, `robots.txt`, real 404 page (no more "every URL returns the home page").
- Visitors always get the newest version of a page: `firebase.json` tells browsers to ask again each time (`max-age=0`), with one rule for `*.html` and one (`regex`) for addresses that end in `/`, which is every page. CSS and JS have a hash in their name and are kept for a year; images for 30 days, so give a replaced image a new name.
- 301 redirects from the old URLs (`/KFC-PromoCode/index.html`, `/pages/...`) in `firebase.json`.
- Fast: ~20 KB (gzipped) of HTML+CSS+JS on the home page, fingerprinted assets cached for a year, analytics loaded after the page.

## After deploying (one time)

1. **Google Search Console**: add the `foodidu.com` property, then submit `https://foodidu.com/sitemap.xml`. Use "URL inspection → Request indexing" for `/`, `/ar/` and the top brand pages.
2. **Bing Webmaster Tools**: import the site from Search Console (Bing also powers some AI search results).
3. Check a brand page in Google's [Rich Results Test](https://search.google.com/test/rich-results) and the share preview in [opengraph.xyz](https://www.opengraph.xyz/).
4. Share brand pages on Facebook/Instagram/TikTok with their direct links; every page has its own share image.
