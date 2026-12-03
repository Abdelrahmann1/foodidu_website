// Finds a place's own Instagram, Facebook, TikTok and elmenus pages in Bing results (step 2 of app_links.py).
// Search engines block scripts, but a bing.com tab of the in-app browser answers fetch('/search?q=…'):
// load this file's text in that tab once, then call FOODIDU_SEARCH(jobs) with the jobs app_links.py wrote.
// It runs in the background; window.__fd.out collects {place id: {i, f, t, m, g}} (g = searches that came back unrelated);
// window.__fd.stop = true ends it after the place it is on.
//
// A result is taken only when its title or account carries the place's name (Latin or Arabic) and it also
// names Egypt, Cairo, Giza or the area. Area and branch words are dropped from the name first ("Cilantro Degla
// Maadi" is "cilantro"). A one-word name must be both the title and the account, a longer one may be contained.
// Several accounts that pass: the one whose title or account is exactly the name, else nothing.
window.FOODIDU_SEARCH = async (jobs) => {
  const S = window.__fd = window.__fd || { out: {}, raw: {}, busy: 0 };
  S.busy++;
  const sleep = ms => new Promise(r => setTimeout(r, ms));
  const dec = t => { try { return decodeURIComponent(t); } catch (e) { return t; } };   // a link may carry a broken % escape
  const GENERIC = new Set(['restaurant', 'restaurants', 'resturant', 'cafe', 'coffee', 'and', 'the', 'branch', 'egypt', 'cairo', 'giza', 'eg',
    'official', 'مطعم', 'مطاعم', 'كافيه', 'فرع', 'حلواني', 'مشويات', 'اسماك', 'للمشويات', 'للماكولات', 'البحريه', 'مصر',
    // where a branch is, not what the place is called
    'maadi', 'degla', 'zamalek', 'heliopolis', 'korba', 'nasr', 'zayed', 'sheikh', 'october', 'tagamoa', 'tagmo3', 'settlement', 'rehab',
    'madinaty', 'shorouk', 'obour', 'mokattam', 'katameya', 'dokki', 'mohandessin', 'mohandseen', 'agouza', 'haram', 'faisal', 'downtown',
    'imbaba', 'helwan', 'shubra', 'shoubra', 'abbassia', 'manial', 'elmanial', 'almaza', 'citystars', 'newcairo', 'uptown', 'mall',
    'sheraton', 'city', 'centre', 'center',
    'المعادي', 'الزمالك', 'مدينتي', 'الشروق', 'العبور', 'المقطم', 'الدقي', 'المهندسين', 'الهرم', 'فيصل', 'امبابه', 'حلوان', 'شبرا', 'العباسيه',
    'المنيل', 'التجمع', 'الخامس', 'الشيراتون', 'اكتوبر', 'زايد', 'الشيخ', 'القاهره', 'الجيزه']);
  const MARKS = new RegExp('[\\u0300-\\u036f\\u064b-\\u0655\\u0670\\u0640]', 'g');   // accents, Arabic vowel marks and tatweel
  const fold = t => (t || '').toLowerCase().normalize('NFD').replace(MARKS, '')
    .replace(/ى/g, 'ي').replace(/ة/g, 'ه').replace(/ı/g, 'i');
  const LAT = /[a-z0-9]+/g, ARA = new RegExp('[\\u0621-\\u064a]+', 'g'), ANY = new RegExp('[a-z0-9\\u0621-\\u064a]+', 'g');
  const words = (t, re) => (fold(t).match(re) || []).filter(w => !GENERIC.has(w));
  const flat = t => words(t, ANY).join('');
  const keysOf = (...names) => {
    const contain = new Set(), exact = new Set();
    for (const name of names) {
      // "Wimpy | Sheraton", "Room Art Space - Garden City": what follows the name in the same alphabet is where the branch is.
      // "Chickin Worx - تشيكين وركس": in the other alphabet it is the name again.
      const seen = new Set();
      for (const part of (name || '').split(/\s+[-–|]\s+|[()|،,]/)) {
        const now = [];
        for (const re of [LAT, ARA]) {
          const w = words(part, re), j = w.join('');
          if (!w.length || seen.has(re)) continue;
          now.push(re);
          if (j.length < 4) continue;
          if (w.length >= 2 && j.length >= 8) contain.add(j); else exact.add(j);
          if (re === LAT && w.length >= 3 && (w[0] + w[1]).length >= 9) contain.add(w[0] + w[1]);   // not in Arabic: "كبابجي ابو" starts many names
        }
        now.forEach(re => seen.add(re));
      }
    }
    return { contain: [...contain], exact: [...exact] };
  };
  const TAILS = ['restaurants', 'restaurant', 'official', 'egypt', 'cairo', 'cafe', 'coffee', 'eg'];
  const bare = h => { let s = flat(h.replace(/[._]/g, ' ')), again = true; while (again) { again = false; for (const t of TAILS) if (s.length > t.length + 3 && s.endsWith(t)) { s = s.slice(0, -t.length); again = true; } } return s; };
  // A one-word name ("cilantro") has look-alike pages: it must be the title and the account. A longer name is exact when either is.
  const isExact = (k, head, handle) => (k.exact.includes(flat(head)) && flat(head) === bare(handle)) || [flat(head), bare(handle)].some(t => k.contain.includes(t));
  const carries = (k, head, handle) => isExact(k, head, handle) || k.contain.some(c => flat(head).includes(c) || flat(handle.replace(/[._]/g, ' ')).includes(c));
  const GEO = ['egypt', 'cairo', 'giza', 'مصر', 'القاهرة', 'القاهره', 'الجيزة', 'الجيزه', '🇪🇬', '+20', 'new cairo'];
  const inEgypt = (blob, handle, more) => { const b = blob.toLowerCase(), h = handle.toLowerCase(); return GEO.concat(more).some(g => g && b.includes(g)) || /(?<!\d)01[0125]\d{8}(?!\d)/.test(b) || /(eg|egypt|cairo)$/.test(h) || more.some(g => g && h.replace(/[._-]/g, '').includes(g.replace(/ /g, ''))); };
  const NOT = new Set(['sharer', 'share', 'tr', 'plugins', 'dialog', 'p', 'reel', 'reels', 'explore', 'accounts', 'tv', 'stories', 'login', 'policies', 'help',
    'about', 'legal', 'privacy', 'hashtag', 'watch', 'groups', 'events', 'pages', 'people', 'tag', 'discover', 'embed', 'video', 'music', 'gaming',
    'marketplace', 'business', 'photo.php', 'photo', 'media', 'permalink.php', 'story.php', 'public', 'search', 'directory', 'places', 'posts', 'videos', 'photos']);
  const account = (url) => {
    let u; try { u = new URL(url); } catch (e) { return null; }
    const host = u.hostname.toLowerCase().replace(/^(www|m|web|[a-z]{2}-[a-z]{2})\./, ''), parts = u.pathname.split('/').filter(Boolean);
    if (!parts.length) return null;
    const first = dec(parts[0]), low = first.toLowerCase(), rest = parts.slice(1).map(x => x.toLowerCase());
    // Only an account's own page: a post or a video under it is often somebody else writing about the place.
    const tab = tabs => !rest.length || (rest.length === 1 && tabs.includes(rest[0]));
    if (host === 'instagram.com' && !NOT.has(low) && /^[a-z0-9._]{2,30}$/.test(low) && tab(['reels', 'tagged'])) return ['i', `https://www.instagram.com/${low}/`, low];
    if (host === 'tiktok.com' && low.startsWith('@') && low.length > 2 && !rest.length) return ['t', `https://www.tiktok.com/${low}`, low.slice(1)];
    if (host === 'facebook.com') {
      if (low === 'profile.php') { const id = u.searchParams.get('id'); return /^\d+$/.test(id || '') ? ['f', `https://www.facebook.com/profile.php?id=${id}`, ''] : null; }
      if (low === 'p' && parts.length === 2) return ['f', `https://www.facebook.com/p/${parts[1]}/`, dec(parts[1]).replace(/-\d+$/, '')];
      if (low === 'people' && parts.length === 3) return ['f', `https://www.facebook.com/people/${parts[1]}/${parts[2]}/`, dec(parts[1])];
      if (!NOT.has(low) && /^[A-Za-z0-9.\-_]{3,80}$/.test(first) && tab(['about', 'reviews', 'photos', 'videos', 'menu', 'reels', 'mentions', 'posts'])) return ['f', `https://www.facebook.com/${first}`, first];
    }
    return null;
  };
  const search = async (q) => {
    const doc = new DOMParser().parseFromString(await (await fetch('/search?q=' + encodeURIComponent(q) + '&setlang=en&cc=EG')).text(), 'text/html');
    return [...doc.querySelectorAll('li.b_algo')].slice(0, 10).map(li => {
      const a = li.querySelector('h2 a'); let u = a ? a.href : '';
      const m = u.match(/[?&]u=a1([^&]+)/); if (m) { try { u = atob(m[1].replace(/-/g, '+').replace(/_/g, '/')); } catch (e) { /* keep the redirect */ } }
      return [u, a ? a.textContent : '', (li.querySelector('.b_caption p, .b_lineclamp2, .b_lineclamp3, .b_algoSlug') || {}).textContent || ''];
    });
  };
  const head = title => title.split(/\s\(@|\s?[|•·,]\s|\s-\s|\smenu\b/i)[0];
  for (const [pid, name, ar, areaEn, areaAr, need] of jobs) {
    if (S.stop) break;
    if (S.out[pid]) continue;
    try {
      const k = keysOf(name, ar), more = [areaEn.toLowerCase(), areaAr], first = name.split(/\s+[-–|]\s+/)[0];
      const base = /[a-z]{3}/i.test(first) ? `${first} ${areaEn}` : `${name} ${areaAr}`;
      const pool = []; let g = 0;
      // Bing sometimes answers a scripted search with unrelated pages: a result that names the place at all tells the two apart.
      const related = r => r.some(([u, t]) => { let f = flat(t); try { f += ' ' + flat(dec(u)); } catch (e) { /* odd link */ } return k.contain.concat(k.exact).some(c => f.includes(c)); });
      const pick = (kind) => {
        const seen = new Map();
        for (const [u, t, s] of pool) {
          const acc = account(u);
          if (!acc || acc[0] !== kind || seen.has(acc[1]) || !carries(k, head(t), acc[2]) || !inEgypt(t + ' ' + s, acc[2], more)) continue;
          seen.set(acc[1], isExact(k, head(t), acc[2]));
        }
        const all = [...seen.keys()], strong = all.filter(u => seen.get(u));
        return all.length === 1 ? all[0] : strong.length === 1 ? strong[0] : '';
      };
      const menu = () => {
        for (const [u, t] of pool) {
          let x; try { x = new URL(u); } catch (e) { continue; }
          const parts = x.pathname.split('/').filter(Boolean);
          if (x.hostname.replace(/^www\./, '') !== 'elmenus.com' || parts[0] !== 'cairo' || !parts[1] || parts[1].startsWith('search')) continue;   // not its search pages
          const slug = dec(parts[1]).replace(/-[a-z0-9]{3,6}$/, '').replace(/-/g, ' ');
          if (carries(k, head(t), slug)) return `https://www.elmenus.com/cairo/${parts[1]}`;
        }
        return '';
      };
      const found = () => ({ i: pick('i'), f: pick('f'), t: pick('t'), m: menu() });
      let o = found();
      for (const [kind, word] of [['i', 'instagram'], ['f', 'facebook'], ['t', 'tiktok'], ['m', 'menu elmenus']]) {
        if (!need.includes(kind) || o[kind]) continue;
        let r = await search(`${base} ${word}`);
        if (!related(r)) { await sleep(2500); r = await search(`${base} ${word}`); if (!related(r)) g++; }
        pool.push(...r); o = found();
        await sleep(900 + Math.random() * 700);
      }
      const out = { g };
      for (const kind of need) if (o[kind]) out[kind] = o[kind];
      S.out[pid] = out;
      S.raw[pid] = pool.filter(([u]) => account(u) || u.includes('elmenus.com')).map(([u, t]) => [u, t.slice(0, 80)]);
    } catch (e) { S.out[pid] = { error: String(e) }; }
  }
  S.busy--;
};
