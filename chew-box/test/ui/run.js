// Usage (from repo root):
//   node chew-box/test/ui/mock.js "$PWD/chew-box/braun" 8765 &
//   node chew-box/test/ui/run.js [screenshot-dir]
// Drives the Chew Box UI against mock.js the way the remote does (arrows/Enter/Escape).
const { chromium } = require('playwright');
const BASE = 'http://localhost:8765';
const OUT = process.argv[2];
let fails = 0;
const ok = (c, m) => { if (c) console.log('ok   ' + m); else { fails++; console.log('FAIL ' + m); } };
const setMock = (o) => fetch(BASE + '/__set?' + new URLSearchParams(o));
const mock = async () => (await fetch(BASE + '/__state')).json();
const CTL = '/home/mythtv/chewbox/bin/chewbox-ctl.sh';

(async () => {
  const browser = await chromium.launch();
  const ctx = await browser.newContext({ viewport: { width: 1600, height: 900 }, deviceScaleFactor: 1 });
  const page = await ctx.newPage();
  const errors = [];
  page.on('pageerror', e => errors.push(e.message));
  page.on('console', m => { if (m.type() === 'error' && !/404|Failed to load resource/.test(m.text())) errors.push(m.text()); });
  const key = (k, n = 1) => (async () => { for (let i = 0; i < n; i++) await page.keyboard.press(k); })();
  const focusedText = () => page.evaluate(() => (document.querySelector('.foc') || {}).textContent || '');
  const gotoMenu = async (label) => {
    await key('m');
    const items = await page.locator('.mi').allTextContents();
    const target = items.findIndex(t => t.includes(label));
    const cur = await page.locator('.mi').evaluateAll(els => els.findIndex(e => e.classList.contains('foc')));
    await key(target > cur ? 'ArrowDown' : 'ArrowUp', Math.abs(target - cur));
    await key('Enter');
  };
  const navTo = async (sel) => {          // steer focus toward an element with the arrow keys
    for (let i = 0; i < 40; i++) {
      const d = await page.evaluate((sel) => {
        const t = document.querySelector(sel), f = document.querySelector('.foc'); if (!t || !f) return null;
        if (t === f) return 'done';
        const a = f.getBoundingClientRect(), b = t.getBoundingClientRect();
        const dx = (b.left + b.width / 2) - (a.left + a.width / 2), dy = (b.top + b.height / 2) - (a.top + a.height / 2);
        if (Math.abs(dy) > a.height / 2) return dy > 0 ? 'ArrowDown' : 'ArrowUp';
        return dx > 0 ? 'ArrowRight' : 'ArrowLeft';
      }, sel);
      if (d === 'done') return true; if (!d) return false; await key(d);
    }
    return false;
  };
  const focusWhere = async (pred) => {   // walk focus with arrows until pred(text) (max 40 moves, all directions)
    for (const dir of ['ArrowRight', 'ArrowDown', 'ArrowLeft', 'ArrowUp']) {
      for (let i = 0; i < 12; i++) { if (pred(await focusedText())) return true; await key(dir); }
    }
    return pred(await focusedText());
  };

  await page.goto(BASE + '/');
  await page.waitForSelector('#cw .card');
  ok((await page.locator('#cw .card').count()) === 6, 'Continue Watching shows 6 titles');
  const firstCW = await page.locator('#cw .card').first().textContent();
  ok(/Oppenheimer|The Bear/.test(firstCW) && (await page.locator('#cw .card').nth(0).locator('.prog').count()) === 1, 'in-progress titles first, with progress bar');
  ok(/S01E03/.test(await page.locator('#cw .card', { hasText: 'The Bear' }).textContent()), 'series card shows the episode to continue');
  ok(await page.locator('#apps .tile.foc').count() === 1, 'first app focused at start');

  // ---- app tiles send names the box's launcher can find
  await setMock({ clearlog: 1 });
  await page.locator('#apps .tile[data-arg="Paramount"]').click(); await page.waitForTimeout(200);
  await page.evaluate(() => hideOverlay());
  await page.locator('#apps .tile[data-arg="Disney"]').click(); await page.waitForTimeout(200);
  await page.evaluate(() => hideOverlay());
  { const log = (await mock()).log; ok(log.includes('api://play.app:Paramount') && log.includes('api://play.app:Disney'), 'Paramount+ and Disney+ tiles launch by file-name stem'); }

  // ---- Recordings: details sheet with Continue / Start over
  await setMock({ clearlog: 1 });
  await gotoMenu('Recordings');
  await page.waitForSelector('#rwall .pcard');
  ok(/Recordings/.test(await page.locator('#rtitle').textContent()), 'Recordings title');
  // OK on a poster plays at once (1.4.3: no sheet in between)
  await navTo('#rwall .poster[data-arg="oppenheimer"]'); await key('Enter');
  await page.waitForTimeout(300);
  ok((await mock()).log.some(c => c === CTL + ' open 110'), 'OK on a film poster plays it (resumes)');
  ok(await page.locator('#sheet').isHidden(), 'no sheet pops up');
  await page.evaluate(() => hideOverlay());
  await setMock({ clearlog: 1 });
  await navTo('#rwall .poster[data-arg="the bear"]'); await key('Enter');
  await page.waitForTimeout(300);
  ok((await mock()).log.some(c => c === CTL + ' open 102'), 'OK on a show plays its episode in progress (S01E03)');
  await page.evaluate(() => hideOverlay());
  await setMock({ clearlog: 1 });
  await navTo('#rwall .poster[data-arg="twin peaks"]'); await key('Enter');
  await page.waitForTimeout(500);
  ok((await mock()).log.some(c => c === CTL + ' open 114'), 'OK on a show with nothing in progress plays its first episode (S1E1)');
  ok(await page.locator('#sheet').isHidden() && await page.locator('#epover').isHidden(), 'no sheet or episode list pops up');
  await page.evaluate(() => hideOverlay());
  await setMock({ clearlog: 1 });
  // the sheet itself still works when opened from code (kept, unused)
  await page.evaluate(() => openDetails('oppenheimer'));
  await page.waitForSelector('#sheet:not([hidden])');
  ok(/Continue from 1:02:05/.test(await page.locator('#shbtns').textContent()), 'movie sheet: Continue from saved time');
  ok(/Start over/.test(await page.locator('#shbtns').textContent()), 'movie sheet: Start over');
  ok(/Continue from/.test(await focusedText()), 'Continue is focused first');
  await key('ArrowDown'); await key('Enter');                               // Start over
  await page.waitForTimeout(300);
  ok((await mock()).log.some(c => c.startsWith(CTL + ' startover ') && /\d+$/.test(c)), 'Start over sent to the box');
  ok(await page.locator('#sheet').isHidden(), 'sheet closes on play');
  await page.evaluate(() => hideOverlay());

  // the filter field never traps the remote: OK (or Down) leaves it for the posters
  await navTo('#rwall .poster[data-arg="oppenheimer"]');   // start from a middle poster, as before
  await navTo('[data-action="focussearch"]'); await key('Enter');
  ok(await page.evaluate(() => document.activeElement.id === 'rinput'), 'OK on the filter opens the field');
  await key('Enter');
  ok(await page.evaluate(() => document.activeElement.tagName !== 'INPUT' && !!document.querySelector('#rwall .foc')), 'OK again leaves the field and lands on a poster');
  await key('PageDown'); ok(await page.evaluate(() => !!document.querySelector('.foc')), 'Page Down keeps a focused item');

  // series sheet -> Continue S01E03 + Episodes
  await page.evaluate(() => openDetails('the bear'));
  await page.waitForSelector('#sheet:not([hidden])');
  ok(/Continue S01E03/.test(await page.locator('#shbtns').textContent()), 'series sheet: Continue S01E03');
  await key('ArrowDown'); await key('Enter');                               // Episodes
  await page.waitForSelector('#eplist .epline');
  ok((await page.locator('#eplist .epline').count()) === 8, 'episode list opens over the sheet');
  // drawn on top, not just opened: what is under the middle of the list and of the sheet's card
  ok(await page.evaluate(() => ['#eplist .epline', '#sheet .sheetpanel'].every(sel => {
    const r = document.querySelector(sel).getBoundingClientRect();
    const hit = document.elementFromPoint(r.left + r.width / 2, r.top + r.height / 2);
    return !!hit && !!hit.closest('#epover');
  })), 'episode list is drawn above the sheet (the sheet does not cover it)');
  ok(await page.evaluate(() => !!document.querySelector('#epover .foc')), 'the highlight is in the episode list');
  ok(/20 min left/.test(await page.locator('#eplist .epline').nth(2).textContent()), 'episode shows time left');
  await key('Escape');
  ok(await page.locator('#sheet').isVisible(), 'Back returns to the sheet');

  // ---- add show to playlist "Christmas"
  await focusWhere(t => /Add show to playlist/.test(t)); await key('Enter');
  await page.waitForSelector('#pickover:not([hidden])');
  await focusWhere(t => t.trim() === 'Christmas'); await key('Enter');
  await page.waitForTimeout(200);
  ok(/Added 8 episodes to Christmas/.test(await page.locator('#toast').textContent()), 'show added to new playlist');
  ok(await page.locator('#pickover').isHidden(), 'picker closed');
  await key('Escape');                                                       // close sheet
  // add a movie too
  await page.evaluate(() => openDetails('how high')); await page.waitForSelector('#sheet:not([hidden])');
  await focusWhere(t => /Add to playlist/.test(t)); await key('Enter');
  await focusWhere(t => /^Christmas\s+\(8\)$/.test(t.trim())); await key('Enter');
  await page.waitForTimeout(200);
  ok(/Added How High to Christmas/.test(await page.locator('#toast').textContent()), 'movie added to existing playlist');
  await key('Escape');

  // ---- Playlists chip
  await page.locator('#rchips .chip[data-arg="playlists"]').click();
  ok((await page.locator('#rwall .plposter').count()) === 1, 'Playlists chip lists the playlist');
  ok(/9/.test(await page.locator('#rwall .plposter .sbadge').textContent()), 'playlist has 9 items');
  await page.locator('#rwall .plposter').click();
  await page.waitForSelector('#plover:not([hidden])');
  // move How High (last) up one
  const before = await page.locator('#pllist .plline .epname').nth(8).textContent();
  await page.locator('#pllist .plline').nth(8).locator('[data-action="plmove"]').first().click();
  ok((await page.locator('#pllist .plline .epname').nth(7).textContent()) === before, 'move up reorders');
  ok(/▲/.test(await focusedText()), 'focus stays on the moved row');
  // Play all -> up next
  await setMock({ clearlog: 1 });
  await page.locator('#plplayall').click();
  await page.waitForTimeout(200);
  ok((await mock()).log.includes(CTL + ' play 100'), 'Play all starts item 1 on its own (no auto next episode)');
  await page.evaluate(() => hideOverlay());
  await setMock({ pb: 'Video Playback is active (MFE)' });
  await page.waitForTimeout(4500);
  await setMock({ pb: 'Video Playback is stopped (MFE)' });
  await page.waitForSelector('#upnext:not([hidden])', { timeout: 9000 });
  ok(/Up next in \d+ · The Bear · S01E02/.test(await page.locator('#untext').textContent()), 'Up next offers item 2');
  ok((await mock()).log.includes(CTL + ' front'), 'home screen asks to come back in front when the video ends');
  await setMock({ clearlog: 1, pb: 'Playback is stopped' });
  await key('Enter');                                                        // Play now
  await page.waitForTimeout(200);
  ok((await mock()).log.includes(CTL + ' play 101'), 'Play now starts item 2');
  await page.evaluate(() => hideOverlay());
  // item 2 plays in the box's other player (Mpv), which the box's status calls stopped
  await setMock({ clearlog: 1, pb: 'Playback is stopped', altplay: 1 });
  await page.waitForTimeout(4500);
  ok(await page.locator('#upnext').isHidden() && (await mock()).log.includes(CTL + ' rec'), 'no Up next while the helper says a video plays in Mpv');
  await setMock({ altplay: 0 });
  await page.waitForSelector('#upnext:not([hidden])', { timeout: 9000 });
  ok(/S01E03/.test(await page.locator('#untext').textContent()), 'Up next once it has ended');
  await page.evaluate(() => { hideOverlay(); stopPlaylist(true); });

  // ---- Search with the on-screen keyboard
  await gotoMenu('Search');
  await page.waitForSelector('#kb .key');
  ok(/^A$/.test((await focusedText()).trim()), 'Search lands on the keyboard');
  for (const c of 'BRI') { ok(await navTo('#kb .key[data-arg="' + c + '"]'), 'remote reaches key ' + c); await key('Enter'); }
  await page.waitForTimeout(150);
  ok((await page.locator('#sqtext').textContent()) === 'bri', 'typed "bri"');
  ok(/Brigade/.test(await page.locator('#sres').textContent()), 'episode title found (S01E03 Brigade)');
  await page.evaluate(() => { typeKey('CLR'); 'netf'.split('').forEach(typeKey); });
  await page.waitForTimeout(150);
  ok((await page.locator('#sres .tile[data-arg="Netflix"]').count()) === 1, 'app found by name');
  await page.evaluate(() => { typeKey('CLR'); 'bear'.split('').forEach(typeKey); });
  await page.waitForTimeout(150);
  ok((await page.locator('#sres .poster[data-arg="the bear"]').count()) === 1, 'title found');
  if (OUT) await page.screenshot({ path: OUT + '/search.png' });

  // ---- Movies tab
  await gotoMenu('Movies');
  await page.waitForSelector('#rwall .pcard');
  ok((await page.locator('#rtitle').textContent()) === 'Movies', 'Movies title');
  ok((await page.locator('#rwall .poster[data-arg="the bear"]').count()) === 0 && (await page.locator('#rwall .pcard').count()) === 4, 'Movies shows only movies');
  ok(await page.locator('.mi[data-view="movies"]').evaluate(e => e.classList.contains('on')), 'Movies highlighted in the menu');

  // ---- Settings still work
  await gotoMenu('Settings');
  // the first row: the Chew Box player (on), off and on again
  await page.waitForFunction(() => document.getElementById('sw-cbplayer').textContent === 'On');
  await key('Enter');
  await page.waitForFunction(() => document.getElementById('sw-cbplayer').textContent === 'Off');
  ok((await mock()).cbplayer === 'off', 'player switch: the box\'s player');
  await key('Enter');
  await page.waitForFunction(() => document.getElementById('sw-cbplayer').textContent === 'On');
  ok((await mock()).cbplayer === 'on', 'player switch: the Chew Box player again');
  await key('ArrowDown');
  await page.waitForFunction(() => document.getElementById('sw-upscale').textContent === 'Off');
  await key('Enter');
  await page.waitForFunction(() => document.getElementById('sw-upscale').textContent === 'On');
  ok((await mock()).upscale === 'on', 'upscaler toggles'); await key('Enter');
  ok(/API 7\.7\.5/.test(await page.locator('#sabout').textContent()), 'About shows the server version in full');

  // ---- titles: films with the same name stay films; a show needs episodes
  { const r = await page.evaluate(() => buildEntries([
      { id: '1', title: 'Solaris', year: '1972', season: 0, episode: 0, contenttype: 'MOVIE' },
      { id: '2', title: 'Solaris', year: '2002', season: 0, episode: 0, contenttype: 'MOVIE' },
      { id: '3', title: 'Pilot Show', year: '', season: 1, episode: 1, contenttype: 'TELEVISION' },
    ], true).map(e => e.key + ':' + e.isSeries + ':' + e.count).join(','));
    ok(r === 'pilot show:true:1,solaris|2:false:1,solaris|1:false:1', 'remakes stay two films, a one-episode show is a show (' + r + ')'); }

  // ---- playlists follow the file when the box renumbers its library
  { const r = await page.evaluate(() => {
      PLAYLISTS.push({ id: 't', name: 'T', items: [{ id: '999', hash: 'h102', title: 'The Bear', se: 'S01E03' }, { id: '108', title: 'How High', se: '' }] });
      reconcilePlaylists();
      const out = findPL('t').items.map(i => i.id + '/' + (i.hash || '')).join(',');
      PLAYLISTS = PLAYLISTS.filter(p => p.id !== 't'); savePL();
      return out; });
    ok(r === '102/h102,108/h108', 'playlist items found again by file hash; older items get theirs (' + r + ')'); }

  // ---- library play goes through the helper; the box's own request when it is missing
  await setMock({ clearlog: 1 });
  await page.evaluate(() => playItem('108')); await page.waitForTimeout(150);
  { const log = (await mock()).log; ok(log.includes(CTL + ' open 108') && !log.includes('api://play.movies:108'), 'Play asks the helper'); }
  await setMock({ clearlog: 1, nohelper: 1 });
  await page.evaluate(() => playItem('108')); await page.waitForTimeout(150);
  ok((await mock()).log.includes('api://play.movies:108'), 'no helper: the box plays it directly');
  await setMock({ nohelper: 0 });
  await page.evaluate(() => hideOverlay());

  // ---- during a stream recording: no app opens, nothing plays
  await setMock({ clearlog: 1, recording: 'Netflix:0' });
  await page.evaluate(() => { LAUNCHING = null; return launchApp('Hulu'); }); await page.waitForTimeout(150);
  ok(!(await mock()).log.includes('api://play.app:Hulu'), 'no app opened while recording');
  ok(/recording is running \(Netflix\)/.test(await page.locator('#toast').textContent()), 'says why (' + await page.locator('#toast').textContent() + ')');
  await page.evaluate(() => playItem('108')); await page.waitForTimeout(150);
  { const log = (await mock()).log; ok(!log.includes('api://play.movies:108') && log.includes(CTL + ' open 108'), 'library item not played while recording'); }
  ok(/This can start once it has finished/.test(await page.locator('#toast').textContent()) && await page.locator('#launch').isHidden(), 'says why, no spinner left');
  // ...and once it has finished, a second OK during the launch does not open the app twice
  await setMock({ clearlog: 1, recording: '' });
  await page.evaluate(() => { LAUNCHING = null; launchApp('Hulu'); return launchApp('Hulu'); }); await page.waitForTimeout(300);
  ok((await mock()).log.filter(c => c === 'api://play.app:Hulu').length === 1, 'two OKs on a tile open the app once');
  await page.evaluate(() => { hideOverlay(); LAUNCHING = null; });
  // the Web button: the web browser is an app window too
  await setMock({ clearlog: 1, recording: 'Netflix:0' });
  await page.evaluate(() => doAction(document.querySelector('[data-action="jump"][data-arg="browseweb"]'))); await page.waitForTimeout(150);
  ok(!(await mock()).log.includes('api://jump.browseweb'), 'no web browser while recording');
  ok(/recording is running \(Netflix\)\. The web browser/.test(await page.locator('#toast').textContent()) && await page.locator('#launch').isHidden(), 'says why, no spinner left (' + await page.locator('#toast').textContent() + ')');
  await setMock({ clearlog: 1, recording: '' });
  await page.evaluate(() => doAction(document.querySelector('[data-action="jump"][data-arg="browseweb"]'))); await page.waitForTimeout(150);
  ok((await mock()).log.includes('api://jump.browseweb'), 'web browser opens once the recording has finished');
  await page.evaluate(() => hideOverlay());

  // ---- resume points refresh without a library change (Start over was used above)
  ok(await page.evaluate(() => refreshLibrary(false)), 'library re-read after watching, though the title list is unchanged');
  ok(await page.evaluate(() => ENTRY_BY_KEY.get('oppenheimer').resume === 0), 'Start over cleared the resume point on screen');
  ok(!(await page.evaluate(() => refreshLibrary(false))), 'no second re-read within a minute');

  // ---- reload: playlists and library survive, home paints from saved data
  await setMock({ delay: 2500 });
  const t0 = Date.now(); await page.reload(); await page.waitForSelector('#cw .card');
  ok(Date.now() - t0 < 1500, 'home painted from saved library while the box is slow');
  await setMock({ delay: 0 });
  ok(await page.evaluate(() => PLAYLISTS.length === 1 && PLAYLISTS[0].items.length === 9), 'playlist kept after reload');
  await key('Control+r');
  ok(await page.evaluate(() => !!document.querySelector('#cw .card')), 'ctrl+r swallowed');

  // ---- a show with episodes: sheet -> Episodes -> OK on an episode plays it (remote only)
  await page.evaluate(() => { closeAllOverlays(); hideOverlay(); switchView('recordings'); });
  await page.waitForSelector('#rwall .pcard');
  await setMock({ clearlog: 1 });
  await page.evaluate(() => openDetails('the bear')); await page.waitForSelector('#sheet:not([hidden])');
  await focusWhere(t => /Episodes/.test(t)); await key('Enter');
  await page.waitForSelector('#eplist .epline');
  await focusWhere(t => /S01E01/.test(t)); await key('Enter');
  await page.waitForTimeout(300);
  ok((await mock()).log.some(c => /^\S+chewbox-ctl\.sh open \d+$/.test(c)), 'OK on an episode in the list plays it');
  ok(await page.locator('#epover').isHidden() && await page.locator('#sheet').isHidden(), 'list and sheet close on play');
  ok(await page.evaluate(() => !document.getElementById('epover').style.zIndex && !document.getElementById('sheet').style.zIndex), 'no raised level left behind');
  await page.evaluate(() => hideOverlay());

  ok(errors.length === 0, 'no page errors' + (errors.length ? ': ' + errors.join(' | ') : ''));

  if (OUT) {   // screenshots for people
    const shot = await browser.newContext({ viewport: { width: 1600, height: 900 }, deviceScaleFactor: 2 });
    const p2 = await shot.newPage();
    await p2.goto(BASE + '/'); await p2.waitForSelector('#cw .card');
    await p2.evaluate(() => { PLAYLISTS = [{ id: 'x', name: 'Christmas', items: [{ id: '108', hash: 'h108', title: 'How High', se: '' }] }]; savePL(); });
    await p2.screenshot({ path: OUT + '/home@2x.png' });
    await p2.evaluate(() => switchView('recordings')); await p2.waitForSelector('#rwall .pcard');
    await p2.evaluate(() => openDetails('oppenheimer')); await p2.waitForTimeout(200);
    await p2.screenshot({ path: OUT + '/details@2x.png' });
    await p2.evaluate(() => { closeAllOverlays(); openPlaylist('x'); }); await p2.waitForTimeout(200);
    await p2.screenshot({ path: OUT + '/playlist@2x.png' });
    await p2.evaluate(() => { closeAllOverlays(); switchView('search'); 'bear'.split('').forEach(typeKey); }); await p2.waitForTimeout(300);
    await p2.screenshot({ path: OUT + '/search@2x.png' });
  }
  await browser.close();
  console.log(fails ? fails + ' FAILED' : 'all passed');
  process.exit(fails ? 1 : 0);
})();
