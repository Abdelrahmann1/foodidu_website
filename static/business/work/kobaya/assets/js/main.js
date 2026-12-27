/* KOBAYA — what moves on the site: the hero's drinks and their picker, the words on the arc, the road that shows as
   the page scrolls, the machine that mixes a cup, the order with its stamps, the wheel of cups and the branches.
   The order lives in this browser only (localStorage "kobaya-order"); nothing is sent anywhere. */
(() => {
  'use strict';
  const D = window.KOBAYA, A = window.KArt;
  if (!D || !A) return;
  const { L, t, T } = D;
  const doc = document, root = doc.documentElement, body = doc.body;
  const $ = (s, r) => (r || doc).querySelector(s), $$ = (s, r) => Array.from((r || doc).querySelectorAll(s));
  const still = !!(window.matchMedia && matchMedia('(prefers-reduced-motion: reduce)').matches);
  const clamp = (n, a, b) => Math.max(a, Math.min(b, n));
  const num = (n) => (L === 'ar' ? String(n).replace(/\d/g, (d) => '٠١٢٣٤٥٦٧٨٩'[d]) : String(n));
  const money = (n) => (L === 'ar' ? num(n) + ' ج.م' : 'EGP ' + n);
  const esc = (s) => String(s).replace(/[&<>"]/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]));
  const by = (list) => list.reduce((o, x) => { o[x.key] = x; return o; }, {});
  const drinkOf = by(D.DRINKS), fruitOf = by(D.FRUITS), sizeOf = by(D.SIZES), extraOf = by(D.EXTRAS);
  const cupOf = (d, o) => A.cup(Object.assign({ juice: d.juice, layers: d.layers, garnish: d.garnish }, o));
  // tells fn whether el is on screen (always "yes" where the browser cannot say)
  const watch = (el, fn, margin) => {
    if (!('IntersectionObserver' in window)) { fn(true); return; }
    new IntersectionObserver((es) => fn(es[es.length - 1].isIntersecting), { rootMargin: margin || '0px' }).observe(el);
  };

  /* ---------- drawings the page asks for: data-art="cup:mango", "fruit:kiwi", "pile:a,b,c" or "mascot:berry" ---------- */
  $$('[data-art]').forEach((el) => {
    const v = el.getAttribute('data-art'), i = v.indexOf(':'), kind = i < 0 ? v : v.slice(0, i), arg = i < 0 ? '' : v.slice(i + 1);
    const d = drinkOf[arg] || drinkOf.mango;
    el.innerHTML = kind === 'cup' ? cupOf(d) : kind === 'fruit' ? A.fruit(arg) : kind === 'pile' ? A.pile(arg.split(','))
      : kind === 'mascot' ? A.mascot({ juice: d.juice, garnish: d.garnish }) : '';
  });

  /* ---------- a short message at the bottom ---------- */
  const toastEl = $('#toast');
  let toastT = 0;
  const toast = (msg) => {
    if (!toastEl) return;
    toastEl.textContent = msg; toastEl.classList.add('on');
    clearTimeout(toastT); toastT = setTimeout(() => toastEl.classList.remove('on'), 2600);
  };

  /* ---------- the order: ready drinks { k, q } and mixes { m: { s, f, x }, q } ---------- */
  const KEY = 'kobaya-order';
  const valid = (it) => it && it.q > 0 && (it.k ? !!drinkOf[it.k]
    : !!(it.m && sizeOf[it.m.s] && Array.isArray(it.m.f) && it.m.f.length && it.m.f.every((k) => fruitOf[k]) && Array.isArray(it.m.x) && it.m.x.every((k) => extraOf[k])));
  let order = [];
  try { order = (JSON.parse(localStorage.getItem(KEY) || '[]') || []).filter(valid); } catch (e) { order = []; }
  const save = () => { try { localStorage.setItem(KEY, JSON.stringify(order)); } catch (e) { /* private mode: the order lasts until the page closes */ } };
  const mixPrice = (m) => sizeOf[m.s].price + m.x.reduce((s, k) => s + extraOf[k].price, 0);
  const sameMix = (a, b) => a.s === b.s && a.f.join() === b.f.join() && a.x.join() === b.x.join();
  const comma = L === 'ar' ? '، ' : ', ';
  const info = (it) => (it.k
    ? { name: t(drinkOf[it.k].name), sub: '', price: drinkOf[it.k].price, col: drinkOf[it.k].juice[0] }
    : { name: t(T.mixName) + ' · ' + t(sizeOf[it.m.s].name), sub: it.m.f.map((k) => t(fruitOf[k].name)).concat(it.m.x.map((k) => t(extraOf[k].name))).join(comma),
        price: mixPrice(it.m), col: A.blend(it.m.f.map((k) => fruitOf[k].col)) });

  const cartBtn = $('#cartBtn'), cartCount = $('#cartCount'), slip = $('#order');
  let slipList, slipEmpty, slipCups, slipTotal, slipClear, slipMsg;
  if (slip) {
    slip.innerHTML = `<p class="k-slip-logo">KOBAYA</p><h3>${esc(t(T.slipTitle))}</h3><p class="k-slip-empty" id="slipEmpty">${esc(t(T.slipEmpty))}</p><ul id="slipList" hidden></ul>`
      + `<dl><div><dt>${esc(t(T.cups))}</dt><dd id="slipCups"></dd></div><div class="tot"><dt>${esc(t(T.total))}</dt><dd id="slipTotal"></dd></div></dl>`
      + `<button class="k-btn k-btn-ink" id="slipSend" type="button">${esc(t(T.send))}</button><button class="k-linkbtn" id="slipClear" type="button" hidden>${esc(t(T.clear))}</button>`
      + `<p class="k-slip-msg" id="slipMsg" role="status"></p><small>${esc(t(T.note))}</small>`;
    slipList = $('#slipList'); slipEmpty = $('#slipEmpty'); slipCups = $('#slipCups'); slipTotal = $('#slipTotal'); slipClear = $('#slipClear'); slipMsg = $('#slipMsg');
    slipList.addEventListener('click', (e) => {
      const b = e.target.closest('button'); if (!b) return;
      const i = +(b.getAttribute('data-less') || b.getAttribute('data-more')), it = order[i]; if (!it) return;
      it.q += b.hasAttribute('data-more') ? 1 : -1;
      if (it.q > 20) it.q = 20;
      if (it.q < 1) order.splice(i, 1);
      save(); drawOrder();
    });
    $('#slipSend').addEventListener('click', () => { slipMsg.textContent = t(order.length ? T.sent : T.slipEmpty); });
    slipClear.addEventListener('click', () => { order = []; save(); drawOrder(); });
  }
  const stamps = $('#stamps'), stampNote = $('#stampNote');
  let stamped = -1;
  function drawStamps(cups) {
    if (!stamps) return;
    const n = Math.min(9, cups);
    if (n !== stamped) {
      let h = '';
      for (let i = 0; i < 9; i++) h += i < n ? `<li class="on">${A.fruit(['orange', 'lime', 'lemon'][i % 3])}</li>` : '<li></li>';
      stamps.innerHTML = h + `<li class="free">${esc(t(T.free))}</li>`;
      stamped = n;
    }
    if (stampNote) stampNote.textContent = n >= 9 ? t(T.stampsFull) : n ? t(T.stampsSome).replace('{n}', num(n)) : t(T.stampsNone);
  }
  function drawOrder() {
    const cups = order.reduce((s, o) => s + o.q, 0), total = order.reduce((s, o) => s + o.q * info(o).price, 0);
    if (cartCount) cartCount.textContent = num(cups);
    if (slip) {
      slipEmpty.hidden = !!order.length; slipList.hidden = !order.length; slipClear.hidden = !order.length; slipMsg.textContent = '';
      slipList.innerHTML = order.map((o, i) => {
        const f = info(o);
        return `<li><span class="k-dot" style="--c:${f.col}"></span><span class="k-li-name"><b>${esc(f.name)}</b>${f.sub ? `<small>${esc(f.sub)}</small>` : ''}<small>${money(f.price)}</small></span>`
          + `<span class="k-li-q"><button type="button" data-less="${i}" aria-label="${esc(t(T.less))}">−</button><span>${num(o.q)}</span><button type="button" data-more="${i}" aria-label="${esc(t(T.more))}">+</button></span></li>`;
      }).join('');
      slipCups.textContent = num(cups); slipTotal.textContent = money(total);
    }
    drawStamps(cups);
  }
  const addItem = (it, q) => {
    const found = order.find((o) => (it.k ? o.k === it.k : !!o.m && sameMix(o.m, it.m)));
    if (found) found.q = Math.min(20, found.q + q); else order.push(Object.assign({ q: Math.min(20, q) }, it));
    save(); drawOrder();
    toast(t(T.added) + ' ' + info(it).name + (q > 1 ? ' × ' + num(q) : ''));
    if (cartBtn) { cartBtn.classList.remove('bump'); void cartBtn.offsetWidth; cartBtn.classList.add('bump'); }
  };

  /* ---------- hero: one slide per drink; it moves on by itself until the visitor picks one ---------- */
  const hero = $('#top'), slidesBox = $('#slides'), bgBox = $('#heroBg'), picker = $('#picker');
  if (hero && slidesBox && bgBox && picker) {
    const H = D.HERO;
    bgBox.innerHTML = H.map((h, i) => `<i class="${i ? '' : 'on'}" style="--c1:${h.c[0]};--c2:${h.c[1]}"></i>`).join('');
    slidesBox.innerHTML = H.map((h, i) => {
      const big = t(h.big), fl = (n) => `<span class="k-float f${n + 1}">${A.fruit(h.floats[n])}</span>`;
      return `<div class="k-slide${i ? '' : ' on'}" style="--on:${h.on}"><p class="k-big"><span>${esc(big[0])}</span><span>${esc(big[1])}</span></p>`
        + `<div class="k-vis">${fl(0)}${fl(1)}<div class="k-vis-cup">${cupOf(drinkOf[h.key])}</div>${fl(2)}${fl(3)}<span class="k-burst"><b>${esc(t(h.badge))}</b></span></div></div>`;
    }).join('');
    picker.innerHTML = `<button type="button" class="k-arrow" data-go="-1" aria-label="${esc(t(T.prev))}">↑</button>`
      + H.map((h, i) => `<button type="button" class="k-thumb${i ? '' : ' on'}" data-pick="${i}" aria-pressed="${i ? 'false' : 'true'}" aria-label="${esc(t(drinkOf[h.key].name))}">${cupOf(drinkOf[h.key], { garnish: null, label: false })}</button>`).join('')
      + `<button type="button" class="k-arrow" data-go="1" aria-label="${esc(t(T.next))}">↓</button>`;
    const slides = $$('.k-slide', slidesBox), bgs = $$('i', bgBox), thumbs = $$('.k-thumb', picker);
    const nameEl = $('#heroName'), priceEl = $('#heroPrice'), lineEl = $('#heroLine'), qVal = $('#qVal'), bar = $('meta[name="theme-color"]');
    let cur = 0, qty = 1, auto = !still && H.length > 1, timer = 0, hold = false, heroSeen = true;
    const show = (i) => {
      cur = (i + H.length) % H.length;
      const h = H[cur], d = drinkOf[h.key];
      slides.forEach((s, k) => s.classList.toggle('on', k === cur));
      bgs.forEach((s, k) => s.classList.toggle('on', k === cur));
      thumbs.forEach((s, k) => { s.classList.toggle('on', k === cur); s.setAttribute('aria-pressed', k === cur ? 'true' : 'false'); });
      hero.style.setProperty('--on', h.on);
      if (nameEl) nameEl.textContent = t(d.name);
      if (priceEl) priceEl.textContent = money(d.price);
      if (lineEl) lineEl.textContent = t(h.line);
      qty = 1; if (qVal) qVal.textContent = num(qty);
      if (bar && window.scrollY < hero.offsetHeight) bar.setAttribute('content', h.bar);
    };
    const mine = (i) => { auto = false; clearInterval(timer); show(i); };   // the visitor chose: no more moving on by itself
    picker.addEventListener('click', (e) => {
      const b = e.target.closest('button'); if (!b) return;
      if (b.hasAttribute('data-pick')) mine(+b.getAttribute('data-pick')); else mine(cur + (+b.getAttribute('data-go') || 1));
    });
    ['mouseenter', 'focusin'].forEach((ev) => picker.addEventListener(ev, () => { hold = true; }));
    ['mouseleave', 'focusout'].forEach((ev) => picker.addEventListener(ev, () => { hold = false; }));
    const buy = $('#buy');
    if (buy) {
      buy.hidden = false;
      buy.addEventListener('click', (e) => {
        const b = e.target.closest('button'); if (!b) return;
        auto = false; clearInterval(timer);
        if (b.id === 'heroAdd') { addItem({ k: H[cur].key }, qty); qty = 1; } else qty = clamp(qty + (b.id === 'qMore' ? 1 : -1), 1, 20);
        if (qVal) qVal.textContent = num(qty);
      });
    }
    show(0);
    watch(hero, (seen) => { heroSeen = seen; });
    if (auto) timer = setInterval(() => { if (auto && heroSeen && !hold && !doc.hidden) show(cur + 1); }, 5200);
    // the fruit round the cup leans away from the pointer
    if (!still && window.matchMedia && matchMedia('(hover: hover)').matches) {
      let queued = false, mx = 0, my = 0;
      hero.addEventListener('pointermove', (e) => {
        const r = hero.getBoundingClientRect();
        mx = (e.clientX - r.left) / r.width * 2 - 1; my = (e.clientY - r.top) / r.height * 2 - 1;
        if (queued) return;
        queued = true;
        requestAnimationFrame(() => { queued = false; hero.style.setProperty('--mx', mx.toFixed(3)); hero.style.setProperty('--my', my.toFixed(3)); });
      });
    }
  }

  /* ---------- the arc: every word gets the angle its real width needs ---------- */
  const ring = $('#ring');
  if (ring) {
    const perSet = D.RING.length;
    ring.innerHTML = [0, 1, 2].map(() => D.RING.map((r) => `<span>${esc(t(r))}<i></i></span>`).join('')).join('');
    const names = Array.from(ring.children);
    const lay = () => {
      const R = 2 * root.clientWidth;   // .k-ring { --R: 200vw }
      if (!R) return;
      names.forEach((el) => { el.hidden = false; });
      const gap = parseFloat(getComputedStyle(names[0]).fontSize) * 1.7, widths = names.map((el) => (el.offsetWidth + gap) / R * 180 / Math.PI);
      const period = widths.slice(0, perSet).reduce((s, w) => s + w, 0);
      if (!period) return;
      // on a phone the circle is small: every set of words past a full turn would lie on top of the first
      const sets = Math.max(1, Math.min(3, Math.floor(360 / period)));
      let ang = -22;
      names.forEach((el, i) => {
        if (i >= sets * perSet) { el.hidden = true; return; }
        el.style.setProperty('--a', (ang + widths[i] / 2).toFixed(3) + 'deg');
        ang += widths[i];
      });
      const turn = sets > 1 ? period : 360, speed = Math.max(34, R / 46);   // pixels a second along the arc
      ring.style.setProperty('--p', turn.toFixed(3) + 'deg');
      ring.style.animationDuration = Math.round(turn * Math.PI / 180 * R / speed) + 's';
    };
    lay();
    if (doc.fonts && doc.fonts.ready) doc.fonts.ready.then(lay);
    let ringT = 0;
    window.addEventListener('resize', () => { clearTimeout(ringT); ringT = setTimeout(lay, 160); });
    watch(ring, (seen) => { ring.style.animationPlayState = seen ? 'running' : 'paused'; });
  }

  /* ---------- the road shows as far as the page has scrolled ---------- */
  const road = $('.k-road');
  if (road && !still) {
    let queued = false;
    const onScroll = () => {
      if (queued) return;
      queued = true;
      requestAnimationFrame(() => {
        queued = false;
        const r = road.getBoundingClientRect();
        road.style.setProperty('--road', clamp((window.innerHeight * .78 - r.top) / (r.height || 1), 0, 1).toFixed(4));
      });
    };
    window.addEventListener('scroll', onScroll, { passive: true });
    window.addEventListener('resize', onScroll);
    onScroll();
  }

  /* ---------- mix your own: a size, up to three fruits, extras; the cup shows the mix as it grows ---------- */
  const ctrl = $('#mixCtrl'), mixCup = $('#mixCup'), mixName = $('#mixName'), mixPriceEl = $('#mixPrice');
  if (ctrl && mixCup) {
    const mix = { s: 'M', f: [], x: [] };
    ctrl.innerHTML = `<h3>${esc(t(T.size))}</h3><div class="k-sizes">`
      + D.SIZES.map((s) => `<button type="button" class="k-chip" data-size="${s.key}" aria-pressed="${s.key === mix.s}">${esc(t(s.name))} <small>${money(s.price)}</small></button>`).join('')
      + `</div><h3>${esc(t(T.fruits))}</h3><div class="k-keys">`
      + D.FRUITS.map((f) => `<button type="button" class="k-key" data-fruit="${f.key}" aria-pressed="false"><i>${A.fruit(f.key)}</i>${esc(t(f.name))}</button>`).join('')
      + `</div><h3>${esc(t(T.extras))}</h3><div class="k-extras">`
      + D.EXTRAS.map((x) => `<button type="button" class="k-chip" data-extra="${x.key}" aria-pressed="false">${A.fruit(x.key)}${esc(t(x.name))} <small>+${num(x.price)}</small></button>`).join('')
      + `</div><div class="k-pour-row"><button type="button" class="k-pour" id="pour">${esc(t(T.pour))}</button><p class="k-mix-msg" id="mixMsg" role="status"></p></div>`;
    const msg = $('#mixMsg');
    const drawMix = () => {
      const cols = mix.f.map((k) => fruitOf[k].col);
      mixCup.innerHTML = cols.length ? A.cup({ juice: cols.length > 1 ? cols : [A.shade(cols[0], .12), A.shade(cols[0], -.12)], layers: cols.length > 1, garnish: mix.x.indexOf('mint') > -1 ? 'mint' : mix.f[0] })
        : A.cup({ empty: true, label: false, face: true });
      mixCup.style.setProperty('--sc', sizeOf[mix.s].scale);
      if (mixName) mixName.textContent = cols.length ? mix.f.map((k) => t(fruitOf[k].name)).join(' + ') : t(T.mixEmpty);
      if (mixPriceEl) mixPriceEl.textContent = t(sizeOf[mix.s].name) + ' · ' + money(mixPrice(mix));
      $$('[data-size]', ctrl).forEach((b) => b.setAttribute('aria-pressed', b.getAttribute('data-size') === mix.s ? 'true' : 'false'));
      $$('[data-fruit]', ctrl).forEach((b) => b.setAttribute('aria-pressed', mix.f.indexOf(b.getAttribute('data-fruit')) > -1 ? 'true' : 'false'));
      $$('[data-extra]', ctrl).forEach((b) => b.setAttribute('aria-pressed', mix.x.indexOf(b.getAttribute('data-extra')) > -1 ? 'true' : 'false'));
    };
    const flip = (list, k) => { const i = list.indexOf(k); if (i > -1) list.splice(i, 1); else list.push(k); };
    ctrl.addEventListener('click', (e) => {
      const b = e.target.closest('button'); if (!b) return;
      msg.textContent = '';
      if (b.hasAttribute('data-size')) mix.s = b.getAttribute('data-size');
      else if (b.hasAttribute('data-fruit')) {
        const k = b.getAttribute('data-fruit');
        if (mix.f.indexOf(k) < 0 && mix.f.length >= D.MAX_FRUITS) { msg.textContent = t(T.mixFull); return; }
        flip(mix.f, k);
      } else if (b.hasAttribute('data-extra')) flip(mix.x, b.getAttribute('data-extra'));
      else if (b.id === 'pour') {
        if (!mix.f.length) { msg.textContent = t(T.mixNeed); return; }
        addItem({ m: { s: mix.s, f: mix.f.slice(), x: mix.x.slice().sort() } }, 1);
        mixCup.classList.remove('pour'); void mixCup.offsetWidth; mixCup.classList.add('pour');
        return;
      }
      drawMix();
    });
    drawMix();
  }

  /* ---------- the whole menu: + adds a drink to the order ---------- */
  const menuCols = $('#menuCols');
  if (menuCols) {
    const tint = ['#FFC93C', '#C4B3FF', '#FF9DB0'];
    menuCols.innerHTML = D.CATS.map((c, ci) => `<div class="k-menu-col" data-in><h3 style="--c:${tint[ci % 3]}">${esc(t(c.name))}</h3><ul>`
      + D.DRINKS.filter((d) => d.cat === c.key).map((d) => `<li><span class="k-dot" style="--c:${d.juice[0]}"></span><span class="k-m-name">${esc(t(d.name))}</span><span class="k-m-price">${money(d.price)}</span>`
        + `<button type="button" class="k-plus" data-add="${d.key}" aria-label="${esc(t(T.addOne) + ' ' + t(d.name))}">+</button></li>`).join('') + '</ul></div>').join('');
    menuCols.addEventListener('click', (e) => { const b = e.target.closest('[data-add]'); if (b) addItem({ k: b.getAttribute('data-add') }, 1); });
  }

  /* ---------- the wheel of cups: it turns slowly, follows a drag and keeps its swing ---------- */
  const wheel = $('#wheel');
  if (wheel) {
    const list = D.WHEEL.map((k) => drinkOf[k]).filter(Boolean);
    wheel.style.setProperty('--n', list.length);
    wheel.innerHTML = list.map((d, i) => `<li style="--i:${i};--c:${A.shade(d.juice[d.juice.length > 2 ? 1 : 0], .6)}">${cupOf(d)}<b>${esc(t(d.name))}</b></li>`).join('');
    const drift = still ? 0 : -.0045;   // degrees per millisecond
    let rot = 0, v = drift, dragging = false, lastX = 0, lastT = 0, last = 0, raf = 0, seenNow = false, rest = 0;
    const put = () => wheel.style.setProperty('--rot', rot.toFixed(2) + 'deg');
    const frame = (now) => {
      raf = 0;
      const dt = Math.min(48, now - (last || now)); last = now;
      if (!dragging) {
        if (now > rest) v += (drift - v) * Math.min(1, dt / 700); else v *= Math.pow(.95, dt / 16);
        rot += v * dt; put();
      }
      if (seenNow && (dragging || drift || Math.abs(v) > .0004)) raf = requestAnimationFrame(frame);
    };
    const kick = () => { if (!raf) { last = 0; raf = requestAnimationFrame(frame); } };
    wheel.addEventListener('pointerdown', (e) => {
      if (e.button) return;
      dragging = true; v = 0; lastX = e.clientX; lastT = e.timeStamp; wheel.classList.add('drag');
      try { wheel.setPointerCapture(e.pointerId); } catch (err) { /* an old browser: the drag ends when the pointer leaves */ }
    });
    wheel.addEventListener('pointermove', (e) => {
      if (!dragging) return;
      const dx = (e.clientX - lastX) * .3, dt = Math.max(1, e.timeStamp - lastT);
      rot += dx; v = clamp(dx / dt, -.6, .6); lastX = e.clientX; lastT = e.timeStamp; put();
    });
    const drop = () => { if (!dragging) return; dragging = false; wheel.classList.remove('drag'); rest = performance.now() + 2600; kick(); };
    ['pointerup', 'pointercancel', 'lostpointercapture'].forEach((ev) => wheel.addEventListener(ev, drop));
    watch(wheel, (seen) => { seenNow = seen; if (seen) kick(); }, '80px');
    put();
  }

  /* ---------- the branches: a tab and a pin each, the hours, and whether it is open in Cairo right now ---------- */
  const tabs = $('#tabs'), mapBox = $('#map');
  if (tabs && mapBox) {
    const where = $('#where'), openEl = $('#openNow'), hours = $('#hours'), dirMsg = $('#visitMsg'), dir = $('#dir');
    tabs.innerHTML = D.BRANCHES.map((b, i) => `<button type="button" class="k-chip" role="tab" data-branch="${b.key}" aria-pressed="${i ? 'false' : 'true'}">${esc(t(b.name))}</button>`).join('');
    mapBox.innerHTML = A.map(D.BRANCHES);
    if (hours) hours.innerHTML = D.HOURS.map((h) => `<tr><th scope="row">${esc(t(h.label))}</th><td>${esc(t(h.time))}</td></tr>`).join('');
    const pick = (key) => {
      const b = D.BRANCHES.find((x) => x.key === key) || D.BRANCHES[0];
      $$('[data-branch]', tabs).forEach((el) => el.setAttribute('aria-pressed', el.getAttribute('data-branch') === b.key ? 'true' : 'false'));
      $$('.k-pin', mapBox).forEach((el) => el.classList.toggle('on', el.getAttribute('data-branch') === b.key));
      if (where) where.textContent = t(b.where);
      if (dirMsg) dirMsg.textContent = '';
    };
    tabs.addEventListener('click', (e) => { const b = e.target.closest('[data-branch]'); if (b) pick(b.getAttribute('data-branch')); });
    mapBox.addEventListener('click', (e) => { const p = e.target.closest('.k-pin'); if (p) pick(p.getAttribute('data-branch')); });
    if (dir) dir.addEventListener('click', () => { if (dirMsg) dirMsg.textContent = t(T.demoMap); });
    const cairo = () => {
      try {
        const p = new Intl.DateTimeFormat('en-US', { timeZone: 'Africa/Cairo', weekday: 'short', hour: 'numeric', minute: 'numeric', hour12: false }).formatToParts(new Date());
        const g = (k) => p.find((x) => x.type === k).value;
        return { d: ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'].indexOf(g('weekday')), h: (+g('hour') % 24) + (+g('minute')) / 60 };
      } catch (e) { const n = new Date(); return { d: n.getDay(), h: n.getHours() + n.getMinutes() / 60 }; }
    };
    const isOpen = () => {
      const c = cairo(), on = (d) => D.HOURS.find((h) => h.days.indexOf(d) > -1), today = on(c.d), yest = on((c.d + 6) % 7);
      return !!((today && c.h >= today.open && c.h < today.close) || (yest && yest.close > 24 && c.h < yest.close - 24));
    };
    if (openEl) { const o = isOpen(); openEl.textContent = t(o ? T.openNow : T.closedNow); openEl.classList.toggle('off', !o); }
    pick(D.BRANCHES[0].key);
  }

  drawOrder();

  /* ---------- things that rise into place; the header link of the part on screen; the other language keeps the place ---------- */
  body.classList.add('k-anim');
  const rising = $$('[data-in]');
  if ('IntersectionObserver' in window && !still) {
    const io = new IntersectionObserver((es) => es.forEach((e) => { if (e.isIntersecting) { e.target.classList.add('in'); io.unobserve(e.target); } }), { rootMargin: '0px 0px -8% 0px' });
    rising.forEach((el) => io.observe(el));
  } else rising.forEach((el) => el.classList.add('in'));
  const links = {};
  $$('.k-nav a[href^="#"]').forEach((a) => { const id = a.getAttribute('href').slice(1); if (id && doc.getElementById(id)) links[id] = a; });
  if ('IntersectionObserver' in window) {
    let onNow = '';
    const mark = (id) => { if (onNow && links[onNow]) links[onNow].classList.remove('on'); onNow = id; if (id && links[id]) links[id].classList.add('on'); };
    const mid = new IntersectionObserver((es) => es.forEach((e) => { if (e.isIntersecting) mark(e.target.id); else if (onNow === e.target.id) mark(''); }), { rootMargin: '-45% 0px -54% 0px' });
    Object.keys(links).forEach((id) => mid.observe(doc.getElementById(id)));
  }
  const lang = $('.k-lang');
  if (lang) lang.addEventListener('click', () => { if (location.hash) lang.href = lang.getAttribute('href').split('#')[0] + location.hash; });
})();
