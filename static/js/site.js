/* Foodidu — site behaviour. No dependencies. Loaded with `defer`. */
(function () {
  "use strict";
  window.FoodiduCore = {   // for the other scripts
    loadCore: function () { return loadCore(); },   // Firebase (the demo menu's group order)
    track: function (name, params) { track(name, params); }
  };

  var doc = document.documentElement;
  var DATA = {};
  try { DATA = JSON.parse(document.getElementById("fd-data").textContent); } catch (e) {}
  var T = DATA.t || {};
  var LS = {
    get: function (k) { try { return localStorage.getItem(k); } catch (e) { return null; } },
    set: function (k, v) { try { localStorage.setItem(k, v); } catch (e) {} },
    del: function (k) { try { localStorage.removeItem(k); } catch (e) {} }
  };

  /* ---------- Amazon images and prices ----------
     They come from Amazon's Creators API on each build and may show for a day at most (amazon.eg IP License).
     If no build has replaced the page since, drop them: the card falls back to its icon and the owner's text. */
  Array.prototype.forEach.call(document.querySelectorAll("[data-exp]"), function (el) {
    if (+el.getAttribute("data-exp") < Date.now()) el.parentNode.removeChild(el);
  });

  /* ---------- the contact and legal pages, opened from a Saudi page (#sa): the Saudi header and footer (sa_chrome in tools/build.pl) ---------- */
  var saChrome = location.hash === "#sa" && document.getElementById("sa-chrome");
  if (saChrome) {
    var saParts = document.importNode(saChrome.content, true);
    ["header", "footer"].forEach(function (x) { var old = document.querySelector(".site-" + x); if (old) old.parentNode.replaceChild(saParts.querySelector(".site-" + x), old); });
    Array.prototype.forEach.call(document.querySelectorAll("#app-pop, main .crumbs"), function (el) { el.parentNode.removeChild(el); });
  }

  /* ---------- header: menu + scrolled state ---------- */
  var header = document.querySelector(".site-header");
  var menuBtn = document.querySelector(".menu-btn");
  var nav = document.getElementById("site-nav");
  var backdrop = document.querySelector(".nav-backdrop");
  function setMenu(open) {
    if (!menuBtn || !nav) return;
    menuBtn.setAttribute("aria-expanded", String(open));
    nav.classList.toggle("open", open);
    doc.classList.toggle("menu-open", open);
    if (backdrop) {
      if (open) { backdrop.hidden = false; requestAnimationFrame(function () { backdrop.classList.add("show"); }); }
      else { backdrop.classList.remove("show"); setTimeout(function () { if (!nav.classList.contains("open")) backdrop.hidden = true; }, 300); }
    }
    if (open) { var first = nav.querySelector("a"); if (first) setTimeout(function () { first.focus({ preventScroll: true }); }, 50); }
  }
  if (menuBtn && nav) {
    menuBtn.addEventListener("click", function () { setMenu(menuBtn.getAttribute("aria-expanded") !== "true"); });
    if (backdrop) backdrop.addEventListener("click", function () { setMenu(false); });
    nav.addEventListener("click", function (e) { if (e.target.closest("a")) setMenu(false); });
    document.addEventListener("keydown", function (e) {
      if (e.key === "Escape" && nav.classList.contains("open")) { setMenu(false); menuBtn.focus(); }
    });
    window.addEventListener("resize", function () { if (window.innerWidth > 1060 && nav.classList.contains("open")) setMenu(false); });
  }
  if (header) {
    // .at-top: the page is at its very top (the Foodidu Business landing page lets its hero show through the header then)
    var onScroll = function () { var down = window.scrollY > 8; header.classList.toggle("scrolled", down); header.classList.toggle("at-top", !down); };
    window.addEventListener("scroll", onScroll, { passive: true });
    onScroll();
  }

  /* ---------- best places: what is open now, and the rest of a long list ---------- */
  (function () {
    var cut = document.querySelector(".best-list.cut"), more = document.querySelector(".best-more"), btn = document.querySelector(".best-open");
    function all() { if (cut) cut.classList.remove("cut"); if (more) more.hidden = true; }
    if (more) more.addEventListener("click", function () { var next = cut && cut.children[7]; all(); var a = next && next.querySelector("a"); if (a) a.focus({ preventScroll: true }); });
    function toHash() { var el = /^#p-\w+$/.test(location.hash) && document.getElementById(location.hash.slice(1)); if (el && cut && cut.contains(el)) { all(); el.scrollIntoView(); } }
    toHash(); window.addEventListener("hashchange", toHash);
    if (!btn) return;
    var D = ["Sat", "Sun", "Mon", "Tue", "Wed", "Thu", "Fri"], now;
    try {
      now = {};
      new Intl.DateTimeFormat("en-US", { timeZone: "Africa/Cairo", weekday: "short", hour: "numeric", minute: "numeric", hourCycle: "h23" }).formatToParts(new Date()).forEach(function (x) { now[x.type] = x.value; });
    } catch (e) { return; }
    var today = D.indexOf(now.weekday), min = (+now.hour % 24) * 60 + +now.minute;
    if (today < 0 || isNaN(min)) return;
    function clock(t, half) { var m = /^(\d+)(?::(\d+))?(?: (AM|PM))?$/.exec(t); return m ? (m[1] % 12) * 60 + +(m[2] || 0) + ((m[3] || half) === "PM" ? 720 : 0) : NaN; }
    function openNow(text) {   // "Sat – Wed 10 AM–11:30 PM · Thu 9 AM–1 AM", as tools/places/build_data.py writes the hours
      return text.split(" · ").some(function (line) {
        var m = /^(?:Daily |([A-Z][a-z]{2})(?:\s*–\s*([A-Z][a-z]{2}))? )?(.+)$/.exec(line);
        if (!m) return false;
        var a = m[1] ? D.indexOf(m[1]) : 0, b = m[1] ? D.indexOf(m[2] || m[1]) : 6;
        function on(d) { return a <= b ? d >= a && d <= b : d >= a || d <= b; }
        if (/^Open 24 hours$/.test(m[3])) return on(today);
        return m[3].split(", ").some(function (span) {
          var t = span.split("–"); if (t.length !== 2) return false;
          var to = clock(t[1]), from = clock(t[0], (/(AM|PM)$/.exec(t[1]) || [])[1]);
          if (isNaN(from) || isNaN(to)) return false;
          return to > from ? on(today) && min >= from && min < to : (on(today) && min >= from) || (on((today + 6) % 7) && min < to);
        });
      });
    }
    var items = Array.prototype.slice.call(document.querySelectorAll(".best-list > li")), n = 0;
    items.forEach(function (li) {
      if (!li.dataset.h || !openNow(li.dataset.h)) return;
      n++; li.classList.add("is-open");
      var at = li.querySelector(".best-facts li > div");
      if (at) { var tag = document.createElement("b"); tag.className = "now"; tag.textContent = btn.querySelector("span").textContent; at.insertBefore(tag, at.firstChild); }
    });
    if (!n || n === document.querySelectorAll(".best-list > .best").length) return;   // nothing to leave out
    btn.querySelector("b").textContent = n;
    btn.hidden = false;
    btn.addEventListener("click", function () {
      var on = btn.getAttribute("aria-pressed") !== "true";
      btn.setAttribute("aria-pressed", String(on));
      document.querySelector("main").classList.toggle("only-open", on);
    });
  })();

  /* ---------- toast ---------- */
  var toast = document.getElementById("toast");
  var toastTimer;
  function showToast(msg, failed, go) {   // go: { url, brand }, a link to the brand's site next to the message
    if (!toast) return;
    toast.querySelector("span").textContent = msg;
    var link = toast.querySelector(".toast-go");
    if (link) {
      link.hidden = !go;
      if (go) { link.href = go.url; link.setAttribute("data-brand", go.brand); }
    }
    var didu = toast.querySelector("img");   // Didu celebrates a copied code and looks around when copying fails
    if (didu) didu.src = "/img/mascot/" + (failed ? "didu-search" : "didu-party") + ".svg";
    toast.classList.add("show");
    clearTimeout(toastTimer);
    toastTimer = setTimeout(function () { toast.classList.remove("show"); }, go ? 8000 : 2600);
  }

  /* ---------- partner-report events ----------
     Links marked data-track="event" (brand site, restaurant order/call, featured banner, Google Play, deal sources)
     send that event with their data-brand / data-store / data-deal / data-sponsored and where on the page they sit.
     data-track-view="event" sends once when at least half of the element has been on screen. */
  function placement(el) {
    return el.closest(".site-header") ? "header" : el.closest(".site-footer, .bz-foot") ? "footer" : el.closest(".feat-slot") ? "featured"
      : el.closest(".bz-float-wa") ? "floating_button" : el.closest(".bz-plans") ? "plans" : el.closest("#join") ? "form_section"
      : el.closest(".hero") ? "home_hero" : el.closest(".page-hero, .bz-hero") ? "page_top" : el.closest(".side") ? "sidebar"
      : el.closest(".app-band, .band") ? "app_section" : "page";
  }
  function trackParams(el) {
    var p = { placement: placement(el) };
    ["brand", "store", "deal", "sponsored", "plan"].forEach(function (k) { var v = el.getAttribute("data-" + k); if (v) p[k] = v; });
    if (el.host && el.host !== location.host) p.link_domain = el.host;
    return p;
  }
  document.addEventListener("click", function (e) {
    var el = e.target.closest && e.target.closest("[data-track]");
    if (el) track(el.getAttribute("data-track"), trackParams(el));
  });
  var viewed = document.querySelectorAll("[data-track-view]");
  if (viewed.length && "IntersectionObserver" in window) {
    var seen = new IntersectionObserver(function (entries) {
      entries.forEach(function (en) {
        if (!en.isIntersecting) return;
        seen.unobserve(en.target);
        track(en.target.getAttribute("data-track-view"), trackParams(en.target));
      });
    }, { threshold: 0.5 });
    viewed.forEach(function (el) { seen.observe(el); });
  }

  /* ---------- copy code ---------- */
  function legacyCopy(text) {
    return new Promise(function (resolve, reject) {
      var ta = document.createElement("textarea");
      ta.value = text; ta.setAttribute("readonly", ""); ta.style.position = "fixed"; ta.style.top = "0"; ta.style.opacity = "0";
      document.body.appendChild(ta); ta.select(); ta.setSelectionRange(0, text.length);
      var ok = false;
      try { ok = document.execCommand("copy"); } catch (e) {}
      ta.remove();
      ok ? resolve() : reject();
    });
  }
  function copyText(text) {
    if (navigator.clipboard && window.isSecureContext) {
      return navigator.clipboard.writeText(text).catch(function () { return legacyCopy(text); });
    }
    return legacyCopy(text);
  }
  // a long code on a narrow ticket (GFIRSTORDER250 on a 3-column page): drop the word "Copy" (the icon stays), then the
  // letter spacing and size, so the whole code always shows instead of ending in "…"
  function fitCodes() {
    document.querySelectorAll(".code-btn[data-code]").forEach(function (b) {
      var c = b.querySelector(".code");
      if (!c) return;
      b.classList.remove("tight", "tighter");
      if (c.scrollWidth > c.clientWidth + 1) b.classList.add("tight");
      if (c.scrollWidth > c.clientWidth + 1) b.classList.add("tighter");
    });
  }
  fitCodes();
  var fitTimer;
  window.addEventListener("resize", function () { clearTimeout(fitTimer); fitTimer = setTimeout(fitCodes, 150); });
  if (document.fonts && document.fonts.ready) document.fonts.ready.then(fitCodes);

  document.addEventListener("click", function (e) {
    var btn = e.target.closest("[data-code]");
    if (!btn) return;
    var code = btn.getAttribute("data-code");
    var label = btn.querySelector(".act-label");
    copyText(code).then(function () {
      btn.classList.add("copied");
      if (label) label.textContent = T.copied || "Copied";
      var site = btn.getAttribute("data-go");
      showToast((T.copiedToast || "Code {code} copied").replace("{code}", code), false, site && { url: site, brand: btn.getAttribute("data-brand") || "" });
      setTimeout(function () { btn.classList.remove("copied"); if (label) label.textContent = T.copy || "Copy"; }, 2400);
      track("promo_code_copied", { brand: btn.getAttribute("data-brand") || "", code: code, placement: placement(btn) });
    }, function () {
      var codeEl = btn.querySelector(".code");
      if (codeEl && window.getSelection) { var sel = window.getSelection(); sel.removeAllRanges(); var rg = document.createRange(); rg.selectNodeContents(codeEl); sel.addRange(rg); }
      showToast(T.copyFail || "Copy failed, select the code manually", true);
    });
  });

  /* ---------- day deals: mark today's offers (Cairo time) and move them first ---------- */
  var ddCards = document.querySelectorAll(".dday[data-days]");
  if (ddCards.length) {
    var today = "";
    try { today = new Intl.DateTimeFormat("en-US", { weekday: "short", timeZone: "Africa/Cairo" }).format(new Date()).toLowerCase().slice(0, 3); }
    catch (e) { today = ["sun", "mon", "tue", "wed", "thu", "fri", "sat"][new Date().getDay()]; }
    ddCards.forEach(function (card) {
      if ((" " + card.getAttribute("data-days") + " ").indexOf(" " + today + " ") === -1) return;
      var dayGroup = card.closest(".group[id]");   // on the day-deals page, only today's group lights up
      if (dayGroup && dayGroup.id !== today) return;
      card.classList.add("is-today");
      var tag = card.querySelector(".today-tag");
      if (tag) tag.hidden = false;
      var li = card.parentElement, list = li && li.parentElement;
      if (list && list.firstElementChild !== li) list.insertBefore(li, list.firstElementChild);
    });
    var tile = document.querySelector('.dd-week [data-day="' + today + '"]');   // home: the week, today's leaf says "Today!"
    if (tile) { tile.classList.add("is-today"); tile.setAttribute("aria-current", "date"); tile.querySelectorAll("b > span").forEach(function (el) { el.hidden = !el.hidden; }); }
    var week = ["sat", "sun", "mon", "tue", "wed", "thu", "fri"], t = week.indexOf(today);
    document.querySelectorAll(".home-dd .dday-list").forEach(function (list) {   // home: today first, then the days coming up
      if (t < 0) return;
      var soon = function (li) { var c = li.querySelector(".dday[data-days]"); if (!c) return 9; return Math.min.apply(null, c.getAttribute("data-days").split(" ").map(function (d) { var i = week.indexOf(d); return i < 0 ? 9 : (i - t + 7) % 7; })); };
      Array.prototype.slice.call(list.children).sort(function (a, b) { return soon(a) - soon(b); }).forEach(function (li) { list.appendChild(li); });
    });
  }

  /* ---------- featured partner slot: gone once its end date has passed (Cairo time), even before a rebuild ---------- */
  var slots = document.querySelectorAll("[data-until]");
  if (slots.length) {
    var ymd = "";
    try { ymd = new Intl.DateTimeFormat("en-CA", { timeZone: "Africa/Cairo", year: "numeric", month: "2-digit", day: "2-digit" }).format(new Date()); }
    catch (e) { ymd = new Date().toISOString().slice(0, 10); }
    slots.forEach(function (el) { if (ymd > el.getAttribute("data-until")) el.parentNode.removeChild(el); });
  }

  /* ---------- what a search matches ----------
     Every word typed has to be there, spelled the Arabic way or not (أ/ا, ة/ه, ى/ي), in any order. Words like "code" or
     "عروض" are left out: everything here is a code or an offer. */
  var NOISE = /^(?:ال)?(?:كود|اكواد|كوبون|كوبونات|خصم|خصومات|عرض|عروض)$|^(?:promo|codes?|coupons?|offers?|deals?|discounts?)$/;
  function norm(s) {
    return (s || "").toLowerCase().replace(/[ً-ْـ]/g, "").replace(/[أإآ]/g, "ا").replace(/ة/g, "ه").replace(/ى/g, "ي")
      .replace(/چ/g, "ج").replace(/ڤ/g, "ف").replace(/پ/g, "ب").replace(/گ/g, "ك");
  }
  function words(q) {
    var all = norm(q).split(/\s+/).filter(Boolean), some = all.filter(function (w) { return !NOISE.test(w); });
    return (some.length ? some : all).map(function (w) { return w.length > 4 ? w.replace(/^ال/, "") : w; });
  }
  function has(text, ws) { return ws.every(function (w) { return text.indexOf(w) !== -1; }); }
  // the offers come from their own file, fetched once, when the search box is first used
  var offersFile;
  function loadOffers(url) {
    return offersFile || (offersFile = fetch(url).then(function (r) { if (!r.ok) throw new Error("offers " + r.status); return r.json(); }).then(function (rows) {
      return rows.map(function (r) {   // [name, what it is, link, saving in % (-1: a whole kind of food, -2: a list of the guide), other words that find it]
        var name = norm(r[0]), text = name + " " + norm(r[1]);
        return { n: r[0], o: r[1], u: r[2], pct: r[3], in: [name, text, text + " " + norm(r[4])] };
      });
    }));
  }
  function findOffers(rows, q) {   // the kinds of food first, then the offers with the words in their name, in what they are, in their area or kind
    var ws = words(q), out = [[], [], [], []];
    if (norm(q).trim().length < 2) return [];
    rows.forEach(function (r) {
      if (r.pct === -2) return;
      if (r.pct < 0) { if (has(r.in[2], ws)) out[0].push(r); return; }
      for (var i = 0; i < 3; i++) if (has(r.in[i], ws)) { out[i + 1].push(r); return; }
    });
    return out[0].concat(out[1], out[2], out[3]);
  }
  function findGuide(rows, q) {   // the lists of the guide to the best places: the country first, then the cities, then the areas
    var ws = words(q);
    return norm(q).trim().length < 2 ? [] : rows.filter(function (r) { return r.pct === -2 && has(r.in[2], ws); });
  }

  /* ---------- filters (chips) + query ---------- */
  var list = document.querySelector("[data-filterable]");
  if (list) {
    var state = { cat: "all", region: "all", q: "" };
    var items = Array.prototype.slice.call(list.querySelectorAll("[data-cat]"));
    var groups = Array.prototype.slice.call(document.querySelectorAll("[data-group]"));
    var empty = document.querySelector("[data-empty]");
    var params = new URLSearchParams(location.search);
    state.q = (params.get("q") || "").trim();
    if (state.q) { var qi = document.getElementById("q"); if (qi) qi.value = state.q; }
    var hashCat = location.hash.slice(1);

    var apply = function () {
      var shown = 0, ws = words(state.q);
      items.forEach(function (it) {
        var ok = (state.cat === "all" || it.getAttribute("data-cat") === state.cat) &&
                 (state.region === "all" || /(^| )all( |$)/.test(it.getAttribute("data-region")) ||
                  (" " + it.getAttribute("data-region") + " ").indexOf(" " + state.region + " ") !== -1) &&
                 (!state.q || has(norm(it.getAttribute("data-search")), ws));
        it.hidden = !ok;
        if (ok) shown++;
      });
      groups.forEach(function (g) { g.hidden = !g.querySelector("[data-cat]:not([hidden])"); });
      list.classList.toggle("narrowed", state.region !== "all" || !!state.q);
      if (empty) empty.hidden = shown !== 0;
    };
    document.querySelectorAll("[data-filter]").forEach(function (chip) {
      var kind = chip.getAttribute("data-filter");
      var val = chip.getAttribute("data-value");
      if (kind === "cat" && hashCat && val === hashCat) state.cat = val;
      chip.addEventListener("click", function () {
        state[kind] = val;
        if (kind === "cat") state.q = "";
        document.querySelectorAll('[data-filter="' + kind + '"]').forEach(function (c) {
          c.setAttribute("aria-pressed", String(c === chip));
        });
        apply();
      });
    });
    document.querySelectorAll('[data-filter="cat"]').forEach(function (c) {
      c.setAttribute("aria-pressed", String(c.getAttribute("data-value") === state.cat));
    });
    apply();
    window.addEventListener("hashchange", function () {
      var chip = document.querySelector('[data-filter="cat"][data-value="' + location.hash.slice(1).replace(/[^\w-]/g, "") + '"]');
      if (chip) { chip.click(); var t = document.getElementById("codes"); if (t) t.scrollIntoView(); }
    });
    if (hashCat && state.cat !== "all") {
      var target = document.getElementById("codes");
      if (target) setTimeout(function () { target.scrollIntoView(); }, 0);
    }
  }

  /* ---------- the footer's long lists: folded on a phone, always open on a wider screen ---------- */
  var folds = document.querySelectorAll(".foot-d");
  if (folds.length && window.matchMedia) {
    var narrow = window.matchMedia("(max-width: 640px)");
    var fold = function () { folds.forEach(function (d) { d.open = !narrow.matches; d.firstElementChild.tabIndex = narrow.matches ? 0 : -1; }); };
    fold();
    if (narrow.addEventListener) narrow.addEventListener("change", fold);
  }

  /* ---------- search with suggestions: the brands with codes (in the page), then the offers and the guide (loadOffers) ---------- */
  var form = document.querySelector("form.search");
  if (form && DATA.brands) {
    var input = form.querySelector("input");
    var box = form.querySelector(".search-results");
    var offersUrl = form.getAttribute("data-offers"), offersPage = form.getAttribute("data-offers-page");
    var offers = offersUrl ? null : [];   // null: not here yet
    var active = -1;
    var missTimer, missed = [];
    DATA.brands.forEach(function (b) { b.k = norm(b.s); });
    var findBrands = function (q) { var ws = words(q); return ws.length ? DATA.brands.filter(function (b) { return has(b.k, ws); }) : []; };
    var getOffers = function () {
      return offers ? Promise.resolve(offers) : loadOffers(offersUrl).catch(function () { return []; }).then(function (rows) { offers = rows; return rows; });
    };
    var hide = function () { box.hidden = true; input.setAttribute("aria-expanded", "false"); input.removeAttribute("aria-activedescendant"); };
    var head = function (text) { var li = document.createElement("li"); li.className = "r-head"; li.setAttribute("role", "presentation"); li.textContent = text; box.appendChild(li); };
    var row = function (url, pic, name, text) {
      var li = document.createElement("li"), a = document.createElement("a"), wrap = document.createElement("span");
      li.setAttribute("role", "option"); li.id = "sr-" + box.querySelectorAll("a").length;
      a.href = url;
      [["r-name", name], ["r-offer", text]].forEach(function (p) { if (!p[1]) return; var s = document.createElement("span"); s.className = p[0]; s.dir = "auto"; s.textContent = p[1]; wrap.appendChild(s); });
      if (pic) a.appendChild(pic);
      a.appendChild(wrap); li.appendChild(a); box.appendChild(li);
      return a;
    };
    var logo = function (src) { var img = document.createElement("img"); img.src = src; img.alt = ""; img.width = img.height = 38; return img; };
    var badge = function (pct) {   // an offer has no picture: its saving, a fork for a kind of food, a pin for a list of the guide
      var s = document.createElement("span");
      s.className = "r-pct";
      if (pct > 0) s.textContent = pct + "%";
      else s.innerHTML = '<svg class="icon" viewBox="0 0 24 24" aria-hidden="true"><use href="' + (pct === -2 ? "#ic-pin" : box.getAttribute("data-icon")) + '"/></svg>';
      return s;
    };
    var render = function () {
      var q = input.value.trim();
      active = -1;
      clearTimeout(missTimer);
      if (!norm(q)) { hide(); return; }
      var hits = findBrands(q), more = offers ? findOffers(offers, q) : [], best = offers ? findGuide(offers, q) : [];
      var some = best.length ? 5 : 8;   // offers in the list
      box.innerHTML = "";
      if (!hits.length && !more.length && !best.length) {
        if (!offers) { hide(); return; }   // the offers are on their way: render() runs again when they arrive
        var li = document.createElement("li");
        li.className = "r-empty";
        var didu = document.createElement("img");
        didu.className = "didu"; didu.src = "/img/mascot/didu-search.svg"; didu.alt = ""; didu.width = didu.height = 56;
        li.append(didu, T.noResults || "Nothing found");
        box.appendChild(li);
        // brands people look for that we don't have yet = partnership leads (sent once the typing stops)
        if (q.length >= 3) missTimer = setTimeout(function () { if (missed.indexOf(q) === -1) { missed.push(q); track("search_no_results", { search_term: q.slice(0, 80) }); } }, 1500);
      }
      if (hits.length) {
        if (more.length || best.length) head(T.srCodes || "Promo codes");
        hits.slice(0, more.length || best.length ? 4 : 6).forEach(function (b) { row(b.u, logo(b.l), b.n, b.o); });
      }
      if (more.length) {
        head(T.srOffers || "Offers");
        more.slice(0, some).forEach(function (r) { row(r.u, badge(r.pct), r.n, r.o); });
        if (more.length > some) row(offersPage + "?q=" + encodeURIComponent(q), null, (T.srAll || "All results ({n})").replace("{n}", more.length)).className = "r-all";
      }
      if (best.length) {
        head(T.srGuide || "Best places");
        best.slice(0, 4).forEach(function (r) { row(r.u, badge(r.pct), r.n, r.o); });
      }
      box.scrollTop = 0;
      box.hidden = false;
      input.setAttribute("aria-expanded", "true");
    };
    var move = function (d) {
      var links = box.querySelectorAll("a");
      if (!links.length) return;
      active = active < 0 && d < 0 ? links.length - 1 : (active + d + links.length) % links.length;
      links.forEach(function (l, i) { l.classList.toggle("active", i === active); });
      links[active].scrollIntoView({ block: "nearest" });
      input.setAttribute("aria-activedescendant", "sr-" + active);
    };
    ["focus", "input"].forEach(function (on) {
      input.addEventListener(on, function () {
        render();
        if (!offers) getOffers().then(function () { if (document.activeElement === input) render(); });
      });
    });
    input.addEventListener("keydown", function (e) {
      if (e.key === "ArrowDown") { e.preventDefault(); move(1); }
      else if (e.key === "ArrowUp") { e.preventDefault(); move(-1); }
      else if (e.key === "Escape") hide();
      else if (e.key === "Enter" && active > -1) { e.preventDefault(); box.querySelectorAll("a")[active].click(); }
    });
    document.addEventListener("click", function (e) { if (!form.contains(e.target)) hide(); });
    form.addEventListener("submit", function (e) {
      var q = input.value.trim(), hits = findBrands(q);
      if (q) track("search", { search_term: q.slice(0, 80) });
      if (hits.length === 1) { e.preventDefault(); location.href = hits[0].u; }
      else if (!hits.length && q && offersPage) {   // no code: the offers, when they have it; else the codes page says so
        e.preventDefault();
        getOffers().then(function (rows) {
          var best = findGuide(rows, q);
          if (findOffers(rows, q).length) location.href = offersPage + "?q=" + encodeURIComponent(q);
          else if (best.length) location.href = best[0].u;   // an area or a kind of food that only the guide has
          else form.submit();
        });
      }
    });
  }

  /* ---------- /offers/?q=...: what the search found among the offers ---------- */
  var found = document.getElementById("offer-results");
  var asked = found ? (new URLSearchParams(location.search).get("q") || "").trim() : "";
  if (asked && form) {
    loadOffers(form.getAttribute("data-offers")).then(function (rows) {
      var hits = findOffers(rows, asked), ul = found.querySelector("ul"), card = found.querySelector("template").content;
      form.querySelector("input").value = asked;
      found.querySelector("h2 bdi").textContent = asked;
      hits.forEach(function (r) {
        var li = card.cloneNode(true).querySelector("li"), pct = li.querySelector(".ofr-pct");
        if (r.pct > 0) pct.querySelector("bdi").textContent = r.pct + "%"; else pct.remove();
        li.querySelector("h3").textContent = r.n;
        li.querySelector("p").textContent = r.o;
        li.querySelector("a").href = r.u;
        ul.appendChild(li);
      });
      found.querySelector(".empty").hidden = hits.length > 0;
      found.hidden = false;
    }, function () {});
  }

  /* ---------- Foodidu Business request forms: the full one (#join) and the quick one in the hero ---------- */
  // Two independent copies, so a request is never lost: the Google Sheet (Apps Script) and Firestore (see firestore.rules).
  function sendLead(form, status, data, kind, extra) {
    var btn = form.querySelector('button[type="submit"]'), label = btn.textContent;
    btn.disabled = true; btn.textContent = T.sending || "Sending…";
    status.hidden = true;
    data.language = doc.lang;
    var body = new URLSearchParams();
    Object.keys(data).forEach(function (k) { body.append(k, data[k]); });
    var toSheet = fetch(DATA.formUrl, { method: "POST", headers: { "Content-Type": "application/x-www-form-urlencoded" }, body: body.toString() })
      .then(function (r) { if (!r.ok) throw new Error("sheet " + r.status); });
    var toDb = withTimeout(loadCore().then(function (db) {
      return db.collection("vendorApplications").add(Object.assign({}, data, { page: location.pathname, createdAt: window.firebase.firestore.FieldValue.serverTimestamp() }));
    }), 15000);
    settle([toSheet, toDb]).then(function (ok) {
      if (ok[0] || ok[1]) {
        status.className = "form-status ok"; status.textContent = T.formOk || "Thanks!";
        form.reset();
        track("vendor_application_submitted", Object.assign({ form: kind, business_type: data.businessType || "", saved_to: [ok[0] ? "sheet" : "", ok[1] ? "firestore" : ""].filter(Boolean).join("+") }, extra));
      } else {
        status.className = "form-status err"; status.textContent = T.formErr || "Something went wrong.";
      }
      status.hidden = false;
      btn.disabled = false; btn.textContent = label; status.focus();
    });
  }
  var vform = document.getElementById("vendor-application-form");
  if (vform && DATA.formUrl) {
    // "Choose this plan" on a plan card: kept in a hidden field and shown above the form as a chip that can be removed
    var planIn = document.getElementById("f-plan"), chip = document.getElementById("f-plan-chosen");
    var setPlan = function (key, label) {
      if (!planIn) return;
      planIn.value = key || ""; planIn.setAttribute("data-label", label || "");
      if (chip) { chip.hidden = !key; chip.querySelector("b").textContent = label || ""; }
    };
    document.querySelectorAll("[data-plan]").forEach(function (a) {
      a.addEventListener("click", function () { setPlan(a.getAttribute("data-plan"), a.getAttribute("data-plan-name") || a.getAttribute("data-plan")); });
    });
    if (chip) chip.querySelector("button").addEventListener("click", function () { setPlan("", ""); });
    vform.addEventListener("reset", function () { setPlan("", ""); });   // after a request is sent
    vform.addEventListener("submit", function (e) {
      e.preventDefault();
      if (!vform.reportValidity()) return;
      var data = {}, fd = new FormData(vform);
      fd.forEach(function (v, k) { data[k] = String(v).trim(); });
      // the chosen services and plan go at the top of the description (the saved fields are fixed by firestore.rules)
      var services = fd.getAll("services"), chosen = planIn && planIn.value ? planIn.value : "";
      var extra = (services.length ? (vform.querySelector(".checks legend").getAttribute("data-name") + ": " + services.join("، ")) + "\n" : "")
        + (chosen && chip ? (chip.querySelector("span").textContent.trim() + ": " + (planIn.getAttribute("data-label") || chosen)) + "\n" : "");
      delete data.services; delete data.plan;
      if (extra) data.description = extra + (data.description ? "\n" + data.description : "");
      sendLead(vform, document.getElementById("form-status"), data, "full", { plan: chosen });
    });
  }
  var qform = document.getElementById("quick-lead-form");
  // started vs sent: the first time someone types in a form, once per page view
  [[vform, "full"], [qform, "quick"]].forEach(function (f) {
    if (f[0]) f[0].addEventListener("focusin", function start() { f[0].removeEventListener("focusin", start); track("business_form_start", { form: f[1] }); });
  });
  if (qform && DATA.formUrl) {
    qform.addEventListener("submit", function (e) {
      e.preventDefault();
      if (!qform.reportValidity()) return;
      var data = {};
      new FormData(qform).forEach(function (v, k) { data[k] = String(v).trim(); });
      data.description = DATA.quickNote || "Quick request from the top of the page: please call me.";
      sendLead(qform, document.getElementById("quick-status"), data, "quick");
    });
  }

  /* ---------- "Print the plan / the sheet": prints only that section of the page (see .printing in biz.css) ---------- */
  document.querySelectorAll("[data-print]").forEach(function (b) {
    b.addEventListener("click", function () {
      var part = document.getElementById(b.getAttribute("data-print"));
      if (!part) return;
      var done = function () { document.body.classList.remove("printing"); part.classList.remove("print-target"); window.removeEventListener("afterprint", done); };
      document.body.classList.add("printing"); part.classList.add("print-target"); window.addEventListener("afterprint", done);
      track("business_guide_print", { part: part.id });
      window.print();
    });
  });

  /* ---------- Foodidu Business: sections rise in as they scroll into view ---------- */
  if (document.body.classList.contains("biz")) {
    if ("IntersectionObserver" in window && !(window.matchMedia && window.matchMedia("(prefers-reduced-motion: reduce)").matches)) {
      // sections hide only once the observer has run (so a page that never renders, or a crawler, sees everything);
      // the ones already on screen are marked in the same pass, before they could flash
      var riseFirst = true;
      var rise = new IntersectionObserver(function (es) {
        es.forEach(function (e) { if (e.isIntersecting) { e.target.classList.add("in"); rise.unobserve(e.target); } });
        if (riseFirst) { riseFirst = false; doc.classList.add("js-reveal"); }
      }, { rootMargin: "0px 0px -8% 0px" });
      window.addEventListener("beforeprint", function () { document.querySelectorAll(".bz-sec, .bz-row").forEach(function (el) { el.classList.add("in"); }); });
      document.querySelectorAll(".bz-sec, .bz-row").forEach(function (el) { rise.observe(el); });
    }
  }

  /* ---------- Foodidu Business: the photo gallery. The buttons show one kind of photo; the gallery starts with its first
     photos and "show all" brings the rest (the build marks them .ag-late; without scripts every photo shows) ---------- */
  var gal = document.querySelector("[data-gallery]");
  if (gal) {
    var galMore = document.querySelector("[data-gal-more]");
    var galKinds = document.querySelectorAll("[data-gal-filter]");
    var galOpen = function () { gal.classList.remove("clip"); if (galMore) galMore.hidden = true; };
    if (galMore && gal.querySelector(".ag-late")) { gal.classList.add("clip"); galMore.hidden = false; galMore.addEventListener("click", galOpen); }
    galKinds.forEach(function (b) {
      b.addEventListener("click", function () {
        var kind = b.getAttribute("data-gal-filter");
        galKinds.forEach(function (x) { x.setAttribute("aria-pressed", String(x === b)); });
        gal.querySelectorAll("[data-cat]").forEach(function (li) { li.hidden = !!kind && li.getAttribute("data-cat") !== kind; });
        galOpen();   // a kind shows all of its photos
      });
    });
  }

  /* ---------- statistics without cookies, so there is no cookie banner ----------
     Google Analytics gets plain hits sent from here (page views, copied codes, clicks), not Google's own script: gtag.js
     writes its _ga cookies whatever the settings, and with consent "denied" it writes none but Google then leaves those
     visits out of the reports. A visit gets a random number that lives in the browser tab and is gone when the tab closes:
     it ties the pages of one visit together, and someone who comes back another day counts as a new visitor.
     Microsoft Clarity runs in its own no-cookie mode, where every page opened is a session of its own.
     Not counted: a preview (localhost), a browser with Global Privacy Control on, and whoever pressed "don't count my
     visits" on the privacy page. */
  var FIREBASE = {
    apiKey: "AIzaSyCvKDqPjERac1yh0O4BcARsuag6hNN9_1A",
    authDomain: "foodidu-website.firebaseapp.com",
    projectId: "foodidu-website",
    storageBucket: "foodidu-website.appspot.com",
    messagingSenderId: "515131692962",
    appId: "1:515131692962:web:5d81b9e165181ec80bc4fb"
  };
  // Google Analytics 4 web stream "Foodidu" in the owner's own Analytics account. (The property linked to this Firebase
  // project is in an account the owner cannot reach, so the Firebase Analytics SDK is not used.)
  var GA_ID = "G-L576K4KB23";
  // App Check (reCAPTCHA v3) proves database writes come from foodidu.com. Paste the reCAPTCHA v3 *site* key here
  // once it is registered in Firebase console > App Check; while empty, App Check stays off.
  var APP_CHECK_SITE_KEY = "";
  var SDK = "https://www.gstatic.com/firebasejs/9.22.0/";
  var coreLoading = null;

  function settle(ps) {   // like Promise.allSettled, as true/false per promise
    return Promise.all(ps.map(function (p) { return p.then(function () { return true; }, function () { return false; }); }));
  }
  function withTimeout(p, ms) {
    return Promise.race([p, new Promise(function (_, reject) { setTimeout(function () { reject(new Error("timeout")); }, ms); })]);
  }

  function loadScript(src) {
    return new Promise(function (resolve, reject) {
      var s = document.createElement("script");
      s.src = src; s.async = true; s.onload = resolve; s.onerror = reject;
      document.head.appendChild(s);
    });
  }
  function whenIdle(fn) { ("requestIdleCallback" in window) ? requestIdleCallback(fn, { timeout: 4000 }) : setTimeout(fn, 2500); }

  // What the old cookie banner left in browsers that come back: a "no" stays a "no", the rest is deleted.
  (function () {
    var said = null;
    try { said = JSON.parse(LS.get("cookieConsent") || "null"); } catch (e) {}
    if (said && !said.analytics) LS.set("noStats", "1");
    ["cookieConsent", "visitorId", "userData"].forEach(LS.del);
    document.cookie.split("; ").forEach(function (c) {
      var name = c.split("=")[0];
      if (!/^_(ga(_.*)?|clck|clsk)$/.test(name)) return;   // Google Analytics' and Clarity's
      ["", "; domain=" + location.hostname.replace(/^www\./, "")].forEach(function (d) { document.cookie = name + "=; Max-Age=0; path=/" + d; });
    });
  })();
  var counted = /(^|\.)foodidu\.com$/.test(location.hostname) && navigator.globalPrivacyControl !== true && LS.get("noStats") !== "1";

  function loadClarity() {
    (function (c, l, a, r, i, t, y) {
      c[a] = c[a] || function () { (c[a].q = c[a].q || []).push(arguments); };
      t = l.createElement(r); t.async = 1; t.src = "https://www.clarity.ms/tag/" + i;
      y = l.getElementsByTagName(r)[0]; y.parentNode.insertBefore(t, y);
    })(window, document, "clarity", "script", "tpp88vrm19");
    window.clarity("consentv2", { ad_Storage: "denied", analytics_Storage: "denied" });   // no cookies; also deletes its old ones
  }

  var gaPage = Date.now(), gaHits = 0, gaViewed = false;
  var shownAt = document.hidden ? 0 : Date.now(), shownFor = 0;   // how long the page was on screen since the last hit
  function onScreen() {
    var now = Date.now(), ms = shownFor + (shownAt ? now - shownAt : 0);
    shownFor = 0; if (shownAt) shownAt = now;
    return ms;
  }
  function hit(name, params) {
    var now = Date.now(), sec = Math.floor(now / 1000), v = null, ms = onScreen();
    try { v = JSON.parse(sessionStorage.getItem("fd_visit")); } catch (e) {}
    var fresh = !v || now - v.at > 18e5;   // half an hour without a hit: a new visit
    if (fresh) v = { id: Math.floor(Math.random() * 2147483647) + "." + sec, start: sec, pages: 0, ms: 0 };
    v.at = now; v.ms += ms;
    if (name === "page_view") v.pages++;
    try { sessionStorage.setItem("fd_visit", JSON.stringify(v)); } catch (e) {}
    var q = {   // the same fields gtag.js sends
      v: 2, tid: GA_ID, _p: gaPage, npa: 1, cid: v.id, ul: (navigator.language || "").toLowerCase(), sr: screen.width + "x" + screen.height,
      _s: ++gaHits, sid: v.start, sct: 1, seg: v.pages > 1 || v.ms > 1e4 ? 1 : 0,
      dl: location.origin + location.pathname + location.search, dr: document.referrer, dt: document.title, en: name
    };
    if (fresh) { q._fv = 1; q._nsi = 1; q._ss = 1; }   // first visit and session start
    if (ms) q._et = ms;
    Object.keys(params || {}).forEach(function (k) { q["ep." + k] = params[k]; });
    var url = Object.keys(q).filter(function (k) { return q[k] !== ""; }).map(function (k) { return k + "=" + encodeURIComponent(q[k]); }).join("&");
    try { fetch("https://www.google-analytics.com/g/collect?" + url, { method: "POST", mode: "no-cors", credentials: "omit", keepalive: true }).catch(function () {}); } catch (e) {}
  }
  function pageView() {
    if (gaViewed) return;
    gaViewed = true;
    hit("page_view", { page_language: doc.lang });
  }
  document.addEventListener("visibilitychange", function () {
    if (!document.hidden) { shownAt = Date.now(); return; }
    if (shownAt) shownFor += Date.now() - shownAt;
    shownAt = 0;
    if (counted && gaViewed && shownFor > 1000) hit("user_engagement", { page_language: doc.lang });
  });

  // Firebase app + Firestore (+ App Check): loaded only when a request form is sent (or the demo menu's group order opens).
  function loadCore() {
    if (coreLoading) return coreLoading;
    coreLoading = loadScript(SDK + "firebase-app-compat.js")
      .then(function () {
        var more = [loadScript(SDK + "firebase-firestore-compat.js")];
        if (APP_CHECK_SITE_KEY) more.push(loadScript(SDK + "firebase-app-check-compat.js"));
        return Promise.all(more);
      })
      .then(function () {
        window.firebase.initializeApp(FIREBASE);
        if (APP_CHECK_SITE_KEY) window.firebase.appCheck().activate(new window.firebase.appCheck.ReCaptchaV3Provider(APP_CHECK_SITE_KEY), true);
        return window.firebase.firestore();
      });
    coreLoading.catch(function () { coreLoading = null; });   // a failed load (offline) can be retried
    return coreLoading;
  }

  function track(name, params) {
    if (!counted) return;
    params = params || {};
    params.page_path = location.pathname;
    params.page_language = doc.lang;
    if (window.clarity) { try { window.clarity("event", name); } catch (e) {} }
    pageView();   // the page itself comes first
    hit(name, params);
  }

  /* ---------- app install banner ----------
     The codes come first: it slides up after a code is copied (once the message about it is gone), or after 20 seconds on
     the page, and stays away for a week once it is closed or used. A phone gets a button to its own store; a computer gets a card in the corner with a QR code that opens
     /get/, which sends the phone that scanned it to its store. Safari on iPhone also shows Apple's own banner at
     the top (the apple-itunes-app meta tag), but only until the visitor closes it once, so this one shows there too. */
  (function () {
    var ua = navigator.userAgent || "";
    var ios = /iPhone|iPad|iPod/.test(ua), android = /Android/.test(ua);
    if (/^\/get\/?$/.test(location.pathname)) {
      // One link to the app for every campaign: /get/?c=instagram-bio. A phone goes straight to its own store with the
      // campaign's name (App Store: ct, needs the account's pt from the page; Google Play: utm_campaign); a computer
      // stays on the page, whose two buttons get the same links.
      var c = "";
      try { c = (new URLSearchParams(location.search).get("c") || "").toLowerCase().replace(/[^a-z0-9_-]/g, "").slice(0, 40); } catch (e) {}
      var box = document.querySelector(".get-stores");
      var play = document.querySelector('.store[data-store="google_play"]'), apple = document.querySelector('.store[data-store="app_store"]');
      if (!box || !play || !apple) return;
      var pt = box.getAttribute("data-pt"), id = box.getAttribute("data-app-id");
      var playUrl = play.href + "&referrer=" + encodeURIComponent("utm_source=" + (c || "foodidu.com") + "&utm_medium=link" + (c ? "&utm_campaign=" + c : ""));
      var appleUrl = pt && c ? "https://apps.apple.com/app/apple-store/id" + id + "?pt=" + pt + "&ct=" + c + "&mt=8" : apple.href;
      play.href = playUrl;
      apple.href = appleUrl;
      if (android) location.replace(playUrl);
      else if (ios) location.replace(appleUrl);
      return;
    }
    var pop = document.getElementById("app-pop");
    if (!pop) return;
    LS.del("appPopClosed");   // the small banner before 26 December 2026: closing it does not count for the new pop-up
    var closed = Number(LS.get("appPop2Closed") || 0);
    if (closed && Date.now() - closed < (LS.get("appPopGot") ? 60 : 3) * 864e5) return;   // closed: again after 3 days; went to the store: after 60
    var phone = ios || android;
    var link = pop.querySelector("a");
    link.href = link.getAttribute(android ? "data-android" : ios ? "data-ios" : "data-get");
    link.setAttribute("data-store", "install_banner_" + (android ? "android" : ios ? "ios" : "desktop"));
    if (!phone) pop.classList.add("desk");
    var shown = false;
    function show() {
      if (shown) return;
      shown = true;
      pop.hidden = false;
      requestAnimationFrame(function () { requestAnimationFrame(function () { pop.classList.add("show"); }); });
      track("app_banner_view", { store: android ? "google_play" : ios ? "app_store" : "desktop" });
    }
    function close() {
      LS.set("appPop2Closed", String(Date.now()));
      pop.classList.remove("show");
      setTimeout(function () { pop.hidden = true; }, 450);
    }
    pop.querySelector("[data-app-pop-close]").addEventListener("click", close);
    link.addEventListener("click", function () { LS.set("appPopGot", "1"); close(); });
    document.addEventListener("keydown", function (e) { if (e.key === "Escape" && pop.classList.contains("show")) close(); });
    // never on arrival: Google lowers pages that cover their content for someone coming from a search
    setTimeout(show, 5000);
    var from = Date.now();
    window.addEventListener("scroll", function far() {
      if (Date.now() - from < 4000 || window.scrollY < window.innerHeight * 1.5) return;
      window.removeEventListener("scroll", far); show();
    }, { passive: true });
    document.addEventListener("click", function (e) { if (e.target.closest("[data-code]")) setTimeout(show, 4000); });
  })();

  // privacy page: "don't count my visits", and back
  document.querySelectorAll("[data-no-stats]").forEach(function (b) {
    if (LS.get("noStats") === "1") b.textContent = b.getAttribute("data-undo");
    b.addEventListener("click", function () {
      if (LS.get("noStats") === "1") LS.del("noStats");
      else { LS.set("noStats", "1"); counted = false; try { sessionStorage.removeItem("fd_visit"); } catch (e) {} }   // from this second on
      location.reload();
    });
  });

  if (counted) window.addEventListener("load", function () {
    whenIdle(function () { loadClarity(); pageView(); });
  });
})();
