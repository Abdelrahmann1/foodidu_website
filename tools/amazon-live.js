// Amazon product images and prices for the owner's picks (data/amazon-picks.json), from Amazon's Creators API,
// written to data/amazon-live.json (not in git) for tools/build.pl. The deploy workflow runs it before every build with the
// AMAZON_CREATORS_ID / AMAZON_CREATORS_SECRET secrets (credential version 3.2 unless AMAZON_CREATORS_VERSION says otherwise).
// amazon.eg's IP License: product images are never stored, only their Amazon URL and for 24 hours at most; other product data
// at most 24 hours; every price shows when it was fetched. So it runs on every build, and the build ignores data older than a day.
// Any failure (no keys, account not eligible yet, Amazon down) leaves the picks as plain cards and never stops the deploy.
"use strict";
const fs = require("fs");
const path = require("path");

const ROOT = path.join(__dirname, "..");
const OUT = path.join(ROOT, "data", "amazon-live.json");
const TOKEN_URL = { "3.1": "https://api.amazon.com/auth/o2/token", "3.2": "https://api.amazon.co.uk/auth/o2/token", "3.3": "https://api.amazon.co.jp/auth/o2/token" };
const API = "https://creatorsapi.amazon/catalog/v1/getItems";
const RESOURCES = ["images.primary.medium", "images.primary.large", "offersV2.listings.price", "offersV2.listings.availability", "offersV2.listings.isBuyBoxWinner"];
const SELLABLE = /^(IN_STOCK|IN_STOCK_SCARCE|LEADTIME|AVAILABLE_DATE|PREORDER|UNKNOWN)$/;

// GitHub shows these lines as notes on the run, readable without signing in
function note(level, msg) { console.log(`::${level} title=Amazon picks::${msg}`); }

async function post(url, body, headers) {
  const r = await fetch(url, { method: "POST", headers: { "content-type": "application/json", ...headers }, body: JSON.stringify(body) });
  const text = await r.text();
  let json = null;
  try { json = JSON.parse(text); } catch (e) {}
  if (!r.ok) {
    const why = json && (json.errors ? json.errors.map((e) => `${e.code}: ${e.message}`).join("; ") : json.error_description || json.error || json.message);
    throw new Error(`${new URL(url).host} answered ${r.status}${why ? ` (${why})` : ""}`);
  }
  return json || {};
}

function image(img) { return img && img.url ? { url: img.url, w: img.width, h: img.height } : null; }

async function main() {
  fs.rmSync(OUT, { force: true });
  const id = process.env.AMAZON_CREATORS_ID, secret = process.env.AMAZON_CREATORS_SECRET;
  if (!id || !secret) return note("notice", "no AMAZON_CREATORS_ID / AMAZON_CREATORS_SECRET secrets: the picks stay without images and prices");
  const version = (process.env.AMAZON_CREATORS_VERSION || "3.2").replace(/^v/i, "");
  if (!TOKEN_URL[version]) return note("warning", `unknown credential version "${version}" (3.1, 3.2 or 3.3)`);

  const picks = JSON.parse(fs.readFileSync(path.join(ROOT, "data", "amazon-picks.json"), "utf8"));
  const asins = [...new Set((picks.items || []).map((p) => p.asin))];
  if (!asins.length) return;
  const marketplace = new URL(picks.store).host;   // www.amazon.eg

  const tok = await post(TOKEN_URL[version], { grant_type: "client_credentials", client_id: id, client_secret: secret, scope: "creatorsapi::default" });
  if (!tok.access_token) throw new Error("no access token in Amazon's answer");

  const items = {}, missing = [];
  for (let i = 0; i < asins.length; i += 10) {   // GetItems takes up to 10 ASINs
    const res = await post(API, { itemIds: asins.slice(i, i + 10), itemIdType: "ASIN", marketplace, partnerTag: picks.tag, resources: RESOURCES },
      { authorization: `Bearer ${tok.access_token}`, "x-marketplace": marketplace });
    const got = (res.itemsResult || res.itemResults || {}).items || [];
    for (const it of got) {
      const ls = (it.offersV2 && it.offersV2.listings) || [];
      const offer = ls.find((o) => o.isBuyBoxWinner) || ls[0];
      const money = offer && offer.price && offer.price.money;
      const stock = offer && offer.availability && offer.availability.type;
      const prim = (it.images && it.images.primary) || {};
      items[it.asin] = {
        img: image(prim.medium),
        big: image(prim.large),
        price: money && money.amount > 0 && (!stock || SELLABLE.test(stock)) ? { amount: money.amount, currency: money.currency } : null,
      };
    }
    for (const e of res.errors || []) missing.push(e.message || e.code);
  }
  fs.writeFileSync(OUT, JSON.stringify({ fetched: new Date().toISOString(), items }, null, 1) + "\n");
  const priced = Object.values(items).filter((x) => x.price).length;
  note("notice", `${Object.keys(items).length} of ${asins.length} picks from Amazon, ${priced} with a price` + (missing.length ? `. Not returned: ${missing.join("; ")}` : ""));
}

main().catch((e) => { fs.rmSync(OUT, { force: true }); note("warning", `${e.message}: the picks stay without images and prices`); });
