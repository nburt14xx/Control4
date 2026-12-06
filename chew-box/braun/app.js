/* ============================================================
   Chew Box · Braun UI  —  sunset / sidebar home
   Talks to the Modulus HTTP API on :6555 (same origin when served
   from /.t/htsrv). Falls back to demo data when the box is offline.
   ============================================================ */
'use strict';

/* ---------- CONFIG ---------- */
const UI_VERSION = '1.5.0';
const ROOM = 'LIVING ROOM';
const RECENT_COUNT = 10;        // cards in Continue Watching
const API_BASE = '';            // '' = same origin. Remote dev: 'http://192.168.1.72:6555'
const LIB_MAX_AGE = 12 * 3600 * 1000;   // refetch the library at least this often

// The settings helper on the box (chew-box/scripts/chewbox-ctl.sh). The box's
// server runs plain commands through a shell, so the UI only ever sends one
// of these exact strings.
const CTL = '/home/mythtv/chewbox/bin/chewbox-ctl.sh';
const BOX_CMDS = {
  status: CTL + ' status',
  upscaleOn: CTL + ' upscale on', upscaleOff: CTL + ' upscale off',
  perfOn: CTL + ' perf on', perfOff: CTL + ' perf off',
  cbplayerOn: CTL + ' player on', cbplayerOff: CTL + ' player off',   // the Chew Box player (mpv) / the box's
  thumbs: CTL + ' thumbs',
  library: CTL + ' library',
  startover: CTL + ' startover',     // + numeric library id
  playone: CTL + ' play',            // + numeric library id (plays it alone: no auto next episode)
  open: CTL + ' open',               // + numeric library id (plays it; a show's next episodes follow)
  rec: CTL + ' rec',                 // stream recordings running now (recording=<App>:<n>,...)
  front: CTL + ' front',             // bring this screen back in front of the MythTV menu
};

// Streaming apps. `app` = a word found in the launcher's file name on the box
// (modulus-Disney+.sh -> 'Disney'); letters and digits only (api://play.app:<app>).
// `bg` + `logo` render the brand tile. Order is user-editable (Arrange).
const APPS = [
  { key:'netflix',   label:'Netflix',     app:'Netflix',      bg:'#E50914',
    logo:'<svg viewBox="0 0 120 34"><text x="2" y="28" font-family="Arial" font-weight="800" font-size="26" letter-spacing="-1" fill="#fff">NETFLIX</text></svg>' },
  { key:'hulu',      label:'Hulu',        app:'Hulu',         bg:'#1CE783',
    logo:'<svg viewBox="0 0 120 40"><text x="2" y="33" font-family="Arial" font-weight="900" font-size="38" letter-spacing="-1.5" fill="#0b2e1c">hulu</text></svg>' },
  { key:'paramount', label:'Paramount+',  app:'Paramount',    bg:'#0064FF',
    logo:'<svg viewBox="0 0 150 46"><path d="M18 8l9 15H9z" fill="#fff"/><text x="0" y="42" font-family="Arial" font-weight="700" font-size="20" fill="#fff">Paramount+</text></svg>' },
  { key:'appletv',   label:'Apple TV+',   app:'AppleTV',      bg:'#0b0b0d',
    logo:'<svg viewBox="0 0 120 46"><path d="M20 14c1.4 0 2.9-.9 4.4-.9 1.9.1 3.3.8 4.3 2-3.8 2.3-3.2 7.6.7 9.1-.7 2-1.7 3.9-3.2 5.2-.9.8-1.9 1.6-3.1 1.6-1.2 0-1.7-.7-3.1-.7s-2 .7-3.1.7c-1.2 0-2.2-.9-3.1-1.8-2.5-2.7-3.5-7.3-1.5-10.5.9-1.4 2.5-2.3 4.1-2.3 1.3 0 2.5.9 3.1.9zm2.6-2c.7-.9 1.2-2.1 1.1-3.3-1.1.1-2.3.7-3 1.6-.6.7-1.2 1.9-1.1 3.1 1.1.1 2.3-.5 3-1.4z" fill="#fff"/><text x="36" y="30" font-family="Arial" font-weight="700" font-size="24" fill="#fff">tv+</text></svg>' },
  { key:'max',       label:'HBO Max',     app:'Max',          bg:'#0a1aff',
    logo:'<svg viewBox="0 0 110 44"><text x="2" y="36" font-family="Arial" font-weight="900" font-size="42" letter-spacing="-2.5" fill="#fff">max</text></svg>' },
  { key:'prime',     label:'Prime Video', app:'Amazon',       bg:'#0f171e',
    logo:'<svg viewBox="0 0 150 46"><text x="2" y="28" font-family="Arial" font-weight="700" font-size="22" fill="#1399ff">prime</text><text x="66" y="28" font-family="Arial" font-weight="300" font-size="22" fill="#eaf4ff">video</text><path d="M4 35 Q40 46 84 36" stroke="#36c6ff" stroke-width="3.5" fill="none" stroke-linecap="round"/></svg>' },
  { key:'disney',    label:'Disney+',     app:'Disney',       bg:'#0c1a55',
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
// The box builds every get.movies answer in one shared file, so two at once
// can hand one caller the other's list: these go one at a time.
let GM_CHAIN = Promise.resolve();
function getMovies(query, opts) {
  const p = GM_CHAIN.then(() => api('get.movies' + query, opts));
  GM_CHAIN = p.catch(() => {});
  return p;
}
function boxcmd(name, { timeout = 15000, arg } = {}) {
  let c = BOX_CMDS[name];
  if (!c) return Promise.reject(new Error('unknown box command ' + name));
  if (arg !== undefined) {
    if (!/^\d{1,9}$/.test(String(arg))) return Promise.reject(new Error('bad argument'));
    c += ' ' + arg;
  }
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
let LIB_EXPECT_CHANGE = false;           // something was just played: its resume point will move
let LIB_PULLED_AT = 0;                   // last time the full list (with resume points) was fetched
const RESUME_MAX_AGE = 60 * 1000;        // resume points change whenever something is watched
const LIB_KEY = 'braun.lib.v4', EP_KEY = 'braun.ep.v4';
function cleanTitle(t) {
  t = (t || '').trim().replace(/^\d{4,}\s+/, '');
  return t.replace(/\s{2,}/g, ' ').trim() || 'Untitled';
}
function readStore(key) { try { return JSON.parse(localStorage.getItem(key)); } catch (_) { return null; } }
function writeStore(key, v) { try { localStorage.setItem(key, JSON.stringify(v)); } catch (_) {} }

// raw item: { id, title, year, cover (file), fanart (file), season, episode, subtitle,
//             resume, length, hash, category, contenttype }
// With the helper's list (full) a title is a show only when its items are
// episodes (season/episode set, or TV content): two films with the same name
// (a remake) stay two films. The box's own list has no season/episode, so
// there every title with more than one item is taken for a show.
function isEpisode(it) { return it.season > 0 || it.episode > 0 || it.contenttype === 'TELEVISION'; }
function buildEntries(raw, full) {
  const map = new Map();
  for (const it of raw) { const k = it.title.toLowerCase(); if (!map.has(k)) map.set(k, []); map.get(k).push(it); }
  const entries = [];
  const add = (key, g, isSeries) => {
    g.sort((a, b) => (parseInt(a.id) || 0) - (parseInt(b.id) || 0));
    const e = {
      key, id: g[0].id, title: g[0].title, count: g.length, isSeries,
      cover: (g.find(x => x.cover) || g[0]).cover,
      fanart: (g.find(x => x.fanart) || g[0]).fanart,
      year: g[0].year,
      recency: Math.max(...g.map(x => parseInt(x.id) || 0)),
      sub: isSeries ? (g.length + (g.length === 1 ? ' EPISODE' : ' EPISODES')) : (g[0].year || ''),
      members: g.map(x => ({ id: x.id, cover: x.cover, season: x.season || 0, episode: x.episode || 0,
                             subtitle: x.subtitle || '', resume: x.resume || 0, length: x.length || 0, hash: x.hash || '' })),
      full: !!full,          // members already carry season/episode
    };
    e.resume = isSeries ? 0 : (g[0].resume || 0);
    e.length = isSeries ? 0 : (g[0].length || 0);
    // series: the furthest episode that has a saved position is "continue"
    e.next = isSeries ? sortEpisodes(e.members.filter(m => m.resume > 30).slice()).pop() || null : null;
    entries.push(e);
  };
  for (const [k, g] of map.entries()) {
    if (!full) { add(k, g, g.length > 1); continue; }
    const eps = g.filter(isEpisode), films = g.filter(x => !isEpisode(x));
    if (eps.length) add(k, eps, true);
    if (films.length === 1 && !eps.length) add(k, films, false);
    else films.forEach(f => add(k + '|' + f.id, [f], false));
  }
  entries.sort((a, b) => (b.recency || 0) - (a.recency || 0));
  return entries;
}
function useLibrary(raw, full, source) {
  LIBRARY_CACHE = buildEntries(raw, full);
  ENTRY_BY_KEY = new Map(LIBRARY_CACHE.map(e => [e.key, e]));
  LIB_SOURCE = source;
  reconcilePlaylists();
}
function mapRaw(list) {
  return list.map(o => ({
    id: o.intid, title: cleanTitle(o.title),
    year: (o.year && o.year !== '0') ? o.year : '',
    cover: o.coverfile || null, fanart: o.fanart || null,
    season: parseInt(o.season) || 0, episode: parseInt(o.episode) || 0, subtitle: o.subtitle || '',
    resume: parseInt(o.resume) || 0, length: parseInt(o.length) || 0,
    hash: o.hash || '', category: parseInt(o.category) || 0, contenttype: o.contenttype || '',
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
    const sameLib = !!(saved && saved.hash && saved.hash === hash && (Date.now() - (saved.at || 0)) < LIB_MAX_AGE);
    // Same titles as last time: only the resume points can have moved, and
    // those are worth one request a minute at most.
    if (!force && sameLib && LIBRARY_CACHE && (!saved.full || Date.now() - LIB_PULLED_AT < RESUME_MAX_AGE)) return false;
    let raw = null, full = false;
    try {                       // one request with season/episode (chewbox-ctl.sh)
      const j = JSON.parse((await boxcmd('library', { timeout: 12000 })).trim());
      if (Array.isArray(j.items)) { raw = mapRaw(j.items); full = true; }
    } catch (_) {}
    if (!raw) {                 // stock API: titles and art only
      try {
        const j = JSON.parse((await getMovies('?limit=500', { timeout: 12000 })).trim());
        raw = mapRaw(j.video_items || j.items || []);
      } catch (_) {}
    }
    if (!raw) return false;
    if (!force && sameLib && LIBRARY_CACHE) {      // titles unchanged: keep art URLs and episode lists
      if (!full && saved.full) return false;       // helper hiccup: keep the better list, try again next time
      const same = JSON.stringify(raw) === JSON.stringify(saved.raw);
      // Right after something was played the box may not have saved the new
      // position yet: an unchanged answer then doesn't count, so the next look retries.
      if (!same || !LIB_EXPECT_CHANGE) { LIB_PULLED_AT = Date.now(); LIB_EXPECT_CHANGE = false; }
      if (same) return false;
      writeStore(LIB_KEY, { hash: saved.hash, at: saved.at, full, raw });
      useLibrary(raw, full, full ? 'box (fast)' : 'box');
      return true;
    }
    LIB_PULLED_AT = Date.now(); LIB_EXPECT_CHANGE = false;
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
  c.dataset.action = 'resume'; c.dataset.arg = item.key;
  const th = document.createElement('div'); th.className = 'thumb';
  const art = item.fanart;   // landscape art only; posters stay 2:3 in the wall
  if (art) th.appendChild(artImg(art, item.title, () => th.appendChild(abstractArt(item.title)), true));
  else th.appendChild(abstractArt(item.title));
  if (item.isSeries) { const bd = document.createElement('span'); bd.className = 'sbadge'; bd.textContent = item.count; th.appendChild(bd); }
  const pr = item.isSeries ? (item.next && progressEl(item.next.resume, item.next.length)) : progressEl(item.resume, item.length);
  if (pr) th.appendChild(pr);
  c.appendChild(th);
  const b = document.createElement('b'); b.textContent = item.title || 'Untitled'; c.appendChild(b);
  const subText = item.isSeries && item.next ? epSE(item.next) + (leftText(item.next.resume, item.next.length) ? ' · ' + leftText(item.next.resume, item.next.length) : '')
                : (!item.isSeries && leftText(item.resume, item.length)) || item.sub;
  if (subText) { const s = document.createElement('s'); s.textContent = subText; c.appendChild(s); }
  return c;
}
async function loadContinue() {
  const row = document.getElementById('cw'); let items = [];
  try { items = await getLibraryItems(); } catch (_) {}
  const frag = document.createDocumentFragment();
  if (!items.length) { const d = document.createElement('div'); d.className = 'emptyrow'; d.textContent = ONLINE ? 'No recordings yet.' : ''; frag.appendChild(d); }
  else {
    const started = items.filter(it => it.resume > 30 || it.next);
    const rest = items.filter(it => !(it.resume > 30 || it.next));
    started.concat(rest).slice(0, RECENT_COUNT).forEach(it => frag.appendChild(cwCard(it)));
  }
  row.replaceChildren(frag);
  rebuildFocus();
}

/* ---------- RECORDINGS WALL ---------- */
function posterCard(item, eager) {
  const card = document.createElement('div'); card.className = 'pcard';
  const p = document.createElement('div'); p.className = 'poster'; p.setAttribute('data-nav', '');
  p.dataset.action = 'details'; p.dataset.arg = item.key;
  if (item.cover) p.appendChild(artImg(item.cover, item.title, () => addPh(p, item.title), eager));
  else addPh(p, item.title);
  if (item.isSeries) { const bd = document.createElement('span'); bd.className = 'sbadge'; bd.textContent = item.count; p.appendChild(bd); }
  const pr = item.isSeries ? null : progressEl(item.resume, item.length); if (pr) p.appendChild(pr);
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
  if (WALL_FILTER === 'playlists') { drawPlaylists(q); return; }
  const items = (LIBRARY_CACHE || []).filter(it => matchFilter(it) && (!q || (it.title || '').toLowerCase().includes(q)));
  drawWall(items);
}
function drawPlaylists(q) {
  const wall = document.getElementById('rwall'), count = document.getElementById('rcount');
  const pls = PLAYLISTS.filter(p => !q || p.name.toLowerCase().includes(q));
  const frag = document.createDocumentFragment();
  pls.forEach((pl, i) => frag.appendChild(playlistCard(pl, i < 14)));
  frag.appendChild(newPlaylistCard());
  wall.replaceChildren(frag);
  if (count) count.textContent = pls.length + ' PLAYLIST' + (pls.length === 1 ? '' : 'S');
  rebuildFocus();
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
  document.getElementById('eptitle').textContent = entry.title + ' · ' + entry.count + (entry.count === 1 ? ' EPISODE' : ' EPISODES');
  const list = document.getElementById('eplist');
  const inp = document.getElementById('epinput'); if (inp) inp.value = '';
  list.innerHTML = '<div class="emptyrow">Loading episodes…</div>';
  openOverlay('epover');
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
  if (entry.full) return Promise.resolve(sortEpisodes(entry.members.map(m => ({ id: m.id, season: m.season, episode: m.episode, subtitle: m.subtitle, resume: m.resume, length: m.length, hash: m.hash }))));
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
  if (!el || !['episodes', 'details'].includes(el.dataset.action) || !ONLINE) return;
  const entry = ENTRY_BY_KEY.get(el.dataset.arg);
  if (!entry || !entry.isSeries || entry.full || EP_CACHE[entry.key]) return;
  PREFETCH_TIMER = setTimeout(() => { episodesFor(entry); }, 450);
}
async function fetchEpisodes(entry, onProgress) {
  if (!ONLINE) return entry.members.map((m, i) => ({ id: m.id, season: 1, episode: i + 1, subtitle: '' }));
  let done = 0;
  // one at a time (getMovies), and only an answer about this very item counts
  const eps = await mapPool(entry.members, async (m) => {
    let r = { id: m.id, season: 0, episode: 0, subtitle: '' };
    for (let attempt = 0; attempt < 2; attempt++) {
      try {
        const j = JSON.parse((await getMovies('?' + m.id)).trim());
        const o = (j.video_items || [j]).find(x => x && String(x.intid) === String(m.id));
        if (o) { r = { id: m.id, season: parseInt(o.season) || 0, episode: parseInt(o.episode) || 0, subtitle: o.subtitle || '' }; break; }
      } catch (_) {}
    }
    if (onProgress) onProgress(++done, entry.members.length);
    return r;
  }, 1);
  return sortEpisodes(eps);
}
function epSE(ep) { return (ep.season || ep.episode) ? 'S' + String(ep.season).padStart(2, '0') + 'E' + String(ep.episode).padStart(2, '0') : '•'; }
function renderEpisodes(eps) {
  const list = document.getElementById('eplist');
  if (!eps.length) { list.innerHTML = '<div class="emptyrow">No episodes found.</div>'; rebuildFocus(); return; }
  const frag = document.createDocumentFragment();
  eps.forEach(ep => {
    const line = document.createElement('div'); line.className = 'epline';
    line.dataset.search = (epSE(ep) + ' ' + (ep.subtitle || '')).toLowerCase();
    const row = mkBtn('eprow', '', 'play', ep.id);
    const se = document.createElement('span'); se.className = 'epse'; se.textContent = epSE(ep);
    const nm = document.createElement('span'); nm.className = 'epname'; nm.textContent = ep.subtitle || '(untitled)';
    const lt = ep.resume > 30 ? (leftText(ep.resume, ep.length) || 'from ' + fmtTime(ep.resume)) : '';
    const pl = document.createElement('span'); pl.className = 'epplay'; pl.textContent = lt ? '▶ ' + lt : '▶';
    row.append(se, nm, pl);
    line.appendChild(row);
    if (ep.resume > 30) line.appendChild(mkBtn('epact', '↺', 'startover', ep.id));
    line.appendChild(mkBtn('epact', '+', 'addpl', 'item:' + ep.id));
    frag.appendChild(line);
  });
  list.replaceChildren(frag);
  rebuildFocus(); focusFirst();
}
function filterEpisodes(q) {
  q = (q || '').trim().toLowerCase();
  document.querySelectorAll('#eplist .epline').forEach(r => { r.style.display = (!q || (r.dataset.search || '').includes(q)) ? '' : 'none'; });
  rebuildFocus();
}
function closeEpisodes() { if (topOverlayId() === 'epover') closeOverlay(); }

/* ---------- TIME / PROGRESS ---------- */
function fmtTime(secs) {
  secs = Math.max(0, Math.floor(secs)); const h = Math.floor(secs / 3600), m = Math.floor(secs / 60) % 60, s2 = secs % 60;
  return (h ? h + ':' + String(m).padStart(2, '0') : m) + ':' + String(s2).padStart(2, '0');
}
function leftText(resume, lengthMin) {
  if (!lengthMin || !resume) return '';
  const left = Math.round(lengthMin - resume / 60);
  return left > 0 ? left + ' min left' : '';
}
function progressEl(resume, lengthMin) {
  if (!resume || !lengthMin) return null;
  const pct = Math.min(100, Math.max(3, (resume / (lengthMin * 60)) * 100));
  const bar = document.createElement('span'); bar.className = 'prog';
  const fill = document.createElement('i'); fill.style.width = pct.toFixed(1) + '%';
  bar.appendChild(fill); return bar;
}
function mkBtn(cls, label, action, arg) {
  const b = document.createElement('button'); b.className = cls; b.setAttribute('data-nav', '');
  b.dataset.action = action; if (arg !== undefined) b.dataset.arg = arg;
  b.textContent = label; return b;
}

/* ---------- DETAILS SHEET: continue / start over / episodes / add ---------- */
function openDetails(key) {
  const e = ENTRY_BY_KEY.get(key); if (!e) return;
  document.getElementById('shtitle').textContent = e.title;
  const sub = [];
  if (e.isSeries) sub.push(e.count + (e.count === 1 ? ' episode' : ' episodes'));
  else { if (e.year) sub.push(e.year); if (e.length) sub.push(e.length + ' min'); }
  document.getElementById('shsub').textContent = sub.join(' · ');
  const art = document.getElementById('shart');
  art.replaceChildren();
  if (e.cover) art.appendChild(artImg(e.cover, e.title, () => addPh(art, e.title), true)); else addPh(art, e.title);
  const btns = document.getElementById('shbtns'); const list = [];
  if (e.isSeries) {
    if (e.next) {
      const lt = leftText(e.next.resume, e.next.length);
      list.push(mkBtn('shbtn main', '▶  Continue ' + epSE(e.next) + (lt ? '  ·  ' + lt : ''), 'play', e.next.id));
    }
    list.push(mkBtn('shbtn' + (e.next ? '' : ' main'), '☰  Episodes', 'episodes', key));
    list.push(mkBtn('shbtn', '+  Add show to playlist', 'addpl', 'show:' + key));
  } else {
    if (e.resume > 30) {
      list.push(mkBtn('shbtn main', '▶  Continue from ' + fmtTime(e.resume), 'play', e.id));
      list.push(mkBtn('shbtn', '↺  Start over', 'startover', e.id));
    } else list.push(mkBtn('shbtn main', '▶  Play', 'play', e.id));
    list.push(mkBtn('shbtn', '+  Add to playlist', 'addpl', 'item:' + e.id));
  }
  btns.replaceChildren(...list);
  openOverlay('sheet');
}
// OK on a poster or a Continue Watching card plays straight away (1.4.3; the
// sheet with Episodes / Start over / Add to playlist is no longer shown): a
// film from where it was left, a show from its episode in progress, or else
// from its first episode.
async function playEntry(key) {
  const e = ENTRY_BY_KEY.get(key); if (!e) return;
  if (!e.isSeries) { playItem(e.id); return; }
  if (e.next) { playItem(e.next.id); return; }
  overlay('Starting playback…');
  let eps = [];
  try { eps = await episodesFor(e); } catch (_) {}
  if (!eps.length) { hideOverlay(); toast('No episodes found for ' + e.title); return; }
  playItem(eps[0].id);
}
function resumeEntry(key) { playEntry(key); }
// The box's player closes the open app when it starts, and during a stream
// recording that is the app being recorded: the helper refuses then
// ("<verb>=recording"). Without the helper the box's own request is used.
const REC_MSG = 'A stream recording is running. This can start once it has finished.';
function refusedForRecording(answer, verb) {
  if (!new RegExp('^' + verb + '=recording', 'm').test(answer || '')) return false;
  hideOverlay(); toast(REC_MSG); return true;
}
async function playItem(id) {
  closeAllOverlays();
  overlay('Starting playback…');
  if (/^\d{1,9}$/.test(String(id))) {
    let answer = null;
    try { answer = await boxcmd('open', { arg: id, timeout: 8000 }); } catch (_) {}   // slow: it may well have started
    if (refusedForRecording(answer, 'open')) return;
    if (answer !== null && !/^open=\d+/m.test(answer)) { try { await api('play.movies:' + id); } catch (_) {} }   // no helper
  } else { try { await api('play.movies:' + id); } catch (_) {} }
  LIB_PULLED_AT = 0; LIB_EXPECT_CHANGE = true;     // its resume point is about to change
  setTimeout(hideOverlay, 4000);
}
async function startOver(id) {
  closeAllOverlays();
  overlay('Starting from the beginning…');
  let answer = '';
  try { answer = await boxcmd('startover', { arg: id }); } catch (_) {}
  if (refusedForRecording(answer, 'startover')) return;
  LIB_PULLED_AT = 0; LIB_EXPECT_CHANGE = true;     // its resume point just changed
  setTimeout(hideOverlay, 4000);
}

/* ---------- PLAYLISTS (saved in this screen's browser profile) ---------- */
const PL_KEY = 'braun.playlists.v1';
const PL_PRESETS = ['Christmas', 'Halloween', 'Thanksgiving', 'Favorites', 'Movie Night', 'Kids'];
let PLAYLISTS = readStore(PL_KEY) || [];
let PICK = null;          // { mode: 'add'|'create'|'rename', add: 'item:<id>'|'show:<key>', plid }
let OPEN_PL = null, DELETE_ARMED = false;
function savePL() { writeStore(PL_KEY, PLAYLISTS); }
function findPL(id) { return PLAYLISTS.find(p => p.id === id); }
function memberById(id) {
  for (const e of (LIBRARY_CACHE || [])) for (const m of e.members) if (String(m.id) === String(id)) return { e, m };
  return null;
}
// The box numbers its library anew when its movie database is rebuilt, so a
// saved item is also known by its file's hash (from the helper's list): this
// points every saved item at its file's current number, and gives items saved
// by older versions their hash while the numbers still match the titles.
function reconcilePlaylists() {
  if (!LIBRARY_CACHE || !PLAYLISTS.length) return;
  const byHash = new Map(), byId = new Map();
  for (const e of LIBRARY_CACHE) for (const m of e.members) { if (m.hash) byHash.set(m.hash, { e, m }); byId.set(String(m.id), { e, m }); }
  if (!byHash.size) return;       // the box's own list has no hashes
  let changed = false;
  for (const pl of PLAYLISTS) for (const it of pl.items) {
    if (it.hash) {
      const h = byHash.get(it.hash);
      if (h && String(h.m.id) !== String(it.id)) { it.id = h.m.id; changed = true; }
    } else {
      const h = byId.get(String(it.id));
      if (h && h.m.hash && h.e.title === it.title) { it.hash = h.m.hash; changed = true; }
    }
  }
  if (changed) savePL();
}
function itemLabel(it) { return it.se ? it.title + ' · ' + it.se + (it.sub ? ' ' + it.sub : '') : it.title; }
async function itemsFor(spec) {
  if (spec.startsWith('item:')) {
    const id = spec.slice(5), hit = memberById(id); if (!hit) return [];
    const se = hit.e.isSeries ? epSE(hit.m) : '';
    return [{ id, hash: hit.m.hash || '', title: hit.e.title, se, sub: hit.e.isSeries ? hit.m.subtitle : '' }];
  }
  const e = ENTRY_BY_KEY.get(spec.slice(5)); if (!e) return [];
  const eps = await episodesFor(e);
  return eps.map(ep => ({ id: ep.id, hash: ep.hash || '', title: e.title, se: epSE(ep), sub: ep.subtitle || '' }));
}
function openPicker(mode, extra) {
  PICK = Object.assign({ mode }, extra || {});
  document.getElementById('pktitle').textContent = mode === 'add' ? 'Add to playlist' : mode === 'rename' ? 'Rename playlist' : 'New playlist';
  const ex = document.getElementById('pkexisting'), exl = document.getElementById('pkexlbl');
  ex.replaceChildren(...(mode === 'add' ? PLAYLISTS.map(p => mkBtn('pkbtn', p.name + '  (' + p.items.length + ')', 'pladdto', p.id)) : []));
  exl.hidden = !(mode === 'add' && PLAYLISTS.length);
  document.getElementById('pknewlbl').textContent = mode === 'rename' ? 'New name' : 'New playlist';
  document.getElementById('pkpresets').replaceChildren(...PL_PRESETS.map(n => mkBtn('chip', n, 'plnew', n)));
  document.getElementById('plname').value = '';
  openOverlay('pickover');
}
async function pickName(name) {
  name = (name || '').trim().slice(0, 40); if (!name) { toast('Type a name first'); return; }
  if (PICK.mode === 'rename') {
    const pl = findPL(PICK.plid); if (pl) { pl.name = name; savePL(); }
    closeOverlay(); renderPlaylist(); applyWallIfOpen(); toast('Renamed to ' + name); return;
  }
  const pl = { id: 'p' + Date.now().toString(36), name, items: [] };
  PLAYLISTS.push(pl); savePL();
  if (PICK.mode === 'add') { await addTo(pl.id); return; }
  closeOverlay(); applyWallIfOpen(); openPlaylist(pl.id);
}
async function addTo(plid) {
  const pl = findPL(plid); if (!pl || !PICK) return;
  const items = await itemsFor(PICK.add);
  const have = new Set(pl.items.map(i => i.hash || String(i.id)));
  const fresh = items.filter(i => !have.has(i.hash || String(i.id)));
  pl.items.push(...fresh); savePL();
  closeOverlay(); applyWallIfOpen();
  toast(fresh.length ? 'Added ' + (fresh.length === 1 ? itemLabel(fresh[0]) : fresh.length + ' episodes') + ' to ' + pl.name
                     : 'Already in ' + pl.name);
}
function playlistCard(pl, eager) {
  const card = document.createElement('div'); card.className = 'pcard';
  const p = document.createElement('div'); p.className = 'poster plposter'; p.setAttribute('data-nav', '');
  p.dataset.action = 'plopen'; p.dataset.arg = pl.id;
  const first = pl.items.length ? memberById(pl.items[0].id) : null;
  const cover = first && (first.m.cover || first.e.cover);
  if (cover) p.appendChild(artImg(cover, pl.name, () => addPh(p, pl.name), eager)); else addPh(p, pl.name);
  const bd = document.createElement('span'); bd.className = 'sbadge'; bd.textContent = pl.items.length; p.appendChild(bd);
  const b = document.createElement('b'); b.textContent = pl.name;
  const s2 = document.createElement('s'); s2.textContent = 'PLAYLIST';
  card.append(p, b, s2); return card;
}
function newPlaylistCard() {
  const card = document.createElement('div'); card.className = 'pcard';
  const p = document.createElement('div'); p.className = 'poster plnewcard'; p.setAttribute('data-nav', '');
  p.dataset.action = 'plcreate'; p.innerHTML = '<span>＋</span><em>New playlist</em>';
  const b = document.createElement('b'); b.textContent = 'New playlist';
  card.append(p, b); return card;
}
function applyWallIfOpen() {
  if (!document.getElementById('view-recordings').hidden) { const inp = document.getElementById('rinput'); applyWall(inp ? inp.value : ''); }
}
function openPlaylist(id) { OPEN_PL = id; DELETE_ARMED = false; renderPlaylist(); openOverlay('plover'); }
function renderPlaylist(focusSel) {
  const pl = findPL(OPEN_PL); if (!pl) return;
  document.getElementById('pltitle').textContent = pl.name + ' · ' + pl.items.length + (pl.items.length === 1 ? ' ITEM' : ' ITEMS');
  const del = document.getElementById('pldel'); del.textContent = DELETE_ARMED ? 'Press OK again to delete' : '🗑  Delete';
  del.classList.toggle('armed', DELETE_ARMED);
  const list = document.getElementById('pllist'); const frag = document.createDocumentFragment();
  if (!pl.items.length) { const d = document.createElement('div'); d.className = 'emptyrow'; d.textContent = 'Empty. Add titles from any poster: OK → Add to playlist.'; frag.appendChild(d); }
  pl.items.forEach((it, i) => {
    const line = document.createElement('div'); line.className = 'plline';
    const row = mkBtn('eprow plrow', '', 'plplay', pl.id + ':' + i);
    const n = document.createElement('span'); n.className = 'epse'; n.textContent = String(i + 1);
    const nm = document.createElement('span'); nm.className = 'epname'; nm.textContent = itemLabel(it);
    row.append(n, nm);
    line.append(row, mkBtn('epact', '▲', 'plmove', i + ':-1'), mkBtn('epact', '▼', 'plmove', i + ':1'), mkBtn('epact', '✕', 'plremove', String(i)));
    frag.appendChild(line);
  });
  list.replaceChildren(frag);
  if (OVERLAY_SCOPE && OVERLAY_SCOPE.id === 'plover') {
    rebuildFocus();
    const el = focusSel ? document.querySelector('#plover ' + focusSel) : null;
    const i = el ? FOCUSABLES.indexOf(el) : -1;
    if (i >= 0) curIdx = i; else if (curIdx >= FOCUSABLES.length) curIdx = FOCUSABLES.length - 1;
    paintFocus();
  }
}
function movePlItem(arg) {
  const pl = findPL(OPEN_PL); if (!pl) return;
  const [i, d] = arg.split(':').map(Number), j = i + d;
  if (j < 0 || j >= pl.items.length) return;
  pl.items.splice(j, 0, pl.items.splice(i, 1)[0]); savePL();
  renderPlaylist('[data-action="plmove"][data-arg="' + j + ':' + d + '"]');
}
function removePlItem(i) {
  const pl = findPL(OPEN_PL); if (!pl) return;
  pl.items.splice(Number(i), 1); savePL();
  const n = Math.min(Number(i), pl.items.length - 1);
  renderPlaylist(n >= 0 ? '[data-action="plremove"][data-arg="' + n + '"]' : '#plplayall');
  applyWallIfOpen();
}
function deletePlaylist() {
  if (!DELETE_ARMED) { DELETE_ARMED = true; renderPlaylist('#pldel'); return; }
  const pl = findPL(OPEN_PL);
  PLAYLISTS = PLAYLISTS.filter(p => p.id !== OPEN_PL); savePL();
  closeOverlay(); applyWallIfOpen(); if (pl) toast('Deleted ' + pl.name);
}

// Playing a playlist: the box plays one title at a time, so this screen
// watches playback (it keeps running behind the player) and offers the next.
let PLQ = null, UPNEXT = null;
function playPlaylist(arg) {
  const k = arg.lastIndexOf(':'), plid = arg.slice(0, k), idx = Number(arg.slice(k + 1)) || 0;
  const pl = findPL(plid); if (!pl || !pl.items.length) { toast('This playlist is empty'); return; }
  const i = Math.max(0, Math.min(idx, pl.items.length - 1));
  stopPlaylist(true);
  closeAllOverlays();
  PLQ = { plid, idx: i, saw: false, startedAt: Date.now(), timer: setInterval(watchPlayback, 4000) };
  overlay(pl.name + ' · ' + (i + 1) + ' of ' + pl.items.length);
  playAlone(pl.items[i].id);
  LIB_PULLED_AT = 0; LIB_EXPECT_CHANGE = true;
  setTimeout(hideOverlay, 4000);
}
// The box rolls on to a show's next episode by itself; a playlist item must
// not, so it is started through the helper (plain play if that is missing).
async function playAlone(id) {
  if (!/^\d{1,9}$/.test(String(id))) { api('play.movies:' + id).catch(() => {}); return; }
  let answer;
  try { answer = await boxcmd('playone', { arg: id, timeout: 8000 }); }
  catch (_) { return; }       // slow or lost answer: the box may well have started it, don't start it twice
  if (refusedForRecording(answer, 'play')) { stopPlaylist(true); return; }
  if (!/^play=\d+/m.test(answer)) api('play.movies:' + id).catch(() => {});   // helper not installed
}
function stopPlaylist(quiet) {
  if (PLQ) clearInterval(PLQ.timer);
  PLQ = null;
  if (UPNEXT) { clearInterval(UPNEXT.timer); UPNEXT = null; if (topOverlayId() === 'upnext') closeOverlay(); }
  if (!quiet) toast('Playlist stopped');
}
// The box's status line can call a video in its other player (Mpv) stopped:
// files the main player can't index play there (a stream recording still being
// written or indexed, or one that was cut off). The helper's "rec" answer has
// altplay=1 while one plays. One look at a time.
let WATCHING = false;
async function watchPlayback() {
  if (!PLQ || UPNEXT || WATCHING) return;
  WATCHING = true;
  try { await watchOnce(); } finally { WATCHING = false; }
}
async function watchOnce() {
  let t = '';
  try { t = await api('state.playback', { timeout: 5000 }); } catch (_) { return; }
  if (!PLQ || UPNEXT) return;
  if (/ is (active|paused) \((MFE|MAV|Mpv)\)/.test(t)) { PLQ.saw = true; return; }
  let alt;
  try { alt = parseKV(await boxcmd('rec', { timeout: 4000 })).altplay; } catch (_) { alt = 'unknown'; }
  if (!PLQ || UPNEXT) return;
  if (alt === '1') { PLQ.saw = true; return; }
  if (!PLQ.saw) { if (Date.now() - PLQ.startedAt > 90000) stopPlaylist(true); return; }
  if (alt === 'unknown') return;     // ask again next time rather than cut a video short
  boxcmd('front', { timeout: 5000 }).catch(() => {});   // the box leaves its MythTV menu on top
  const pl = findPL(PLQ.plid);
  if (!pl || PLQ.idx + 1 >= pl.items.length) { stopPlaylist(true); toast('Playlist finished'); return; }
  showUpNext(pl, PLQ.idx + 1);
}
function showUpNext(pl, next) {
  let n = 10;
  const paint = () => { document.getElementById('untext').textContent = 'Up next in ' + n + ' · ' + itemLabel(pl.items[next]); };
  UPNEXT = { plid: pl.id, next, timer: setInterval(() => { n--; if (n <= 0) upNow(); else paint(); }, 1000) };
  paint();
  openOverlay('upnext');
}
function upNow() { if (!UPNEXT) return; const a = UPNEXT.plid + ':' + UPNEXT.next; clearInterval(UPNEXT.timer); UPNEXT = null; playPlaylist(a); }
function cancelUpNext() { stopPlaylist(false); }

/* ---------- SEARCH (on-screen keyboard; results from the saved library) ---------- */
const KB_KEYS = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ1234567890'.split('');
let SEARCH_Q = '';
function buildKeyboard() {
  const kb = document.getElementById('kb'); if (!kb || kb.childNodes.length) return;
  const frag = document.createDocumentFragment();
  KB_KEYS.forEach(k => frag.appendChild(mkBtn('key', k, 'kb', k)));
  frag.appendChild(mkBtn('key wide', 'Space', 'kb', 'SPACE'));
  frag.appendChild(mkBtn('key wide', '⌫', 'kb', 'DEL'));
  frag.appendChild(mkBtn('key wide', 'Clear', 'kb', 'CLR'));
  kb.appendChild(frag);
}
function typeKey(k) {
  if (k === 'SPACE') { if (SEARCH_Q && !SEARCH_Q.endsWith(' ')) SEARCH_Q += ' '; }
  else if (k === 'DEL') SEARCH_Q = SEARCH_Q.slice(0, -1);
  else if (k === 'CLR') SEARCH_Q = '';
  else if (SEARCH_Q.length < 40) SEARCH_Q += k.toLowerCase();
  document.getElementById('sqtext').textContent = SEARCH_Q;
  runSearchSoon();
}
function normText(s) {
  return (s || '').toLowerCase().normalize('NFD').replace(/[̀-ͯ]/g, '').replace(/[^a-z0-9 ]+/g, ' ').replace(/\s+/g, ' ').trim();
}
function matchScore(text, q) {
  const t = normText(text); if (!q || !t) return 0;
  if (t.startsWith(q)) return 3;
  const words = t.split(' ');
  if (q.split(' ').every(w => words.some(tw => tw.startsWith(w)))) return 2;
  return t.includes(q) ? 1 : 0;
}
const runSearchSoon = debounce(() => runSearch(), 60);
async function runSearch() {
  const out = document.getElementById('sres'); if (!out) return;
  const lib = await getLibraryItems();
  const q = normText(SEARCH_Q);
  const frag = document.createDocumentFragment();
  const section = (label) => { const h = document.createElement('div'); h.className = 'seclbl'; h.innerHTML = '<span></span>'; h.firstChild.textContent = label; frag.appendChild(h); };
  if (!q) {
    section('Recently added');
    const g = document.createElement('div'); g.className = 'sgrid';
    lib.slice(0, 12).forEach((e, i) => g.appendChild(posterCard(e, i < 6)));
    frag.appendChild(g);
  } else {
    const apps = orderedApps().filter(a => matchScore(a.label, q) > 0);
    const titles = lib.map(e => [e, matchScore(e.title, q)]).filter(x => x[1] > 0).sort((a, b) => b[1] - a[1]).slice(0, 18).map(x => x[0]);
    const eps = [];
    lib.forEach(e => { if (e.isSeries) e.members.forEach(m => { const sc = matchScore(m.subtitle, q); if (sc > 0) eps.push([e, m, sc]); }); });
    eps.sort((a, b) => b[2] - a[2]);
    if (apps.length) {
      section('Apps');
      const g = document.createElement('div'); g.className = 'apps sapps';
      apps.forEach(a => { const t = mkBtn('tile', '', 'launch', a.app); t.style.background = a.bg; t.innerHTML = a.logo; g.appendChild(t); });
      frag.appendChild(g);
    }
    if (titles.length) {
      section('Titles');
      const g = document.createElement('div'); g.className = 'sgrid';
      titles.forEach((e, i) => g.appendChild(posterCard(e, i < 6)));
      frag.appendChild(g);
    }
    if (eps.length) {
      section('Episodes');
      eps.slice(0, 20).forEach(([e, m]) => {
        const row = mkBtn('eprow', '', 'play', m.id);
        const se = document.createElement('span'); se.className = 'epse'; se.textContent = epSE(m);
        const nm = document.createElement('span'); nm.className = 'epname'; nm.textContent = e.title + ' · ' + (m.subtitle || '');
        row.append(se, nm); frag.appendChild(row);
      });
    }
    if (!apps.length && !titles.length && !eps.length) {
      const d = document.createElement('div'); d.className = 'emptyrow'; d.textContent = 'Nothing matches “' + SEARCH_Q + '”.'; frag.appendChild(d);
    }
  }
  out.replaceChildren(frag);
  const keep = FOC_EL; rebuildFocus();
  const i = keep ? FOCUSABLES.indexOf(keep) : -1; if (i >= 0) curIdx = i;
}

/* ---------- ACTIONS ---------- */
// Opening an app again while it is still starting restarts it (the box closes
// the open app first), so a second OK on the same app during the launch is
// ignored (another app is fine: that one is wanted instead). During a
// stream recording no app is opened: the box would close the recorded one.
let LAUNCHING = null;     // { app, at }
// The apps being stream-recorded now ("Netflix, Hulu"), '' when none (or no answer).
async function recordingNow() {
  if (!ONLINE) return '';
  let rec = '';
  try { rec = parseKV(await boxcmd('rec', { timeout: 4000 })).recording || ''; } catch (_) {}
  return rec.replace(/:\d+/g, '').replace(/,/g, ', ');
}
async function launchApp(app) {
  if (LAUNCHING && LAUNCHING.app === app && Date.now() - LAUNCHING.at < 12000) return;
  const mine = LAUNCHING = { app, at: Date.now() };
  overlay('Launching ' + labelFor(app) + '…');
  const rec = await recordingNow();
  if (rec) {
    hideOverlay(); if (LAUNCHING === mine) LAUNCHING = null;
    toast('A stream recording is running (' + rec + '). Apps open again once it has finished.');
    return;
  }
  try { await api('play.app:' + app); } catch (_) {}   // the box answers when the app closes: stop waiting after 6 s
  setTimeout(() => { hideOverlay(); if (LAUNCHING === mine) LAUNCHING = null; }, 4000);
}
async function doAction(el) {
  const act = el.dataset.action, arg = el.dataset.arg, view = el.dataset.view;

  // arrange mode intercepts taps on app tiles
  if (ARRANGE && el.classList.contains('tile') && el.dataset.key) { grabOrDrop(el.dataset.key); return; }

  if (view) { switchView(view); return; }

  switch (act) {
    case 'togglemenu': toggleMenu(); break;
    case 'arrange': toggleArrange(); break;
    case 'launch': launchApp(arg); break;
    case 'jump': {
      overlay('Opening…');
      // the web browser is an app window too: not opened while a recording runs
      if (arg === 'browseweb') {
        const rec = await recordingNow();
        if (rec) { hideOverlay(); toast('A stream recording is running (' + rec + '). The web browser opens again once it has finished.'); break; }
      }
      try { await api('jump.' + arg); } catch (_) {}
      setTimeout(hideOverlay, 2500); break;
    }
    case 'play': playItem(arg); break;
    case 'startover': startOver(arg); break;
    case 'details': playEntry(arg); break;
    case 'resume': resumeEntry(arg); break;
    case 'episodes': openEpisodes(ENTRY_BY_KEY.get(arg)); break;
    case 'epclose': case 'close': closeOverlay(); break;
    case 'addpl': openPicker('add', { add: arg }); break;
    case 'pladdto': addTo(arg); break;
    case 'plnew': pickName(arg); break;
    case 'plnewcustom': pickName(document.getElementById('plname').value); break;
    case 'focusplname': document.getElementById('plname').focus(); break;
    case 'plcreate': openPicker('create'); break;
    case 'plopen': openPlaylist(arg); break;
    case 'plplay': playPlaylist(arg); break;
    case 'plplayall': playPlaylist(OPEN_PL + ':0'); break;
    case 'plmove': movePlItem(arg); break;
    case 'plremove': removePlItem(arg); break;
    case 'plrename': openPicker('rename', { plid: OPEN_PL }); break;
    case 'pldelete': deletePlaylist(); break;
    case 'upnow': upNow(); break;
    case 'upstop': cancelUpNext(); break;
    case 'kb': typeKey(arg); break;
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
const LABEL = { upscale: 'Upscaler', perf: 'Performance mode', cbplayer: 'Chew Box player' };
let SETTINGS = { upscale: '?', perf: '?', cbplayer: '?', thumbs: '0', version: '' }, BOX_VERSION = '';
function isLite() { return document.body.classList.contains('lite'); }
function setLite(on) {
  document.body.classList.toggle('lite', on);
  try { localStorage.setItem('braun.lite', on ? '1' : '0'); } catch (_) {}
}
function applyStatus(kv) {
  ['upscale', 'perf', 'cbplayer', 'thumbs', 'version', 'homehook', 'recording'].forEach(k => { if (kv[k] !== undefined) SETTINGS[k] = kv[k]; });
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
  paintSwitch('cbplayer', st(SETTINGS.cbplayer));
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
  // Flip what the screen shows. The set commands are absolute ("on"/"off"),
  // so this is right even if Control4 changed the box in the meantime.
  if (SETTINGS[name] !== 'on' && SETTINGS[name] !== 'off') {
    try { applyStatus(parseKV(await boxcmd('status', { timeout: 5000 }))); paintSettings(); } catch (_) {}
  }
  const cur = SETTINGS[name];
  if (cur === 'n/a') { toast(name === 'perf' ? 'This box has no CPU speed control' : name === 'cbplayer' ? 'The box has no mpv: its own player plays' : 'Not available on this box'); return; }
  if (cur !== 'on' && cur !== 'off') { toast('Settings helper not installed yet'); return; }
  const want = cur === 'on' ? 'off' : 'on';
  paintSwitch(name, 'busy');
  let kv = {};
  try { kv = parseKV(await boxcmd(name + (want === 'on' ? 'On' : 'Off'))); } catch (_) {}
  applyStatus(kv); paintSettings();
  if (kv.perf_error) toast('Performance mode needs permission on the box');
  else if (SETTINGS[name] === want) toast(LABEL[name] + (want === 'on' ? ' on' : ' off') + (name === 'upscale' ? ' · applies to the next video you start' : name === 'cbplayer' ? (want === 'on' ? ' · films and shows play in mpv' : " · the box's own player plays them") : ''));
  else toast('Could not change ' + LABEL[name]);
}
function renderAbout() {
  const el = document.getElementById('sabout'); if (!el) return;
  const rows = [
    ['Chew Box UI', UI_VERSION],
    ['Box', ONLINE ? ('online' + (BOX_VERSION ? ' · API ' + BOX_VERSION : '')) : 'offline (preview)'],
    ['Settings helper', SETTINGS.version || 'not installed'],
    ...(SETTINGS.homehook === 'no' ? [['Home button', 'hook missing on the box: Home would close this screen']] : []),
    ...(SETTINGS.recording ? [['Recording now', SETTINGS.recording.replace(/:\d+/g, '').replace(/,/g, ', ')]] : []),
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
  closeAllOverlays();
  const menuView = view;
  if (view === 'movies' || view === 'recordings') {
    WALL_FILTER = view === 'movies' ? 'movies' : 'all';
    document.querySelectorAll('#rchips .chip').forEach(c => c.classList.toggle('on', c.dataset.arg === WALL_FILTER));
    document.getElementById('rtitle').textContent = view === 'movies' ? 'Movies' : 'Recordings';
    view = 'recordings';
  }
  document.querySelectorAll('.view').forEach(v => v.hidden = true);
  const el = document.getElementById('view-' + view); if (el) el.hidden = false;
  document.querySelectorAll('.mi').forEach(n => n.classList.toggle('on', n.dataset.view === menuView));
  if (view === 'recordings') loadWall();
  if (view === 'search') { buildKeyboard(); runSearch(); }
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
// Overlays stack (episode list, details sheet, playlists, pickers). Focus is
// confined to the top one; closing it returns focus where it came from.
const OVERLAY_STACK = [];
function openOverlay(id) {
  const el = document.getElementById(id);
  if (!OVERLAY_STACK.includes(el)) {
    el._back = FOC_EL;
    el._backKey = FOC_EL && FOC_EL.dataset ? (FOC_EL.dataset.key || FOC_EL.dataset.arg) : null;
    OVERLAY_STACK.push(el);
  }
  el.hidden = false; OVERLAY_SCOPE = el;
  // Draw it above the overlay it opened from. Several share one level in the
  // style sheet, and then the later one in the page wins: the episode list
  // opened from a show's sheet was hidden behind the sheet, with the
  // highlight in the hidden list.
  el.style.zIndex = '';
  const below = OVERLAY_STACK[OVERLAY_STACK.indexOf(el) - 1];
  if (below) {
    const zb = parseInt(getComputedStyle(below).zIndex, 10) || 0;
    if ((parseInt(getComputedStyle(el).zIndex, 10) || 0) <= zb) el.style.zIndex = String(zb + 1);
  }
  rebuildFocus(); curIdx = 0; paintFocus();
  return el;
}
function closeOverlay() {
  const el = OVERLAY_STACK.pop(); if (!el) return;
  el.hidden = true; el.style.zIndex = '';
  OVERLAY_SCOPE = OVERLAY_STACK[OVERLAY_STACK.length - 1] || null;
  rebuildFocus();
  let i = el._back ? FOCUSABLES.indexOf(el._back) : -1;
  // the page may have been redrawn underneath: find the same item again
  if (i < 0 && el._backKey) i = FOCUSABLES.findIndex(f => (f.dataset.key || f.dataset.arg) === el._backKey);
  if (i >= 0) curIdx = i;
  paintFocus();
}
function closeAllOverlays() { while (OVERLAY_STACK.length) closeOverlay(); }
function topOverlayId() { const t = OVERLAY_STACK[OVERLAY_STACK.length - 1]; return t ? t.id : null; }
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
// A text field keeps the remote's keys to itself. OK or Down leaves it and
// lands on the first result, so the D-pad is never stuck in there.
function leaveField(e, input, firstSel) {
  if (e.key !== 'Enter' && e.key !== 'ArrowDown') return;
  e.preventDefault(); e.stopPropagation();
  input.blur();
  rebuildFocus();
  const i = FOCUSABLES.indexOf(document.querySelector(firstSel));
  if (i >= 0) { curIdx = i; paintFocus(); }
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
    case 'PageDown': if (!ARRANGE) for (let i = 0; i < 3; i++) move('down'); e.preventDefault(); break;
    case 'PageUp':   if (!ARRANGE) for (let i = 0; i < 3; i++) move('up');   e.preventDefault(); break;
    case 'Enter': case ' ': activate(); e.preventDefault(); break;
    case '0': case '1': case '2': case '3': case '4': case '5': case '6': case '7': case '8': case '9':
      if (!document.getElementById('view-search').hidden && !OVERLAY_STACK.length) { typeKey(e.key); e.preventDefault(); }
      break;
    case 'm': case 'M': {   // remote Menu key: jump to the sidebar
      const el = document.querySelector('.mi.on') || document.querySelector('.mi');
      const i = FOCUSABLES.indexOf(el); if (i >= 0) { curIdx = i; paintFocus(); }
      e.preventDefault(); break;
    }
    case 'Escape': case 'Backspace':
      if (ARRANGE) { toggleArrange(false); }
      else if (UPNEXT) { cancelUpNext(); }
      else if (OVERLAY_STACK.length) { closeOverlay(); }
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
    rinput.addEventListener('keydown', (e) => leaveField(e, rinput, '#rwall [data-nav]'));
  }
  const plname = document.getElementById('plname');
  if (plname) plname.addEventListener('keydown', (e) => {
    if (e.key === 'Enter' && plname.value.trim()) { e.preventDefault(); e.stopPropagation(); plname.blur(); pickName(plname.value); }
    else leaveField(e, plname, '#pickover [data-action="plnewcustom"]');
  });
  const epinput = document.getElementById('epinput');
  if (epinput) {
    epinput.addEventListener('input', () => filterEpisodes(epinput.value));
    epinput.addEventListener('keydown', (e) => leaveField(e, epinput, '#eplist [data-nav]'));
  }

  const hadSaved = loadLibraryFromStore();
  if (hadSaved) await loadContinue();
  rebuildFocus();
  const first = orderedApps()[0];
  if (first) focusAppKey(first.key); else focusFirst();

  try {
    const v = await api('sys.svrversion', { timeout: 2500 });
    BOX_VERSION = (v || '').trim().replace(/^Modulus HTTP server v?/i, '').slice(0, 24);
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
