/* ============================================================
   Modulus · Braun UI  —  home screen
   Talks to the Modulus HTTP API on :6555 (same origin when served
   from /.t/htsrv). Falls back to demo data when the box is offline
   so the page still renders for previewing.
   ============================================================ */

'use strict';

/* ---------- CONFIG (edit me) ---------- */
const ROOM = 'LIVING ROOM';

// App tiles. `app` = exact name the launcher expects (api://play.app:<app>).
// Add/remove/reorder freely — the grid rebuilds itself.
const APPS = [
  { label: 'Netflix',     app: 'Netflix',      icon: 'netflix'  },
  { label: 'Hulu',        app: 'Hulu',         icon: 'hulu'     },
  { label: 'Paramount+',  app: 'Paramountplus',icon: 'paramount'},
  { label: 'Apple TV+',   app: 'AppleTV',      icon: 'appletv'  },
  { label: 'HBO Max',     app: 'Max',          icon: 'max'      },
  { label: 'Prime Video', app: 'Amazon',       icon: 'prime'    },
  { label: 'Disney+',     app: 'Disneyplus',   icon: 'disney'   },
  { label: 'YouTube',     app: 'YouTube',      icon: 'youtube'  },
  // utility tiles (line icons + caption)
  { label: 'Web Browser', action: 'jump', arg: 'browseweb', util: true, icon: 'browser' },
  { label: 'Settings',    view: 'settings', util: true, icon: 'settings' },
  { label: 'Add App',     action: 'add', add: true, util: true, icon: 'add' },
];

/* ---------- APP LOGOS (inline SVG, borderless, readable on paper) ---------- */
const ICONS = {
  netflix: '<svg viewBox="0 0 40 48"><path d="M8 2h8v44H8z" fill="#E50914"/><path d="M24 2h8v44h-8z" fill="#E50914"/><path d="M8 2h8l16 44h-8z" fill="#B1060F"/></svg>',
  youtube: '<svg viewBox="0 0 162 34"><rect x="0" y="1" width="46" height="32" rx="8" fill="#FF0000"/><path d="M18 9l15 8-15 8z" fill="#fff"/><text x="55" y="26" font-family="Helvetica Neue,Arial,sans-serif" font-weight="700" font-size="25" fill="#282828">YouTube</text></svg>',
  hulu: '<svg viewBox="0 0 118 40"><text x="0" y="33" font-family="Helvetica Neue,Arial,sans-serif" font-weight="800" font-size="40" letter-spacing="-1" fill="#1CE783">hulu</text></svg>',
  prime: '<svg viewBox="0 0 150 46"><text x="2" y="29" font-family="Helvetica Neue,Arial,sans-serif" font-weight="700" font-size="27" fill="#1A98FF">prime</text><text x="76" y="29" font-family="Helvetica Neue,Arial,sans-serif" font-weight="300" font-size="27" fill="#1A98FF">video</text><path d="M4 37 Q42 48 86 38" stroke="#FF9900" stroke-width="4" fill="none" stroke-linecap="round"/></svg>',
  disney: '<svg viewBox="0 0 156 44"><text x="0" y="33" font-family="Georgia,\'Times New Roman\',serif" font-style="italic" font-weight="700" font-size="36" fill="#1140C9">Disney</text><text x="120" y="22" font-family="Helvetica Neue,Arial,sans-serif" font-weight="700" font-size="22" fill="#1140C9">+</text></svg>',
  appletv: '<svg viewBox="0 0 132 46"><path d="M22 13c1.6 0 3.3-1 5-1 2.1.1 3.7.9 4.8 2.3-4.3 2.6-3.6 8.6.8 10.3-.8 2.2-1.9 4.4-3.6 5.9-1 .9-2.1 1.8-3.5 1.8-1.4 0-1.9-.8-3.5-.8s-2.2.8-3.5.8c-1.4 0-2.5-1-3.5-2-2.8-3-4-8.3-1.7-11.9 1-1.6 2.8-2.6 4.7-2.6 1.5 0 2.8 1 3.5 1zm3-2.3c.8-1 1.4-2.4 1.2-3.7-1.2.1-2.6.8-3.4 1.8-.7.8-1.4 2.2-1.2 3.5 1.3.1 2.6-.6 3.4-1.6z" fill="#111"/><text x="40" y="33" font-family="Helvetica Neue,Arial,sans-serif" font-weight="700" font-size="30" fill="#111">tv+</text></svg>',
  max: '<svg viewBox="0 0 108 44"><text x="0" y="35" font-family="Helvetica Neue,Arial,sans-serif" font-weight="800" font-size="44" letter-spacing="-2" fill="#0046FF">max</text></svg>',
  paramount: '<svg viewBox="0 0 182 48"><path d="M58 6l9 15H49z" fill="#0064FF"/><text x="0" y="42" font-family="Helvetica Neue,Arial,sans-serif" font-weight="700" font-size="24" fill="#0064FF">Paramount+</text></svg>',
  browser: '<svg viewBox="0 0 48 48" fill="none" stroke="#1a1a18" stroke-width="2.4"><circle cx="24" cy="24" r="19"/><ellipse cx="24" cy="24" rx="8" ry="19"/><path d="M5.5 24h37M8.5 14h31M8.5 34h31"/></svg>',
  settings: '<svg viewBox="0 0 48 48" fill="none" stroke="#1a1a18" stroke-width="2.4" stroke-linecap="round"><circle cx="24" cy="24" r="7"/><path d="M24 3v7M24 38v7M3 24h7M38 24h7M9 9l5 5M34 34l5 5M39 9l-5 5M14 34l-5 5"/></svg>',
  add: '<svg viewBox="0 0 48 48" fill="none" stroke="#e8661e" stroke-width="3.2" stroke-linecap="round"><path d="M24 12v24M12 24h24"/></svg>',
};

const RECENT_COUNT = 7;        // posters on the home "Recently Recorded" row
const API_BASE = '';           // '' = same origin. For remote dev set e.g. 'http://192.168.1.72:6555'
const CACHE_BUST = Date.now(); // stable within a load, fresh on reload -> updated posters appear

/* ---------- API CLIENT ---------- */
let ONLINE = false;

async function api(cmd, { timeout = 6000 } = {}) {
  const ctl = new AbortController();
  const t = setTimeout(() => ctl.abort(), timeout);
  try {
    const res = await fetch((API_BASE || '') + '/', {
      method: 'POST',
      headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
      body: 'cmd=' + encodeURIComponent('api://' + cmd),
      signal: ctl.signal,
    });
    const text = await res.text();
    return text;
  } finally {
    clearTimeout(t);
  }
}

function setConn(on) {
  ONLINE = on;
  const d = document.getElementById('conn');
  d.classList.toggle('ok', on);
  d.classList.toggle('off', !on);
  d.title = on ? 'Connected to Modulus' : 'Preview mode (box offline)';
}

/* ---------- CLOCK ---------- */
function tickClock() {
  const d = new Date();
  let h = d.getHours(), m = d.getMinutes();
  const ampm = h >= 12 ? 'PM' : 'AM';
  h = h % 12; if (h === 0) h = 12;
  document.getElementById('clock').textContent =
    h + ':' + String(m).padStart(2, '0') + ' ' + ampm;
}

/* ---------- RENDER: apps ---------- */
function renderApps() {
  const grid = document.getElementById('apps');
  grid.innerHTML = '';
  APPS.forEach((a) => {
    const el = document.createElement('button');
    el.className = 'app' + (a.add ? ' add' : '') + (a.util ? ' util' : '');
    el.setAttribute('data-nav', '');

    const art = document.createElement('span');
    art.className = 'logo';
    const svg = ICONS[a.icon];
    if (svg) art.innerHTML = svg;
    else { art.innerHTML = ''; art.textContent = a.label; art.classList.add('word'); }
    el.appendChild(art);

    // caption only for utility tiles; brand logos stand alone
    if (a.util) {
      const cap = document.createElement('span');
      cap.className = 'cap';
      cap.textContent = a.label;
      el.appendChild(cap);
    }

    if (a.app)         { el.dataset.action = 'launch'; el.dataset.arg = a.app; }
    else if (a.action) { el.dataset.action = a.action; if (a.arg) el.dataset.arg = a.arg; }
    else if (a.view)   { el.dataset.view = a.view; }
    grid.appendChild(el);
  });
}

/* ---------- RENDER: recent recordings ---------- */
function posterCard(item) {
  const card = document.createElement('div');
  card.className = 'pcard';
  const p = document.createElement('div');
  p.className = 'poster';
  p.setAttribute('data-nav', '');
  if (item.isSeries)        { p.dataset.action = 'episodes'; p.dataset.arg = item.key; }
  else if (item.id != null) { p.dataset.action = 'play';     p.dataset.arg = item.id; }
  if (item.cover) {
    const img = document.createElement('img');
    img.src = item.cover; img.alt = item.title || '';
    img.loading = 'lazy'; img.decoding = 'async';   // off-screen posters don't block
    img.onerror = () => { img.remove(); addPh(p, item.title); };
    p.appendChild(img);
  } else {
    addPh(p, item.title);
  }
  if (item.isSeries) {
    const bdg = document.createElement('span');
    bdg.className = 'sbadge';
    bdg.textContent = item.count;
    p.appendChild(bdg);
  }
  const b = document.createElement('b'); b.textContent = item.title || 'Untitled';
  card.appendChild(p); card.appendChild(b);
  if (item.sub) { const s = document.createElement('s'); s.textContent = item.sub; card.appendChild(s); }
  return card;
}
function addPh(p, title) {
  const ph = document.createElement('div');
  ph.className = 'ph'; ph.textContent = title || '';
  p.appendChild(ph);
}

// cover art is served from the video-metadata folder the :6555 server exposes
function coverURL(coverfile) {
  if (!coverfile) return null;
  return (API_BASE || '') + '/video-metadata/' + encodeURIComponent(coverfile) + '?cb=' + CACHE_BUST;
}

// one JSON call returns the WHOLE library (video_items[]); episodes that share a
// title are collapsed into a single series entry (Kaleidescape-style).
let LIBRARY_CACHE = null;   // grouped entries, newest first
let ENTRY_BY_KEY = new Map();
let WALL_FILTER = 'all';    // all | movies | shows
let EP_CACHE = {};          // series key -> fetched episode list

function cleanTitle(t) {
  t = (t || '').trim().replace(/^\d{4,}\s+/, '');   // drop leading capture-id e.g. "972894 "
  return t.replace(/\s{2,}/g, ' ').trim() || 'Untitled';
}

async function getLibraryItems() {
  if (LIBRARY_CACHE) return LIBRARY_CACHE;
  let raw = [];
  if (!ONLINE) {
    raw = DEMO_WALL.map((d, i) => ({ id: 'd' + i, title: cleanTitle(d.title), year: d.sub || '', cover: null }));
  } else {
    try {
      const j = JSON.parse((await api('get.movies?limit=500')).trim());
      raw = (j.video_items || j.items || []).map(o => ({
        id: o.intid,
        title: cleanTitle(o.title),
        year: (o.year && o.year !== '0') ? o.year : '',
        cover: coverURL(o.coverfile),
      }));
    } catch (_) { /* leave empty */ }
  }

  // group by cleaned title -> one entry per movie / series
  const map = new Map();
  for (const it of raw) {
    const k = it.title.toLowerCase();
    if (!map.has(k)) map.set(k, []);
    map.get(k).push(it);
  }
  const entries = [];
  for (const [k, g] of map.entries()) {
    g.sort((a, b) => (parseInt(a.id) || 0) - (parseInt(b.id) || 0));
    const isSeries = g.length > 1;
    entries.push({
      key: k,
      id: g[0].id,                                   // representative item to play
      title: g[0].title,
      count: g.length,
      isSeries,
      cover: (g.find(x => x.cover) || g[0]).cover,    // first episode that has art
      year: g[0].year,
      recency: Math.max(...g.map(x => parseInt(x.id) || 0)),
      sub: isSeries ? (g.length + ' EPISODES') : (g[0].year || ''),
      members: g.map(x => ({ id: x.id, cover: x.cover })),
    });
  }
  entries.sort((a, b) => (b.recency || 0) - (a.recency || 0));   // newest first
  ENTRY_BY_KEY = new Map(entries.map(e => [e.key, e]));
  LIBRARY_CACHE = entries;
  return entries;
}

async function loadRecent() {
  const row = document.getElementById('recent');
  let items = [];
  try { items = await getLibraryItems(); } catch (_) {}
  row.innerHTML = '';
  if (!items.length) {
    const d = document.createElement('div');
    d.className = 'emptyrow';
    d.textContent = ONLINE ? 'No recordings yet.' : '';
    row.appendChild(d);
    rebuildFocus();
    return;
  }
  items.slice(0, RECENT_COUNT).forEach(it => row.appendChild(posterCard(it)));
  rebuildFocus();
}

/* ---------- RECORDINGS WALL ---------- */
async function loadWall() {
  const wall = document.getElementById('rwall');
  wall.innerHTML = '<div class="emptyrow">Loading…</div>';
  try { await getLibraryItems(); } catch (_) {}
  applyWall();
  const inp = document.getElementById('rinput');
  if (inp) inp.value = '';
}
function matchFilter(it) {
  if (WALL_FILTER === 'movies') return !it.isSeries;
  if (WALL_FILTER === 'shows')  return it.isSeries;
  return true;
}
function applyWall(q) {
  q = (q || '').trim().toLowerCase();
  const items = (LIBRARY_CACHE || []).filter(it =>
    matchFilter(it) && (!q || (it.title || '').toLowerCase().includes(q)));
  drawWall(items);
}
function filterWall(q) { applyWall(q); }   // search box calls this
function setChip(which) {
  WALL_FILTER = which;
  document.querySelectorAll('#rchips .chip').forEach(c =>
    c.classList.toggle('on', c.dataset.arg === which));
  const inp = document.getElementById('rinput');
  applyWall(inp ? inp.value : '');
}
function drawWall(items) {
  const wall = document.getElementById('rwall');
  const count = document.getElementById('rcount');
  wall.innerHTML = '';
  if (!items.length) {
    wall.innerHTML = '<div class="emptyrow">No recordings found.</div>';
  } else {
    items.forEach(it => wall.appendChild(posterCard(it)));
  }
  if (count) count.textContent = items.length + ' TITLE' + (items.length === 1 ? '' : 'S');
  rebuildFocus();
}

/* ---------- small async/util helpers (responsiveness) ---------- */
// bounded-concurrency map: avoids firing N requests at once at the
// (likely single-threaded) :6555 server, which causes head-of-line
// stalls and timeouts when a series has many episodes.
function mapPool(items, worker, concurrency = 6) {
  return new Promise((resolve) => {
    const results = new Array(items.length);
    if (!items.length) return resolve(results);
    let next = 0, done = 0;
    const runNext = () => {
      if (next >= items.length) return;
      const i = next++;
      Promise.resolve(worker(items[i], i))
        .then(r => { results[i] = r; })
        .catch(() => { results[i] = null; })
        .finally(() => {
          if (++done === items.length) resolve(results);
          else runNext();
        });
    };
    for (let k = 0; k < Math.min(concurrency, items.length); k++) runNext();
  });
}
function debounce(fn, ms) {
  let t;
  return (...a) => { clearTimeout(t); t = setTimeout(() => fn(...a), ms); };
}

/* ---------- EPISODE BROWSER (series drill-down) ---------- */
async function openEpisodes(entry) {
  if (!entry) return;
  const over = document.getElementById('epover');
  document.getElementById('eptitle').textContent = entry.title + ' · ' + entry.count + ' EPISODES';
  const list = document.getElementById('eplist');
  const inp = document.getElementById('epinput'); if (inp) inp.value = '';
  list.innerHTML = '<div class="emptyrow">Loading episodes…</div>';
  over.hidden = false;
  OVERLAY_SCOPE = over;
  rebuildFocus(); focusFirst();
  let eps = EP_CACHE[entry.key];
  if (!eps) {
    eps = await fetchEpisodes(entry, (d, n) => {
      const row = list.firstChild;
      if (row && row.classList && row.classList.contains('emptyrow'))
        row.textContent = 'Loading episodes… ' + d + '/' + n;
    });
    EP_CACHE[entry.key] = eps;
  }
  renderEpisodes(eps);
}
async function fetchEpisodes(entry, onProgress) {
  if (!ONLINE) {
    return entry.members.map((m, i) => ({ id: m.id, season: 1, episode: i + 1, subtitle: '' }));
  }
  let done = 0;
  const eps = await mapPool(entry.members, async (m) => {
    let r = { id: m.id, season: 0, episode: 0, subtitle: '' };
    try {
      const j = JSON.parse((await api('get.movies?' + m.id)).trim());
      const o = (j.video_items && j.video_items[0]) || j;
      r = { id: m.id, season: parseInt(o.season) || 0,
            episode: parseInt(o.episode) || 0, subtitle: o.subtitle || '' };
    } catch (_) {}
    if (onProgress) onProgress(++done, entry.members.length);
    return r;
  }, 6);
  eps.sort((a, b) => (a.season - b.season) || (a.episode - b.episode) ||
                     ((parseInt(a.id) || 0) - (parseInt(b.id) || 0)));
  return eps;
}
function epSE(ep) {
  return (ep.season || ep.episode)
    ? 'S' + String(ep.season).padStart(2, '0') + 'E' + String(ep.episode).padStart(2, '0')
    : '•';
}
function renderEpisodes(eps) {
  const list = document.getElementById('eplist');
  list.innerHTML = '';
  if (!eps.length) { list.innerHTML = '<div class="emptyrow">No episodes found.</div>'; rebuildFocus(); return; }
  eps.forEach(ep => {
    const row = document.createElement('button');
    row.className = 'eprow';
    row.setAttribute('data-nav', '');
    row.dataset.action = 'play'; row.dataset.arg = ep.id;
    row.dataset.search = (epSE(ep) + ' ' + (ep.subtitle || '')).toLowerCase();
    const se = document.createElement('span'); se.className = 'epse'; se.textContent = epSE(ep);
    const nm = document.createElement('span'); nm.className = 'epname';
    nm.textContent = ep.subtitle || '(untitled)';
    const pl = document.createElement('span'); pl.className = 'epplay'; pl.textContent = '▶';
    row.appendChild(se); row.appendChild(nm); row.appendChild(pl);
    list.appendChild(row);
  });
  rebuildFocus(); focusFirst();
}
function filterEpisodes(q) {
  q = (q || '').trim().toLowerCase();
  document.querySelectorAll('#eplist .eprow').forEach(r => {
    r.style.display = (!q || (r.dataset.search || '').includes(q)) ? '' : 'none';
  });
  rebuildFocus();
}
function closeEpisodes() {
  document.getElementById('epover').hidden = true;
  OVERLAY_SCOPE = null;
  rebuildFocus(); paintFocus();
}

/* ---------- NOW PLAYING ---------- */
async function loadNow() {
  const box = document.getElementById('now');
  if (!ONLINE) {
    if (DEMO_NOW) showNow(DEMO_NOW); else box.hidden = true;
    return;
  }
  try {
    const loc = (await api('state.playback')).trim();
    if (/playback/i.test(loc) && !/none|idle|menu/i.test(loc)) {
      const title = (await api('state.playback?details:title')).trim() || 'Playing';
      showNow({ title, sub: '', pct: 0 });
    } else { box.hidden = true; }
  } catch (_) { box.hidden = true; }
}
function showNow(n) {
  document.getElementById('now').hidden = false;
  document.getElementById('nowtitle').textContent = n.title || '';
  document.getElementById('nowsub').textContent = n.sub || '';
  document.getElementById('nowbar').style.width = (n.pct || 0) + '%';
  rebuildFocus();
}

/* ---------- ACTIONS ---------- */
async function doAction(el) {
  const act = el.dataset.action;
  const arg = el.dataset.arg;
  const view = el.dataset.view;

  if (view) { switchView(view); return; }

  switch (act) {
    case 'launch':
      overlay('Launching ' + labelFor(arg) + '…');
      try { await api('play.app:' + arg); } catch (_) {}
      // the app's own window takes over the TV; hide overlay after a beat
      setTimeout(hideOverlay, 4000);
      break;
    case 'jump':
      overlay('Opening…');
      try { await api('jump.' + arg); } catch (_) {}
      setTimeout(hideOverlay, 2500);
      break;
    case 'play':
      if (OVERLAY_SCOPE) closeEpisodes();
      overlay('Starting playback…');
      try { await api('play.movies:' + arg); } catch (_) {}
      setTimeout(hideOverlay, 4000);
      break;
    case 'episodes':
      openEpisodes(ENTRY_BY_KEY.get(arg));
      break;
    case 'epclose':
      closeEpisodes();
      break;
    case 'focusep': {
      const ep = document.getElementById('epinput');
      if (ep) ep.focus();
      break;
    }
    case 'resume':
      try { await api('key.playpause'); } catch (_) {}
      break;
    case 'add':
      // placeholder: the app picker comes with the Settings build
      overlay('App picker — coming in Settings');
      setTimeout(hideOverlay, 1400);
      break;
    case 'focussearch': {
      const inp = document.getElementById('rinput');
      if (inp) inp.focus();
      break;
    }
    case 'chip':
      setChip(arg);
      break;
  }
}
function labelFor(appName) {
  const a = APPS.find(x => x.app === appName);
  return a ? a.label : appName;
}

/* ---------- VIEWS ---------- */
function switchView(view) {
  document.querySelectorAll('.view').forEach(v => v.hidden = true);
  const el = document.getElementById('view-' + view);
  if (el) el.hidden = false;
  document.querySelectorAll('.navitem').forEach(n =>
    n.classList.toggle('on', n.dataset.view === view));
  if (view === 'recordings') loadWall();
  rebuildFocus();
  // focus first item of the view
  focusFirst();
}

/* ---------- OVERLAY ---------- */
function overlay(msg) {
  document.getElementById('ltext').textContent = msg;
  document.getElementById('launch').hidden = false;
}
function hideOverlay() { document.getElementById('launch').hidden = true; }

/* ============================================================
   REMOTE / KEYBOARD SPATIAL NAVIGATION
   Arrow keys move focus to the nearest focusable in that
   direction; Enter/Select activates; Esc/Back goes Home.
   Works with the C4 remote (keys delivered to Chrome) + mouse.
   ============================================================ */
let FOCUSABLES = [];
let curIdx = 0;
let OVERLAY_SCOPE = null;   // when set, navigation stays inside this element

function rebuildFocus() {
  const root = OVERLAY_SCOPE || document;
  FOCUSABLES = [...root.querySelectorAll('[data-nav]')]
    .filter(el => el.offsetParent !== null);   // visible only
  if (curIdx >= FOCUSABLES.length) curIdx = 0;
}
function paintFocus() {
  FOCUSABLES.forEach((el, i) => el.classList.toggle('foc', i === curIdx));
  const el = FOCUSABLES[curIdx];
  if (el) el.scrollIntoView({ block: 'nearest', inline: 'nearest' });
}
function focusFirst() { curIdx = 0; rebuildFocus(); paintFocus(); }

function center(el) {
  const r = el.getBoundingClientRect();
  return { x: r.left + r.width / 2, y: r.top + r.height / 2 };
}
function move(dir) {
  if (!FOCUSABLES.length) rebuildFocus();
  const from = FOCUSABLES[curIdx];
  if (!from) { curIdx = 0; paintFocus(); return; }
  const c0 = center(from);
  let best = -1, bestScore = Infinity;
  FOCUSABLES.forEach((el, i) => {
    if (i === curIdx) return;
    const c = center(el);
    const dx = c.x - c0.x, dy = c.y - c0.y;
    let primary, secondary, ok;
    if (dir === 'left')  { ok = dx < -4; primary = -dx; secondary = Math.abs(dy); }
    if (dir === 'right') { ok = dx >  4; primary =  dx; secondary = Math.abs(dy); }
    if (dir === 'up')    { ok = dy < -4; primary = -dy; secondary = Math.abs(dx); }
    if (dir === 'down')  { ok = dy >  4; primary =  dy; secondary = Math.abs(dx); }
    if (!ok) return;
    const score = primary + secondary * 2;   // prefer aligned, then nearest
    if (score < bestScore) { bestScore = score; best = i; }
  });
  if (best >= 0) { curIdx = best; paintFocus(); }
}
function activate() {
  const el = FOCUSABLES[curIdx];
  if (el) doAction(el);
}

document.addEventListener('keydown', (e) => {
  // when typing in the search box, let the field handle keys (except Escape to exit)
  if (document.activeElement && document.activeElement.tagName === 'INPUT') {
    if (e.key === 'Escape') { document.activeElement.blur(); e.preventDefault(); }
    return;
  }
  switch (e.key) {
    case 'ArrowLeft':  move('left');  e.preventDefault(); break;
    case 'ArrowRight': move('right'); e.preventDefault(); break;
    case 'ArrowUp':    move('up');    e.preventDefault(); break;
    case 'ArrowDown':  move('down');  e.preventDefault(); break;
    case 'Enter': case ' ': activate(); e.preventDefault(); break;
    case 'Escape': case 'Backspace':
      if (!document.getElementById('epover').hidden) { closeEpisodes(); }
      else if (!document.getElementById('launch').hidden) { hideOverlay(); }
      else { switchView('home'); }
      e.preventDefault(); break;
  }
});

// mouse / touch (Control4 app)
document.addEventListener('click', (e) => {
  const el = e.target.closest('[data-nav]');
  if (!el) return;
  const i = FOCUSABLES.indexOf(el);
  if (i >= 0) { curIdx = i; paintFocus(); }
  doAction(el);
});
document.addEventListener('mousemove', (e) => {
  const el = e.target.closest('[data-nav]');
  if (!el) return;
  const i = FOCUSABLES.indexOf(el);
  if (i >= 0 && i !== curIdx) { curIdx = i; paintFocus(); }
});

/* ---------- SCALE TO FIT ---------- */
function fit() {
  const s = Math.min(window.innerWidth / 1920, window.innerHeight / 1080);
  document.getElementById('stage').style.transform = 'scale(' + s + ')';
}
window.addEventListener('resize', fit);

/* ---------- DEMO DATA (preview when box offline) ---------- */
const DEMO_WALL = [
  { id:null, title:'Love Hard',       sub:'2021' }, { id:null, title:'The Bear',        sub:'2023' },
  { id:null, title:'Shrinking',       sub:'2024' }, { id:null, title:'The Penguin',     sub:'2024' },
  { id:null, title:'Fallout',         sub:'2024' }, { id:null, title:'Only Murders',    sub:'2024' },
  { id:null, title:'Slow Horses',     sub:'2024' }, { id:null, title:'Dune: Part Two',  sub:'2024' },
  { id:null, title:'Shōgun',          sub:'2024' }, { id:null, title:'Severance',       sub:'2025' },
  { id:null, title:'The Last of Us',  sub:'2025' }, { id:null, title:'Andor',           sub:'2025' },
  { id:null, title:'Poor Things',     sub:'2023' }, { id:null, title:'Oppenheimer',     sub:'2023' },
  // repeated titles preview the series-collapse + episode browser offline
  { id:null, title:'Severance',       sub:'2025' }, { id:null, title:'Severance',       sub:'2025' },
  { id:null, title:'Andor',           sub:'2025' },
];
const DEMO_NOW = { title: 'Love Hard', sub: 'STREAM RECORDING · 42 MIN LEFT', pct: 56 };

/* ---------- BOOT ---------- */
async function boot() {
  document.getElementById('room').textContent = ROOM;
  tickClock(); setInterval(tickClock, 15000);
  fit();
  renderApps();

  // wire recordings search box
  const rinput = document.getElementById('rinput');
  if (rinput) {
    const runFilter = debounce(() => filterWall(rinput.value), 120);  // smoother typing
    rinput.addEventListener('input', runFilter);
    rinput.addEventListener('keydown', (e) => { if (e.key === 'Enter') rinput.blur(); });
  }

  // wire episode search box
  const epinput = document.getElementById('epinput');
  if (epinput) {
    epinput.addEventListener('input', () => filterEpisodes(epinput.value));
    epinput.addEventListener('keydown', (e) => { if (e.key === 'Enter') epinput.blur(); });
  }

  // probe the box
  try {
    const v = await api('sys.svrversion', { timeout: 2500 });
    setConn(!!v && !/error/i.test(v));
  } catch (_) { setConn(false); }

  await loadRecent();
  await loadNow();

  rebuildFocus();
  focusFirst();
}
boot();
