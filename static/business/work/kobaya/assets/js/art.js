/* KOBAYA — illustration engine. Every cup, fruit, the mascot and the map on the site is inline SVG drawn here. */
window.KArt = (() => {
  const INK = '#2B1708', CREAM = '#FFF7E0';
  let uid = 0;
  const nid = (p) => p + (++uid);
  const rgb = (hex) => { const n = parseInt(hex.slice(1), 16); return [n >> 16, (n >> 8) & 255, n & 255]; };
  const hex = (c) => '#' + c.map((v) => Math.max(0, Math.min(255, Math.round(v))).toString(16).padStart(2, '0')).join('');
  const shade = (h, k) => hex(rgb(h).map((v) => (k < 0 ? v * (1 + k) : v + (255 - v) * k)));
  const blend = (list) => hex([0, 1, 2].map((i) => list.reduce((s, h) => s + rgb(h)[i], 0) / list.length));
  const st = (w) => `stroke="${INK}" stroke-width="${w || 5}" stroke-linejoin="round" stroke-linecap="round"`;
  const shine = (d, w) => `<path d="${d}" fill="none" stroke="#fff" stroke-opacity=".6" stroke-width="${w || 6}" stroke-linecap="round"/>`;

  /* ---------- fruit: each one is drawn in a 100 x 100 box ---------- */
  const slice = (rind, flesh, pith) => {
    let spokes = '';
    for (let i = 0; i < 8; i++) { const a = i * Math.PI / 4; spokes += `M50 50L${(50 + 31 * Math.cos(a)).toFixed(1)} ${(50 + 31 * Math.sin(a)).toFixed(1)}`; }
    return `<circle cx="50" cy="50" r="42" fill="${rind}" ${st()}/><circle cx="50" cy="50" r="35" fill="${pith}"/><circle cx="50" cy="50" r="31" fill="${flesh}"/><path d="${spokes}" stroke="${pith}" stroke-width="3.5" stroke-linecap="round"/><circle cx="50" cy="50" r="5" fill="${pith}"/>`;
  };
  const ring = (n, r, fn) => { let s = ''; for (let i = 0; i < n; i++) { const a = i * 2 * Math.PI / n; s += fn((50 + r * Math.cos(a)).toFixed(1), (50 + r * Math.sin(a)).toFixed(1), Math.round(a * 180 / Math.PI)); } return s; };
  const drop = (col) => `<path d="M50 6C66 30 82 46 82 64 82 82 68 94 50 94 32 94 18 82 18 64 18 46 34 30 50 6Z" fill="${col}" ${st()}/>` + shine('M32 64C32 54 37 46 42 40');

  const FR = {
    orange: () => slice('#FF8A1F', '#FFB347', '#FFE7BF'),
    lemon: () => slice('#F2CF1D', '#FFEE7A', '#FFFBD6'),
    lime: () => slice('#5FA83A', '#BFE27C', '#EEF9D2'),
    kiwi: () => `<circle cx="50" cy="50" r="42" fill="#8A5A2B" ${st()}/><circle cx="50" cy="50" r="35" fill="#9BCB4B"/><ellipse cx="50" cy="50" rx="11" ry="13" fill="#F3F7D0"/>` + ring(10, 21, (x, y, a) => `<ellipse cx="${x}" cy="${y}" rx="2.2" ry="4" fill="${INK}" transform="rotate(${a + 90} ${x} ${y})"/>`),
    guava: () => `<circle cx="50" cy="50" r="42" fill="#C6D95B" ${st()}/><circle cx="50" cy="50" r="33" fill="#FF9DAE"/>` + ring(8, 16, (x, y) => `<circle cx="${x}" cy="${y}" r="3" fill="#FFE9C9"/>`) + '<circle cx="50" cy="50" r="3" fill="#FFE9C9"/>',
    strawberry: () => `<path d="M50 94C24 76 8 52 16 32 22 16 40 14 50 24 60 14 78 16 84 32 92 52 76 76 50 94Z" fill="#F23D5E" ${st()}/>`
      + [[34, 40], [50, 46], [66, 40], [40, 58], [60, 58], [50, 72], [28, 52], [72, 52]].map(([x, y]) => `<ellipse cx="${x}" cy="${y}" rx="2.4" ry="3.6" fill="#FFD86B"/>`).join('')
      + `<path d="M50 28 30 12 44 16 50 3 56 16 70 12Z" fill="#3FA34D" ${st(4)}/>`,
    mango: () => `<path d="M20 60C12 34 34 10 60 14 86 18 96 46 82 68 70 88 40 94 28 80 23 74 22 68 20 60Z" fill="#FFB21A" ${st()}/><path d="M56 78C72 76 82 62 82 50 78 66 68 74 56 78Z" fill="#FF6B3D" opacity=".55"/>` + shine('M30 60C27 44 38 27 55 24') + `<path d="M56 15C58 5 68 0 80 4 76 13 68 17 56 15Z" fill="#3FA34D" ${st(4)}/>`,
    banana: () => `<path d="M12 30C16 64 44 88 82 82 90 80 91 71 84 70 56 66 38 50 28 24 25 17 11 21 12 30Z" fill="#FFE07A" ${st()}/><path d="M24 40C32 58 48 70 68 74" fill="none" stroke="#F2C230" stroke-width="4" stroke-linecap="round"/><path d="M12 30 9 20" ${st(6)}/>`,
    pom: () => `<path d="M39 24 42 8 50 17 58 8 61 24Z" fill="#C2183A" ${st()}/><circle cx="50" cy="56" r="37" fill="#C2183A" ${st()}/>` + shine('M27 52C29 40 37 33 46 31'),
    blueberry: () => [[35, 62, 23], [66, 64, 21], [50, 36, 22]].map(([x, y, r]) => `<circle cx="${x}" cy="${y}" r="${r}" fill="#6B4BD6" ${st()}/><circle cx="${x}" cy="${y - 3}" r="4.5" fill="#3A237F"/>` + shine(`M${x - r + 7} ${y}C${x - r + 7} ${y - 6} ${x - r + 10} ${y - 10} ${x - r + 14} ${y - 12}`, 4)).join(''),
    avocado: () => `<path d="M50 6C70 6 78 30 82 52 86 76 70 94 50 94 30 94 14 76 18 52 22 30 30 6 50 6Z" fill="#5E8F2F" ${st()}/><path d="M50 17C63 17 69 35 72 52 75 70 64 84 50 84 36 84 25 70 28 52 31 35 37 17 50 17Z" fill="#DDEB8A"/><circle cx="50" cy="61" r="15" fill="#8A5A2B" ${st(4)}/>`,
    mint: () => `<path d="M50 94C22 74 16 36 50 6 84 36 78 74 50 94Z" fill="#4CB86B" ${st()}/><path d="M50 82V24M50 62 36 50M50 62 64 50M50 44 40 35M50 44 60 35" fill="none" stroke="#2E8A4A" stroke-width="3.5" stroke-linecap="round"/>`,
    cane: () => `<g transform="rotate(22 50 50)"><rect x="35" y="4" width="30" height="92" rx="13" fill="#B6D66A" ${st()}/><path d="M36 36H64M36 66H64" stroke="#7FA23A" stroke-width="5"/>` + shine('M44 14V28', 5) + `</g><path d="M66 12C78 2 92 6 96 16 84 22 72 20 66 12Z" fill="#3FA34D" ${st(4)}/>`,
    carrot: () => `<path d="M50 30 40 6M50 30 51 2M50 30 63 7" stroke="#3FA34D" stroke-width="8" stroke-linecap="round"/><path d="M50 96C44 80 30 52 28 38 26 26 74 26 72 38 70 52 56 80 50 96Z" fill="#FF8A1F" ${st()}/><path d="M38 46H48M52 60H61M43 72H51" stroke="#D9650A" stroke-width="3.5" stroke-linecap="round"/>`,
    date: () => `<ellipse cx="50" cy="52" rx="23" ry="39" fill="#7A4A2A" ${st()} transform="rotate(24 50 50)"/><path d="M42 26C36 38 34 52 38 66" fill="none" stroke="#B07A4E" stroke-width="5" stroke-linecap="round" transform="rotate(24 50 50)"/>`,
    ice: () => `<g transform="rotate(12 50 50)"><rect x="15" y="15" width="70" height="70" rx="17" fill="#DDF3FF" fill-opacity=".9" ${st()}/>` + shine('M29 40C31 32 37 28 45 27') + '</g>',
    honey: () => drop('#F5A623'),
    ginger: () => `<path d="M18 60C10 44 26 30 40 36 44 20 66 16 72 32 90 30 96 52 82 60 88 76 70 90 56 80 44 92 20 80 18 60Z" fill="#E3C28A" ${st()}/><path d="M36 54C42 50 48 52 52 58M62 44C66 42 70 44 72 48" fill="none" stroke="#B8935A" stroke-width="3.5" stroke-linecap="round"/>`,
    chia: () => `<circle cx="50" cy="50" r="42" fill="#F3EBD6" ${st()}/>` + ring(9, 24, (x, y) => `<circle cx="${x}" cy="${y}" r="3.4" fill="${INK}"/>`) + ring(4, 9, (x, y) => `<circle cx="${x}" cy="${y}" r="3.4" fill="${INK}"/>`),
  };
  const fruitInner = (kind) => (kind.indexOf('drop:') === 0 ? drop(kind.slice(5)) : (FR[kind] || FR.ice)());
  const fruit = (kind) => `<svg class="k-fruit" viewBox="0 0 100 100" aria-hidden="true" focusable="false">${fruitInner(kind)}</svg>`;

  /* ---------- the cup: drawn in a 240 x 360 box ---------- */
  const BODY = 'M34 100 58 318Q60 336 78 336H162Q180 336 182 318L206 100Z';
  function cupInner(o) {
    o = o || {};
    const cols = [].concat(o.juice || '#FFB21A'), c = nid('kc'), top = 134;
    const wave = (y) => `M20 ${y}Q70 ${y - 9} 120 ${y}T220 ${y}V340H20Z`;
    let fill;
    if (o.layers && cols.length > 1) fill = cols.map((col, i) => `<path d="${wave(Math.round(top + (336 - top) * i / cols.length))}" fill="${col}"/>`).join('');
    else fill = `<linearGradient id="${c}g" x1="0" y1="0" x2="0" y2="1"><stop offset="0" stop-color="${cols[0]}"/><stop offset="1" stop-color="${cols[1] || shade(cols[0], -0.2)}"/></linearGradient><path d="${wave(top)}" fill="url(#${c}g)"/>`;
    const empty = o.empty ? '' : `<g opacity=".94">${fill}</g>`
      + (o.ice === false ? '' : '<rect x="68" y="146" width="38" height="38" rx="9" fill="#fff" opacity=".5" transform="rotate(-14 87 165)"/><rect x="120" y="158" width="33" height="33" rx="8" fill="#fff" opacity=".4" transform="rotate(18 136 174)"/>')
      + '<circle cx="150" cy="232" r="5" fill="#fff" opacity=".45"/><circle cx="92" cy="268" r="4" fill="#fff" opacity=".4"/><circle cx="136" cy="296" r="3" fill="#fff" opacity=".4"/>'
      + `<path d="M20 ${top}Q70 ${top - 9} 120 ${top}T220 ${top}" fill="none" stroke="#fff" stroke-opacity=".7" stroke-width="5"/>`;
    const sw = 'M188 16 165 50 138 292';
    const straw = o.straw === false ? '' : `<path d="${sw}" fill="none" ${st(21)}/><path d="${sw}" fill="none" stroke="${CREAM}" stroke-width="12" stroke-linejoin="round" stroke-linecap="round"/><path d="${sw}" fill="none" stroke="${o.stripe || '#E5352B'}" stroke-width="12" stroke-dasharray="11 15" stroke-linejoin="round"/>`;
    const face = '<g class="k-eyes"><circle cx="98" cy="216" r="14" fill="#fff" ' + st(4) + '/><circle cx="142" cy="216" r="14" fill="#fff" ' + st(4) + '/><circle cx="101" cy="218" r="6.5" fill="' + INK + '"/><circle cx="145" cy="218" r="6.5" fill="' + INK + '"/></g>'
      + `<path d="M98 248Q120 270 142 248" fill="none" ${st(6)}/><circle cx="78" cy="244" r="9" fill="#FF7E9A" opacity=".55"/><circle cx="162" cy="244" r="9" fill="#FF7E9A" opacity=".55"/>`;
    const label = `<circle cx="120" cy="238" r="33" fill="${CREAM}" ${st(5)}/><path d="M108 222V254M108 240 130 222M114 236 131 254" fill="none" ${st(8)}/>`;
    const garnish = o.garnish ? `<g transform="translate(6 30) rotate(-16 40 40) scale(.8)">${fruitInner(o.garnish)}</g>` : '';
    return '<ellipse cx="120" cy="345" rx="76" ry="11" fill="#000" opacity=".16"/>' + straw
      + `<clipPath id="${c}"><path d="${BODY}"/></clipPath><path d="${BODY}" fill="#fff" fill-opacity=".4"/>`
      + `<g clip-path="url(#${c})">${empty}<path d="M54 116 72 316" stroke="#fff" stroke-opacity=".38" stroke-width="12" stroke-linecap="round"/></g>`
      + `<path d="${BODY}" fill="none" ${st(7)}/><rect x="24" y="86" width="192" height="25" rx="12.5" fill="${CREAM}" ${st(7)}/>`
      + (o.face ? face : o.label === false ? '' : label) + garnish;
  }
  const cup = (o) => `<svg class="k-cup" viewBox="0 0 240 360" aria-hidden="true" focusable="false">${cupInner(o)}</svg>`;

  // the mascot: the cup with a face, arms and legs; one arm waves (.k-wave)
  function mascot(o) {
    const arm = (d) => `<path d="${d}" fill="none" ${st(9)}/>`, hand = (x, y) => `<circle cx="${x}" cy="${y}" r="13" fill="${CREAM}" ${st(6)}/>`;
    return '<svg class="k-mascot" viewBox="0 0 300 404" aria-hidden="true" focusable="false">'
      + `<g class="k-wave">${arm('M74 236C42 220 26 186 30 154')}${hand(30, 144)}</g>${arm('M228 240C262 252 270 282 252 302')}${hand(250, 306)}`
      + arm('M126 338V382') + arm('M176 338V382') + `<path d="M98 388H130M174 388H206" fill="none" ${st(13)}/>`
      + `<g transform="translate(30 4)">${cupInner(Object.assign({ face: true, garnish: 'orange' }, o))}</g></svg>`;
  }

  // a little heap of fruit
  const pile = (kinds) => `<svg class="k-pile" viewBox="0 0 220 170" aria-hidden="true" focusable="false">`
    + kinds.map((k, i) => { const p = [[10, 60, -12, 1], [112, 62, 14, 1], [58, 4, 4, 1.05], [70, 84, -6, .8]][i % 4]; return `<g transform="translate(${p[0]} ${p[1]}) rotate(${p[2]} 50 50) scale(${p[3]})">${fruitInner(k)}</g>`; }).join('') + '</svg>';

  // the map: the Nile, a few streets and a pin for every branch
  function map(branches) {
    const pin = (b) => `<g class="k-pin" data-branch="${b.key}" transform="translate(${b.x} ${b.y})"><g class="k-pin-in"><path d="M0 0C-17 -22 -22 -33 -22 -44A22 22 0 0 1 22 -44C22 -33 17 -22 0 0Z" ${st(4)}/><circle cy="-44" r="9" fill="${CREAM}"/></g></g>`;
    return '<svg class="k-map-svg" viewBox="0 0 340 290" role="img" aria-hidden="true" focusable="false"><rect width="340" height="290" fill="#FBEBC4"/>'
      + '<g fill="#F3DDAA"><rect x="16" y="130" width="70" height="46" rx="10"/><rect x="232" y="24" width="84" height="56" rx="10"/><rect x="226" y="130" width="58" height="40" rx="10"/><rect x="30" y="206" width="96" height="58" rx="10"/><rect x="100" y="20" width="50" height="34" rx="9"/></g>'
      + '<g fill="none" stroke="#fff" stroke-width="9" stroke-linecap="round"><path d="M-10 100H110M250 100H350M-10 190H150M236 190H350M94 -10V86M300 -10V300M40 120V300"/></g>'
      + '<path d="M196 -10C214 44 158 84 190 150 214 200 196 250 210 300" fill="none" stroke="#7CC6F2" stroke-width="40" stroke-linecap="round"/><path d="M196 -10C214 44 158 84 190 150 214 200 196 250 210 300" fill="none" stroke="#B5E2FA" stroke-width="6" stroke-dasharray="2 22" stroke-linecap="round"/>'
      + '<g fill="#8FCB6B"><circle cx="128" cy="150" r="13"/><circle cx="146" cy="160" r="9"/><circle cx="262" cy="96" r="11"/><circle cx="60" cy="238" r="12"/></g>'
      + branches.map(pin).join('') + '</svg>';
  }

  return { cup, cupInner, fruit, mascot, pile, map, blend, shade, INK };
})();
