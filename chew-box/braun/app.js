/* ============================================================
   Chew Box · Braun UI  —  sunset / sidebar home
   Talks to the Modulus HTTP API on :6555 (same origin when served
   from /.t/htsrv). Falls back to demo data when the box is offline.
   ============================================================ */
'use strict';

/* ---------- CONFIG ---------- */
const UI_VERSION = '1.1.0';
const ROOM = 'LIVING ROOM';
const RECENT_COUNT = 10;        // cards in Continue Watching
const API_BASE = '';            // '' = same origin. Remote dev: 'http://192.168.1.72:6555'
const LIB_MAX_AGE = 12 * 3600 * 1000;   // refetch the library at least this often

// The settings helper on the box (chew-box/scripts/chewbox-ctl.sh). The box's
// server runs plain commands through a shell, so the UI only ever sends one
// of these exact strings.
const CTL = '/home/mythtv/bin/chewbox-ctl.sh';
const BOX_CMDS = {
  status: CTL + ' status',
  upscaleOn: CTL + ' upscale on', upscaleOff: CTL + ' upscale off',
  perfOn: CTL + ' perf on', perfOff: CTL + ' perf off',
  thumbs: CTL + ' thumbs',
  library: CTL + ' library',
};

// Streaming apps. `app` = exact name the launcher expects (api://play.app:<app>).
// `bg` + `logo` render the brand tile. Order is user-editable (Arrange).
const APPS = [
  { key:'netflix',   label:'Netflix',     app:'Netflix',      bg:'#E50914',
    logo:'<svg viewBox="0 0 120 34"><text x="2" y="28" font-family="Arial" font-weight="800" font-size="26" letter-spacing="-1" fill="#fff">NETFLIX</text></svg>' },
  { key:'hulu',      label:'Hulu',        app:'Hulu',         bg:'#1CE783',
    logo:'<svg viewBox="0 0 120 40"><text x="2" y="33" font-family="Arial" font-weight="900" font-size="38" letter-spacing="-1.5" fill="#0b2e1c">hulu</text></svg>' },
  { key:'paramount', label:'Paramount+',  app:'Paramountplus',bg:'#0064FF',
    logo:'<svg viewBox="0 0 150 46"><path d="M18 8l9 15H9z" fill="#fff"/><text x="0" y="42" font-family="Arial" font-weight="700" font-size="20" fill="#fff">Paramount+</text></svg>' },
  { key:'appletv',   label:'Apple TV+',   app:'AppleTV',      bg:'#0b0b0d',
    logo:'<svg viewBox="0 0 120 46"><path d="M20 14c1.4 0 2.9-.9 4.4-.9 1.9.1 3.3.8 4.3 2-3.8 2.3-3.2 7.6.7 9.1-.7 2-1.7 3.9-3.2 5.2-.9.8-1.9 1.6-3.1 1.6-1.2 0-1.7-.7-3.1-.7s-2 .7-3.1.7c-1.2 0-2.2-.9-3.1-1.8-2.5-2.7-3.5-7.3-1.5-10.5.9-1.4 2.5-2.3 4.1-2.3 1.3 0 2.5.9 3.1.9zm2.6-2c.7-.9 1.2-2.1 1.1-3.3-1.1.1-2.3.7-3 1.6-.6.7-1.2 1.9-1.1 3.1 1.1.1 2.3-.5 3-1.4z" fill="#fff"/><text x="36" y="30" font-family="Arial" font-weight="700" font-size="24" fill="#fff">tv+</text></svg>' },
  { key:'max',       label:'HBO Max',     app:'Max',          bg:'#0a1aff',
    logo:'<svg viewBox="0 0 110 44"><text x="2" y="36" font-family="Arial" font-weight="900" font-size="42" letter-spacing="-2.5" fill="#fff">max</text></svg>' },
  { key:'prime',     label:'Prime Video', app:'Amazon',       bg:'#0f171e',
    logo:'<svg viewBox="0 0 150 46"><text x="2" y="28" font-family="Arial" font-weight="700" font-size="22" fill="#1399ff">prime</text><text x="66" y="28" font-family="Arial" font-weight="300" font-size="22" fill="#eaf4ff">video</text><path d="M4 35 Q40 46 84 36" stroke="#36c6ff" stroke-width="3.5" fill="none" stroke-linecap="round"/></svg>' },
  { key:'disney',    label:'Disney+',     app:'Disneyplus',   bg:'#0c1a55',
    logo:'<svg viewBox="0 0 150 44"><text x="0" y="32" font-family="Georgia,serif" font-style="italic" font-weight="700" font-size="34" fill="#fff">Disney</text><text x="116" y="20" font-family="Arial" font-weight="700" font-size="20" fill="#fff">+</text></svg>' },
  { key:'youtube',   label:'YouTube',     app:'YouTube',      bg:'#ffffff',
    logo:'<svg viewBox="0 0 150 34"><rect x="0" y="2" width="44" height="30" rx="7" fill="#FF0000"/><path d="M17 9l14 8-14 8z" fill="#fff"/><text x="52" y="26" font-family="Arial" font-weight="700" font-size="23" fill="#1a1a1a">YouTube</text></svg>' },
];

/* ---------- API CLIENT ---------- */
let ONLINE = false;
async function post(cmdText, timeout) {
  const ctl = new AbortController();
  const t = setTimeout(() => ctl.abort(), timeout);
  try {
    const res = await fetch((API_BASE || '') + '/', {
      method: 'POST',
      headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
      body: 'cmd=' + encodeURIComponent(cmdText),
      signal: ctl.signal,
    });
    return await res.text();
  } finally { clearTimeout(t); }
}
function api(cmd, { timeout = 6000 } = {}) { return post('api://' + cmd, timeout); }
function boxcmd(name, { timeout = 15000 } = {}) {
  const c = BOX_CMDS[name];
  if (!c) return Promise.reject(new Error('unknown box command ' + name));
  return post(c, timeout);
}
function parseKV(text) {
  const o = {};
  (text || '').split('\n').forEach(l => { const m = l.match(/^([a-z_]+)=(.*)$/); if (m) o[m[1]] = m[2].trim(); });
  return o;
}
function setConn(on) {
  ONLINE = on;
  const d = document.getElementById('conn');
  d.classList.toggle('ok', on); d.classList.toggle('off', !on);
  d.title = on ? 'Connected to Modulus' : 'Preview mode (box offline)';
}

/* ---------- CLOCK ---------- */
function tickClock() {
  const d = new Date(); let h = d.getHours(), m = d.getMinutes();
  const ampm = h >= 12 ? 'PM' : 'AM'; h = h % 12; if (h === 0) h = 12;
  document.getElementById('clock').textContent = h + ':' + String(m).padStart(2, '0') + ' ' + ampm;
}

/* ---------- small util helpers ---------- */
function debounce(fn, ms) { let t; return (...a) => { clearTimeout(t); t = setTimeout(() => fn(...a), ms); }; }
// bounded-concurrency map (the :6555 server has 20 worker threads; don't flood it)
function mapPool(items, worker, concurrency = 6) {
  return new Promise((resolve) => {
    const results = new Array(items.length);
    if (!items.length) return resolve(results);
    let next = 0, done = 0;
    const runNext = () => {
      if (next >= items.length) return;
      const i = next++;
      Promise.resolve(worker(items[i], i)).then(r => { results[i] = r; })
        .catch(() => { results[i] = null; })
        .finally(() => { if (++done === items.length) resolve(results); else runNext(); });
    };
    for (let k = 0; k < Math.min(concurrency, items.length); k++) runNext();
  });
}

/* ---------- APPS: render + arrange ---------- */
function appOrder() { try { return JSON.parse(localStorage.getItem('braun.apporder')) || []; } catch (_) { return []; } }
function saveOrder(keys) { try { localStorage.setItem('braun.apporder', JSON.stringify(keys)); } catch (_) {} }
function orderedApps() {
  const saved = appOrder();
  const byKey = new Map(APPS.map(a => [a.key, a]));
  const out = [];
  saved.forEach(k => { if (byKey.has(k)) { out.push(byKey.get(k)); byKey.delete(k); } });
  byKey.forEach(a => out.push(a));            // apps added since last save
  return out;
}
let ARRANGE = false;     // arrange mode active?
let GRAB = null;         // key of the app currently grabbed

function renderApps() {
  const grid = document.getElementById('apps');
  grid.innerHTML = '';
  orderedApps().forEach(a => {
    const el = document.createElement('button');
    el.className = 'tile' + (GRAB === a.key ? ' grab' : '');
    el.setAttribute('data-nav', '');
    el.dataset.key = a.key;
    el.dataset.action = 'launch';
    el.dataset.arg = a.app;
    el.style.background = a.bg;
    el.innerHTML = a.logo;
    grid.appendChild(el);
  });
  if (!ARRANGE) {
    const add = document.createElement('button');
    add.className = 'tile add'; add.setAttribute('data-nav', '');
    add.dataset.action = 'add';
    add.innerHTML = '<svg viewBox="0 0 24 24" fill="none" stroke="#e8661e" stroke-width="2.6" stroke-linecap="round"><path d="M12 5v14M5 12h14"/></svg><span>Add app</span>';
    grid.appendChild(add);
  }
}
function tilesPerRow() {
  const tiles = [...document.querySelectorAll('#apps .tile[data-key]')];
  if (!tiles.length) return 1;
  const top = tiles[0].offsetTop; let n = 0;
  for (const t of tiles) { if (t.offsetTop === top) n++; else break; }
  return n || 1;
}
function focusAppKey(key) {
  rebuildFocus();
  const el = document.querySelector('#apps .tile[data-key="' + key + '"]');
  const i = FOCUSABLES.indexOf(el);
  if (i >= 0) { curIdx = i; paintFocus(); }
}
function toggleArrange(force) {
  ARRANGE = (force === undefined) ? !ARRANGE : force;
  GRAB = null;
  document.body.classList.toggle('arranging', ARRANGE);
  document.getElementById('hint').hidden = !ARRANGE;
  document.getElementById('arrlbl').textContent = ARRANGE ? 'Done' : 'Arrange';
  renderApps();
  const first = orderedApps()[0];
  if (first) focusAppKey(first.key); else { rebuildFocus(); paintFocus(); }
}
function grabOrDrop(key) {
  if (GRAB === key) { GRAB = null; renderApps(); focusAppKey(key); }     // drop
  else { GRAB = key; renderApps(); focusAppKey(key); }                   // grab
}
function moveGrabbed(dir) {
  if (!GRAB) return;
  const list = orderedApps().map(a => a.key);
  const i = list.indexOf(GRAB);
  if (i < 0) return;
  const cols = tilesPerRow();
  let j = i;
  if (dir === 'left') j = i - 1;
  else if (dir === 'right') j = i + 1;
  else if (dir === 'up') j = i - cols;
  else if (dir === 'down') j = i + cols;
  if (j < 0 || j >= list.length) return;
  list.splice(j, 0, list.splice(i, 1)[0]);
  saveOrder(list);
  renderApps();
  focusAppKey(GRAB);
}

/* ---------- SIDEBAR ---------- */
function toggleMenu() {
  document.body.classList.toggle('collapsed');
  try { localStorage.setItem('braun.collapsed', document.body.classList.contains('collapsed') ? '1' : '0'); } catch (_) {}
  rebuildFocus(); paintFocus();
}

/* ---------- COVER ART ---------- */
// Art URLs carry the library hash, so the browser cache keeps posters until
// the library changes (or "Refresh library" in Settings) instead of
// re-downloading every poster on every reload.
let ART_BUST = 'x', THUMBS_OK = false;
try { THUMBS_OK = localStorage.getItem('braun.thumbs') === '1'; } catch (_) {}
function mediaURL(file) {
  if (!file) return null;
  return (API_BASE || '') + '/video-metadata/' + encodeURIComponent(file) + '?cb=' + ART_BUST;
}
// small copy made by chewbox-ctl.sh thumbs (same name, '/' -> '__', + .jpg)
function thumbURL(file) {
  if (!file || !THUMBS_OK) return null;
  return (API_BASE || '') + '/braun/thumbs/' + encodeURIComponent(file.replace(/\//g, '__') + '.jpg') + '?cb=' + ART_BUST;
}
// <img> that tries the thumbnail, then the full image, then calls onFail
function artImg(file, alt, onFail, eager) {
  const img = document.createElement('img');
  const thumb = thumbURL(file), full = mediaURL(file);
  img.alt = alt || '';
  img.decoding = 'async';
  if (eager) img.fetchPriority = 'high'; else img.loading = 'lazy';
  img.onerror = () => {
    if (thumb && img.src.indexOf('/braun/thumbs/') >= 0) { img.src = full; return; }
    img.remove(); onFail();
  };
  img.src = thumb || full;
  return img;
}

/* ---------- LIBRARY (one call, series collapsed, cached) ---------- */
let LIBRARY_CACHE = null, ENTRY_BY_KEY = new Map(), WALL_FILTER = 'all', EP_CACHE = {};
let LIB_SOURCE = 'none', LIB_REFRESHING = null, LIB_CHECKED_AT = 0;
const LIB_KEY = 'braun.lib.v2', EP_KEY = 'braun.ep.v2';
function cleanTitle(t) {
  t = (t || '').trim().replace(/^\d{4,}\s+/, '');
  return t.replace(/\s{2,}/g, ' ').trim() || 'Untitled';
}
function readStore(key) { try { return JSON.parse(localStorage.getItem(key)); } catch (_) { return null; } }
function writeStore(key, v) { try { localStorage.setItem(key, JSON.stringify(v)); } catch (_) {} }

// raw item: { id, title, year, cover (file), fanart (file), season, episode, subtitle }
function buildEntries(raw, full) {
  const map = new Map();
  for (const it of raw) { const k = it.title.toLowerCase(); if (!map.has(k)) map.set(k, []); map.get(k).push(it); }
  const entries = [];
  for (const [k, g] of map.entries()) {
    g.sort((a, b) => (parseInt(a.id) || 0) - (parseInt(b.id) || 0));
    const isSeries = g.length > 1;
    entries.push({
      key: k, id: g[0].id, title: g[0].title, count: g.length, isSeries,
      cover: (g.find(x => x.cover) || g[0]).cover,
      fanart: (g.find(x => x.fanart) || g[0]).fanart,
      year: g[0].year,
      recency: Math.max(...g.map(x => parseInt(x.id) || 0)),
      sub: isSeries ? (g.length + ' EPISODES') : (g[0].year || ''),
      members: g.map(x => ({ id: x.id, cover: x.cover, season: x.season || 0, episode: x.episode || 0, subtitle: x.subtitle || '' })),
      full: !!full,          // members already carry season/episode
    });
  }
  entries.sort((a, b) => (b.recency || 0) - (a.recency || 0));
  return entries;
}
function useLibrary(raw, full, source) {
  LIBRARY_CACHE = buildEntries(raw, full);
  ENTRY_BY_KEY = new Map(LIBRARY_CACHE.map(e => [e.key, e]));
  LIB_SOURCE = source;
}
function mapRaw(list) {
  return list.map(o => ({
    id: o.intid, title: cleanTitle(o.title),
    year: (o.year && o.year !== '0') ? o.year : '',
    cover: o.coverfile || null, fanart: o.fanart || null,
    season: parseInt(o.season) || 0, episode: parseInt(o.episode) || 0, subtitle: o.subtitle || '',
  }));
}
// Instant start: whatever was saved last time.
function loadLibraryFromStore() {
  const c = readStore(LIB_KEY);
  if (!c || !Array.isArray(c.raw)) return false;
  ART_BUST = c.hash || 'x';
  useLibrary(c.raw, c.full, c.full ? 'saved (fast)' : 'saved');
  const ep = readStore(EP_KEY);
  EP_CACHE = (ep && ep.hash === c.hash && ep.eps) || {};
  return true;
}
// Ask the box for its library hash; refetch only when it changed (or force).
// Resolves true when the library was replaced.
function refreshLibrary(force) {
  if (!ONLINE) return Promise.resolve(false);
  if (LIB_REFRESHING) return LIB_REFRESHING;
  LIB_REFRESHING = (async () => {
    LIB_CHECKED_AT = Date.now();
    let hash = '';
    try { hash = ((await api('state.movies', { timeout: 5000 })).match(/state\.movies=(\w+)/) || [])[1] || ''; } catch (_) {}
    const saved = readStore(LIB_KEY);
    const fresh = saved && saved.hash && saved.hash === hash && (Date.now() - (saved.at || 0)) < LIB_MAX_AGE;
    if (!force && fresh && LIBRARY_CACHE) return false;
    let raw = null, full = false;
    try {                       // one request with season/episode (chewbox-ctl.sh)
      const j = JSON.parse((await boxcmd('library', { timeout: 12000 })).trim());
      if (Array.isArray(j.items)) { raw = mapRaw(j.items); full = true; }
    } catch (_) {}
    if (!raw) {                 // stock API: titles and art only
      try {
        const j = JSON.parse((await api('get.movies?limit=500', { timeout: 12000 })).trim());
        raw = mapRaw(j.video_items || j.items || []);
      } catch (_) {}
    }
    if (!raw) return false;
    if (force) hash = hash + '.' + Date.now().toString(36);   // new art URLs too
    ART_BUST = hash || Date.now().toString(36);
    writeStore(LIB_KEY, { hash: ART_BUST, at: Date.now(), full, raw });
    EP_CACHE = {}; writeStore(EP_KEY, { hash: ART_BUST, eps: {} });
    useLibrary(raw, full, full ? 'box (fast)' : 'box');
    return true;
  })().finally(() => { LIB_REFRESHING = null; });
  return LIB_REFRESHING;
}
async function getLibraryItems() {
  if (LIBRARY_CACHE) return LIBRARY_CACHE;
  if (ONLINE) await refreshLibrary(false);
  if (!LIBRARY_CACHE) {
    if (ONLINE) useLibrary([], false, 'unavailable');      // box up but list failed: show empty, retry later
    else useLibrary(DEMO_WALL.map((d, i) => ({ id: 'd' + i, title: cleanTitle(d.title), year: d.sub || '', cover: null, fanart: null })), false, 'demo');
  }
  return LIBRARY_CACHE;
}
// After a background refresh, redraw whatever shows library data.
async function libraryChanged() {
  const keep = FOC_EL && FOC_EL.dataset ? (FOC_EL.dataset.key || FOC_EL.dataset.arg) : null;
  await loadContinue();
  if (!document.getElementById('view-recordings').hidden) {
    const inp = document.getElementById('rinput'); applyWall(inp ? inp.value : '');
  }
  if (!document.getElementById('view-settings').hidden) renderAbout();
  if (keep) {
    const i = FOCUSABLES.findIndex(el => (el.dataset.key || el.dataset.arg) === keep);
    if (i >= 0) { curIdx = i; paintFocus(); }
  }
}

/* ---------- CONTINUE WATCHING (home) ---------- */
function abstractArt(title) {
  const el = document.createElement('div'); el.className = 'art';
  const pal = [['#1d1711','#e0592c'],['#5c6b50','#d2552a'],['#201b15','#e8b34a'],
               ['#e9e3d2','#4a3528'],['#caa63f','#171310'],['#2a1d14','#c0392b']];
  let h = 0; for (const ch of (title || '')) h = (h * 31 + ch.charCodeAt(0)) >>> 0;
  const [bg, fg] = pal[h % pal.length];
  const shape = h % 3;
  el.innerHTML = '<svg viewBox="0 0 230 150" preserveAspectRatio="none"><rect width="230" height="150" fill="' + bg + '"/>' +
    (shape === 0 ? '<circle cx="115" cy="80" r="40" fill="' + fg + '"/>'
     : shape === 1 ? '<rect x="92" y="52" width="46" height="46" fill="' + fg + '"/>'
     : '<circle cx="150" cy="60" r="24" fill="none" stroke="' + fg + '" stroke-width="3"/><line x1="30" y1="104" x2="200" y2="104" stroke="' + fg + '" stroke-width="3"/>') +
    '</svg>';
  return el;
}
function cwCard(item) {
  const c = document.createElement('div'); c.className = 'card'; c.setAttribute('data-nav', '');
  if (item.isSeries) { c.dataset.action = 'episodes'; c.dataset.arg = item.key; }
  else if (item.id != null) { c.dataset.action = 'play'; c.dataset.arg = item.id; }
  const th = document.createElement('div'); th.className = 'thumb';
  const art = item.fanart;   // landscape art only; posters stay 2:3 in the wall
  if (art) th.appendChild(artImg(art, item.title, () => th.appendChild(abstractArt(item.title)), true));
  else th.appendChild(abstractArt(item.title));
  if (item.isSeries) { const bd = document.createElement('span'); bd.className = 'sbadge'; bd.textContent = item.count; th.appendChild(bd); }
  c.appendChild(th);
  const b = document.createElement('b'); b.textContent = item.title || 'Untitled'; c.appendChild(b);
  if (item.sub) { const s = document.createElement('s'); s.textContent = item.sub; c.appendChild(s); }
  return c;
}
async function loadContinue() {
  const row = document.getElementById('cw'); let items = [];
  try { items = await getLibraryItems(); } catch (_) {}
  const frag = document.createDocumentFragment();
  if (!items.length) { const d = document.createElement('div'); d.className = 'emptyrow'; d.textContent = ONLINE ? 'No recordings yet.' : ''; frag.appendChild(d); }
  else items.slice(0, RECENT_COUNT).forEach(it => frag.appendChild(cwCard(it)));
  row.replaceChildren(frag);
  rebuildFocus();
}

/* ---------- RECORDINGS WALL ---------- */
function posterCard(item, eager) {
  const card = document.createElement('div'); card.className = 'pcard';
  const p = document.createElement('div'); p.className = 'poster'; p.setAttribute('data-nav', '');
  if (item.isSeries) { p.dataset.action = 'episodes'; p.dataset.arg = item.key; }
  else if (item.id != null) { p.dataset.action = 'play'; p.dataset.arg = item.id; }
  if (item.cover) p.appendChild(artImg(item.cover, item.title, () => addPh(p, item.title), eager));
  else addPh(p, item.title);
  if (item.isSeries) { const bd = document.createElement('span'); bd.className = 'sbadge'; bd.textContent = item.count; p.appendChild(bd); }
  const b = document.createElement('b'); b.textContent = item.title || 'Untitled';
  card.appendChild(p); card.appendChild(b);
  if (item.sub) { const s = document.createElement('s'); s.textContent = item.sub; card.appendChild(s); }
  return card;
}
function addPh(p, title) { const ph = document.createElement('div'); ph.className = 'ph'; ph.textContent = title || ''; p.appendChild(ph); }

async function loadWall() {
  const wall = document.getElementById('rwall');
  if (!LIBRARY_CACHE) wall.innerHTML = '<div class="emptyrow">Loading…</div>';
  try { await getLibraryItems(); } catch (_) {}
  applyWall();
  const inp = document.getElementById('rinput'); if (inp) inp.value = '';
}
function matchFilter(it) {
  if (WALL_FILTER === 'movies') return !it.isSeries;
  if (WALL_FILTER === 'shows') return it.isSeries;
  return true;
}
function applyWall(q) {
  q = (q || '').trim().toLowerCase();
  const items = (LIBRARY_CACHE || []).filter(it => matchFilter(it) && (!q || (it.title || '').toLowerCase().includes(q)));
  drawWall(items);
}
function filterWall(q) { applyWall(q); }
function setChip(which) {
  WALL_FILTER = which;
  document.querySelectorAll('#rchips .chip').forEach(c => c.classList.toggle('on', c.dataset.arg === which));
  const inp = document.getElementById('rinput'); applyWall(inp ? inp.value : '');
}
function drawWall(items) {
  const wall = document.getElementById('rwall'), count = document.getElementById('rcount');
  const frag = document.createDocumentFragment();
  if (!items.length) { const d = document.createElement('div'); d.className = 'emptyrow'; d.textContent = 'No recordings found.'; frag.appendChild(d); }
  else items.forEach((it, i) => frag.appendChild(posterCard(it, i < 14)));   // first rows load first
  wall.replaceChildren(frag);
  if (count) count.textContent = items.length + ' TITLE' + (items.length === 1 ? '' : 'S');
  rebuildFocus();
}

/* ---------- EPISODE BROWSER ---------- */
async function openEpisodes(entry) {
  if (!entry) return;
  const over = document.getElementById('epover');
  document.getElementById('eptitle').textContent = entry.title + ' · ' + entry.count + ' EPISODES';
  const list = document.getElementById('eplist');
  const inp = document.getElementById('epinput'); if (inp) inp.value = '';
  list.innerHTML = '<div class="emptyrow">Loading episodes…</div>';
  over.hidden = false; OVERLAY_SCOPE = over; rebuildFocus(); focusFirst();
  const eps = await episodesFor(entry, (d, n) => {
    const row = list.firstChild;
    if (row && row.classList && row.classList.contains('emptyrow')) row.textContent = 'Loading episodes… ' + d + '/' + n;
  });
  if (!over.hidden) renderEpisodes(eps);
}
function sortEpisodes(eps) {
  return eps.sort((a, b) => (a.season - b.season) || (a.episode - b.episode) || ((parseInt(a.id) || 0) - (parseInt(b.id) || 0)));
}
// Fast library: the members already know season/episode. Otherwise fetch per
// episode once, keep it for this library version, and share in-flight work.
const EP_INFLIGHT = {};
function episodesFor(entry, onProgress) {
  if (entry.full) return Promise.resolve(sortEpisodes(entry.members.map(m => ({ id: m.id, season: m.season, episode: m.episode, subtitle: m.subtitle }))));
  if (EP_CACHE[entry.key]) return Promise.resolve(EP_CACHE[entry.key]);
  if (EP_INFLIGHT[entry.key]) return EP_INFLIGHT[entry.key];
  EP_INFLIGHT[entry.key] = fetchEpisodes(entry, onProgress).then(eps => {
    if (ONLINE) { EP_CACHE[entry.key] = eps; writeStore(EP_KEY, { hash: ART_BUST, eps: EP_CACHE }); }
    return eps;
  }).finally(() => { delete EP_INFLIGHT[entry.key]; });
  return EP_INFLIGHT[entry.key];
}
// Highlighting a show for a moment starts loading its episodes.
let PREFETCH_TIMER = null;
function maybePrefetch(el) {
  clearTimeout(PREFETCH_TIMER);
  if (!el || el.dataset.action !== 'episodes' || !ONLINE) return;
  const entry = ENTRY_BY_KEY.get(el.dataset.arg);
  if (!entry || entry.full || EP_CACHE[entry.key]) return;
  PREFETCH_TIMER = setTimeout(() => { episodesFor(entry); }, 450);
}
async function fetchEpisodes(entry, onProgress) {
  if (!ONLINE) return entry.members.map((m, i) => ({ id: m.id, season: 1, episode: i + 1, subtitle: '' }));
  let done = 0;
  const eps = await mapPool(entry.members, async (m) => {
    let r = { id: m.id, season: 0, episode: 0, subtitle: '' };
    try {
      const j = JSON.parse((await api('get.movies?' + m.id)).trim());
      const o = (j.video_items && j.video_items[0]) || j;
      r = { id: m.id, season: parseInt(o.season) || 0, episode: parseInt(o.episode) || 0, subtitle: o.subtitle || '' };
    } catch (_) {}
    if (onProgress) onProgress(++done, entry.members.length);
    return r;
  }, 6);
  return sortEpisodes(eps);
}
function epSE(ep) { return (ep.season || ep.episode) ? 'S' + String(ep.season).padStart(2, '0') + 'E' + String(ep.episode).padStart(2, '0') : '•'; }
function renderEpisodes(eps) {
  const list = document.getElementById('eplist');
  if (!eps.length) { list.innerHTML = '<div class="emptyrow">No episodes found.</div>'; rebuildFocus(); return; }
  const frag = document.createDocumentFragment();
  eps.forEach(ep => {
    const row = document.createElement('button'); row.className = 'eprow'; row.setAttribute('data-nav', '');
    row.dataset.action = 'play'; row.dataset.arg = ep.id;
    row.dataset.search = (epSE(ep) + ' ' + (ep.subtitle || '')).toLowerCase();
    const se = document.createElement('span'); se.className = 'epse'; se.textContent = epSE(ep);
    const nm = document.createElement('span'); nm.className = 'epname'; nm.textContent = ep.subtitle || '(untitled)';
    const pl = document.createElement('span'); pl.className = 'epplay'; pl.textContent = '▶';
    row.appendChild(se); row.appendChild(nm); row.appendChild(pl); frag.appendChild(row);
  });
  list.replaceChildren(frag);
  rebuildFocus(); focusFirst();
}
function filterEpisodes(q) {
  q = (q || '').trim().toLowerCase();
  document.querySelectorAll('#eplist .eprow').forEach(r => { r.style.display = (!q || (r.dataset.search || '').includes(q)) ? '' : 'none'; });
  rebuildFocus();
}
function closeEpisodes() { document.getElementById('epover').hidden = true; OVERLAY_SCOPE = null; rebuildFocus(); paintFocus(); }

/* ---------- ACTIONS ---------- */
async function doAction(el) {
  const act = el.dataset.action, arg = el.dataset.arg, view = el.dataset.view;

  // arrange mode intercepts taps on app tiles
  if (ARRANGE && el.classList.contains('tile') && el.dataset.key) { grabOrDrop(el.dataset.key); return; }

  if (view) { switchView(view); return; }

  switch (act) {
    case 'togglemenu': toggleMenu(); break;
    case 'arrange': toggleArrange(); break;
    case 'launch':
      overlay('Launching ' + labelFor(arg) + '…');
      try { await api('play.app:' + arg); } catch (_) {}
      setTimeout(hideOverlay, 4000); break;
    case 'jump':
      overlay('Opening…');
      try { await api('jump.' + arg); } catch (_) {}
      setTimeout(hideOverlay, 2500); break;
    case 'play':
      if (OVERLAY_SCOPE) closeEpisodes();
      overlay('Starting playback…');
      try { await api('play.movies:' + arg); } catch (_) {}
      setTimeout(hideOverlay, 4000); break;
    case 'episodes': openEpisodes(ENTRY_BY_KEY.get(arg)); break;
    case 'epclose': closeEpisodes(); break;
    case 'focusep': { const ep = document.getElementById('epinput'); if (ep) ep.focus(); break; }
    case 'add': overlay('App picker — coming in Settings'); setTimeout(hideOverlay, 1400); break;
    case 'focussearch': { const inp = document.getElementById('rinput'); if (inp) inp.focus(); break; }
    case 'chip': setChip(arg); break;
    case 'setting': toggleSetting(arg); break;
    case 'libreload': {
      toast('Refreshing library…');
      const changed = await refreshLibrary(true);
      if (changed) await libraryChanged();
      toast(changed ? 'Library refreshed' : 'Could not reach Chew Box');
      break;
    }
    case 'thumbs': {
      if (!ONLINE) { toast('Chew Box is offline'); break; }
      let kv = {};
      try { kv = parseKV(await boxcmd('thumbs')); } catch (_) {}
      applyStatus(kv); paintSettings();
      toast(kv.thumbs_build ? 'Building thumbnails in the background' : 'Settings helper not installed yet');
      break;
    }
  }
}

/* ---------- SETTINGS ---------- */
const LABEL = { upscale: 'Upscaler', perf: 'Performance mode' };
let SETTINGS = { upscale: '?', perf: '?', thumbs: '0', version: '' }, BOX_VERSION = '';
function isLite() { return document.body.classList.contains('lite'); }
function setLite(on) {
  document.body.classList.toggle('lite', on);
  try { localStorage.setItem('braun.lite', on ? '1' : '0'); } catch (_) {}
}
function applyStatus(kv) {
  ['upscale', 'perf', 'thumbs', 'version'].forEach(k => { if (kv[k] !== undefined) SETTINGS[k] = kv[k]; });
  if (kv.thumbs !== undefined) {
    THUMBS_OK = (parseInt(kv.thumbs) || 0) > 0;
    try { localStorage.setItem('braun.thumbs', THUMBS_OK ? '1' : '0'); } catch (_) {}
  }
}
function paintSwitch(name, state) {
  const sw = document.getElementById('sw-' + name); if (!sw) return;
  sw.className = 'sw ' + state;
  sw.textContent = { on: 'On', off: 'Off', busy: '…', na: 'N/A' }[state] || '—';
}
function paintSettings() {
  const st = v => v === 'on' ? 'on' : v === 'off' ? 'off' : v === 'n/a' ? 'na' : 'unknown';
  paintSwitch('upscale', st(SETTINGS.upscale));
  paintSwitch('perf', st(SETTINGS.perf));
  paintSwitch('lite', isLite() ? 'on' : 'off');
  renderAbout();
}
async function loadSettings() {
  paintSettings();
  if (!ONLINE) return;
  try { applyStatus(parseKV(await boxcmd('status'))); } catch (_) {}
  paintSettings();
}
async function toggleSetting(name) {
  if (name === 'lite') { setLite(!isLite()); paintSettings(); toast(isLite() ? 'Reduce motion on' : 'Reduce motion off'); return; }
  if (!ONLINE) { toast('Chew Box is offline'); return; }
  const cur = SETTINGS[name];
  if (cur === 'n/a') { toast(name === 'perf' ? 'This box has no CPU speed control' : 'Not available on this box'); return; }
  if (cur !== 'on' && cur !== 'off') { toast('Settings helper not installed yet'); return; }
  const want = cur === 'on' ? 'off' : 'on';
  paintSwitch(name, 'busy');
  let kv = {};
  try { kv = parseKV(await boxcmd(name + (want === 'on' ? 'On' : 'Off'))); } catch (_) {}
  applyStatus(kv); paintSettings();
  if (kv.perf_error) toast('Performance mode needs permission on the box');
  else if (SETTINGS[name] === want) toast(LABEL[name] + (want === 'on' ? ' on' : ' off') + (name === 'upscale' ? ' · applies to the next video you start' : ''));
  else toast('Could not change ' + LABEL[name]);
}
function renderAbout() {
  const el = document.getElementById('sabout'); if (!el) return;
  const rows = [
    ['Chew Box UI', UI_VERSION],
    ['Box', ONLINE ? ('online' + (BOX_VERSION ? ' · API ' + BOX_VERSION : '')) : 'offline (preview)'],
    ['Settings helper', SETTINGS.version || 'not installed'],
    ['Library', (LIBRARY_CACHE ? LIBRARY_CACHE.length : 0) + ' titles · ' + LIB_SOURCE],
    ['Poster thumbnails', (parseInt(SETTINGS.thumbs) || 0) + ' ready'],
  ];
  el.replaceChildren(...rows.map(([k, v]) => {
    const d = document.createElement('div'), b = document.createElement('b'), sp = document.createElement('span');
    b.textContent = k; sp.textContent = v; d.append(b, sp); return d;
  }));
}
let TOAST_TIMER = null;
function toast(msg) {
  const t = document.getElementById('toast'); if (!t) return;
  t.textContent = msg; t.hidden = false;
  clearTimeout(TOAST_TIMER); TOAST_TIMER = setTimeout(() => { t.hidden = true; }, 2600);
}
function labelFor(appName) { const a = APPS.find(x => x.app === appName); return a ? a.label : appName; }

/* ---------- VIEWS ---------- */
function switchView(view) {
  if (ARRANGE) toggleArrange(false);
  document.querySelectorAll('.view').forEach(v => v.hidden = true);
  const el = document.getElementById('view-' + view); if (el) el.hidden = false;
  document.querySelectorAll('.mi').forEach(n => n.classList.toggle('on', n.dataset.view === view));
  if (view === 'recordings') loadWall();
  if (view === 'settings') loadSettings();
  // land on the view's first item, not the sidebar's ☰ button
  rebuildFocus();
  const i = el ? FOCUSABLES.findIndex(f => el.contains(f)) : -1;
  curIdx = i >= 0 ? i : 0;
  paintFocus();
}

/* ---------- OVERLAY ---------- */
function overlay(msg) { document.getElementById('ltext').textContent = msg; document.getElementById('launch').hidden = false; }
function hideOverlay() { document.getElementById('launch').hidden = true; }

/* ============================================================
   REMOTE / KEYBOARD SPATIAL NAVIGATION
   ============================================================ */
let FOCUSABLES = [], curIdx = 0, OVERLAY_SCOPE = null;
// Held arrow keys auto-repeat faster than the screen redraws; handle at most
// one repeat per frame so the highlight never lags behind the remote.
let NAV_PENDING = null;
function navKey(dir, repeat) {
  if (!repeat) { move(dir); return; }
  if (NAV_PENDING) return;
  NAV_PENDING = dir;
  requestAnimationFrame(() => { const d = NAV_PENDING; NAV_PENDING = null; move(d); });
}
function rebuildFocus() {
  const root = OVERLAY_SCOPE || document;
  FOCUSABLES = [...root.querySelectorAll('[data-nav]')].filter(el => el.offsetParent !== null);
  if (curIdx >= FOCUSABLES.length) curIdx = 0;
}
// Only the previous and the new element change, so a 500-poster wall costs
// the same per keypress as the home screen.
let FOC_EL = null;
function paintFocus() {
  const el = FOCUSABLES[curIdx] || null;
  if (FOC_EL && FOC_EL !== el) FOC_EL.classList.remove('foc');
  if (el) { el.classList.add('foc'); el.scrollIntoView({ block: 'nearest', inline: 'nearest' }); }
  FOC_EL = el;
  maybePrefetch(el);
}
function focusFirst() { curIdx = 0; rebuildFocus(); paintFocus(); }
function center(el) { const r = el.getBoundingClientRect(); return { x: r.left + r.width / 2, y: r.top + r.height / 2 }; }
function move(dir) {
  if (!FOCUSABLES.length) rebuildFocus();
  const from = FOCUSABLES[curIdx];
  if (!from) { curIdx = 0; paintFocus(); return; }
  const c0 = center(from); let best = -1, bestScore = Infinity;
  FOCUSABLES.forEach((el, i) => {
    if (i === curIdx) return;
    const c = center(el); const dx = c.x - c0.x, dy = c.y - c0.y;
    let primary, secondary, ok;
    if (dir === 'left') { ok = dx < -4; primary = -dx; secondary = Math.abs(dy); }
    if (dir === 'right') { ok = dx > 4; primary = dx; secondary = Math.abs(dy); }
    if (dir === 'up') { ok = dy < -4; primary = -dy; secondary = Math.abs(dx); }
    if (dir === 'down') { ok = dy > 4; primary = dy; secondary = Math.abs(dx); }
    if (!ok) return;
    const score = primary + secondary * 2;
    if (score < bestScore) { bestScore = score; best = i; }
  });
  if (best >= 0) { curIdx = best; paintFocus(); }
}
function activate() { const el = FOCUSABLES[curIdx]; if (el) doAction(el); }

document.addEventListener('keydown', (e) => {
  // The box turns remote buttons into Chrome shortcuts (Play = ctrl+p, Record =
  // ctrl+r, Guide = ctrl+g ...). On this page they would print, reload, etc.
  if ((e.ctrlKey || e.metaKey) && !['c','v','x','z'].includes(e.key.toLowerCase())) {
    e.preventDefault(); return;
  }
  if (document.activeElement && document.activeElement.tagName === 'INPUT') {
    if (e.key === 'Escape') { document.activeElement.blur(); e.preventDefault(); }
    return;
  }
  // while an app is grabbed, arrows reorder instead of moving focus
  if (ARRANGE && GRAB && ['ArrowLeft','ArrowRight','ArrowUp','ArrowDown'].includes(e.key)) {
    moveGrabbed({ ArrowLeft:'left', ArrowRight:'right', ArrowUp:'up', ArrowDown:'down' }[e.key]);
    e.preventDefault(); return;
  }
  switch (e.key) {
    case 'ArrowLeft':  navKey('left', e.repeat);  e.preventDefault(); break;
    case 'ArrowRight': navKey('right', e.repeat); e.preventDefault(); break;
    case 'ArrowUp':    navKey('up', e.repeat);    e.preventDefault(); break;
    case 'ArrowDown':  navKey('down', e.repeat);  e.preventDefault(); break;
    case 'Enter': case ' ': activate(); e.preventDefault(); break;
    case 'm': case 'M': {   // remote Menu key: jump to the sidebar
      const el = document.querySelector('.mi.on') || document.querySelector('.mi');
      const i = FOCUSABLES.indexOf(el); if (i >= 0) { curIdx = i; paintFocus(); }
      e.preventDefault(); break;
    }
    case 'Escape': case 'Backspace':
      if (ARRANGE) { toggleArrange(false); }
      else if (!document.getElementById('epover').hidden) { closeEpisodes(); }
      else if (!document.getElementById('launch').hidden) { hideOverlay(); }
      else { switchView('home'); }
      e.preventDefault(); break;
  }
});
document.addEventListener('click', (e) => {
  const el = e.target.closest('[data-nav]'); if (!el) return;
  const i = FOCUSABLES.indexOf(el); if (i >= 0) { curIdx = i; paintFocus(); }
  doAction(el);
});
document.addEventListener('mousemove', (e) => {
  const el = e.target.closest('[data-nav]'); if (!el) return;
  const i = FOCUSABLES.indexOf(el); if (i >= 0 && i !== curIdx) { curIdx = i; paintFocus(); }
});

/* ---------- DEMO DATA (preview when box offline) ---------- */
const DEMO_WALL = [
  { id:null, title:'Love Hard', sub:'2021' }, { id:null, title:'The Bear', sub:'2023' },
  { id:null, title:'Shrinking', sub:'2024' }, { id:null, title:'The Penguin', sub:'2024' },
  { id:null, title:'Fallout', sub:'2024' }, { id:null, title:'Only Murders', sub:'2024' },
  { id:null, title:'Slow Horses', sub:'2024' }, { id:null, title:'Dune: Part Two', sub:'2024' },
  { id:null, title:'Shōgun', sub:'2024' }, { id:null, title:'Severance', sub:'2025' },
  { id:null, title:'The Last of Us', sub:'2025' }, { id:null, title:'Andor', sub:'2025' },
  { id:null, title:'Oppenheimer', sub:'2023' }, { id:null, title:'Succession', sub:'2023' },
  { id:null, title:'Severance', sub:'2025' }, { id:null, title:'Severance', sub:'2025' },
  { id:null, title:'Andor', sub:'2025' },
];

/* ---------- BOOT ---------- */
// Paint from what was saved last time first, then talk to the box.
async function boot() {
  document.getElementById('room').textContent = ROOM;
  try {
    if (localStorage.getItem('braun.collapsed') === '1') document.body.classList.add('collapsed');
    if (localStorage.getItem('braun.lite') === '1') document.body.classList.add('lite');
  } catch (_) {}
  tickClock(); setInterval(tickClock, 15000);
  renderApps();

  const rinput = document.getElementById('rinput');
  if (rinput) {
    const runFilter = debounce(() => filterWall(rinput.value), 120);
    rinput.addEventListener('input', runFilter);
    rinput.addEventListener('keydown', (e) => { if (e.key === 'Enter') rinput.blur(); });
  }
  const epinput = document.getElementById('epinput');
  if (epinput) {
    epinput.addEventListener('input', () => filterEpisodes(epinput.value));
    epinput.addEventListener('keydown', (e) => { if (e.key === 'Enter') epinput.blur(); });
  }

  const hadSaved = loadLibraryFromStore();
  if (hadSaved) await loadContinue();
  rebuildFocus();
  const first = orderedApps()[0];
  if (first) focusAppKey(first.key); else focusFirst();

  try {
    const v = await api('sys.svrversion', { timeout: 2500 });
    BOX_VERSION = (v || '').trim().slice(0, 24);
    setConn(!!v && !/error|invalid/i.test(v));
  } catch (_) { setConn(false); }

  if (ONLINE) {
    boxcmd('status', { timeout: 8000 }).then(t => applyStatus(parseKV(t))).catch(() => {});
    const changed = await refreshLibrary(false);
    if (changed || !hadSaved) await libraryChanged();
  } else if (!hadSaved) {
    await libraryChanged();
  }

  // Coming back to the home screen re-checks the library (one cheap hash call).
  const recheck = () => {
    if (!ONLINE || Date.now() - LIB_CHECKED_AT < 10000) return;
    refreshLibrary(false).then(c => { if (c) libraryChanged(); });
  };
  document.addEventListener('visibilitychange', () => { if (!document.hidden) recheck(); });
  window.addEventListener('focus', recheck);
}
boot();
