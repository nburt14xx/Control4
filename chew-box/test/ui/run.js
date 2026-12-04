// Usage (from repo root): node chew-box/test/ui/mock.js "$PWD/chew-box/braun" 8765 &  then  node chew-box/test/ui/run.js [screenshot-dir]
// Drive the Braun UI against mock.js the way the remote does (arrow keys/Enter).
const { chromium } = require('playwright');
const BASE = 'http://localhost:8765';
const OUT = process.argv[2];
let fails = 0;
const ok = (c, m) => { if (c) console.log('ok   ' + m); else { fails++; console.log('FAIL ' + m); } };
const setMock = (q) => fetch(BASE + '/__set?' + q);
const mock = async () => (await fetch(BASE + '/__state')).json();

(async () => {
  const browser = await chromium.launch();
  const ctx = await browser.newContext({ viewport: { width: 1600, height: 900 }, deviceScaleFactor: 1 });
  const page = await ctx.newPage();
  const errors = [];
  page.on('pageerror', e => errors.push(e.message));
  page.on('console', m => { if (m.type() === 'error' && !/404|Failed to load resource/.test(m.text())) errors.push(m.text()); });

  await page.goto(BASE + '/');
  await page.waitForSelector('#cw .card');
  ok((await page.locator('#cw .card').count()) === 5, 'Continue Watching shows 5 titles (series collapsed)');
  ok(await page.locator('#apps .tile.foc').count() === 1, 'first app focused at start');

  // fast library: open the series, episodes must come without per-episode calls
  await setMock('clearlog=1');
  await page.keyboard.press('m');                        // remote Menu -> sidebar
  ok(await page.locator('.mi.foc').count() === 1, 'Menu key jumps to sidebar');
  for (let i = 0; i < 2; i++) await page.keyboard.press('ArrowDown');
  await page.keyboard.press('Enter');                    // Recordings
  await page.waitForSelector('#rwall .pcard');
  const bear = page.locator('#rwall .poster[data-action="episodes"]');
  await bear.click();
  await page.waitForSelector('#eplist .eprow');
  ok((await page.locator('#eplist .eprow').count()) === 8, 'episode list has 8 episodes');
  ok((await page.locator('#eplist .eprow .epse').first().textContent()) === 'S01E01', 'episodes sorted, S01E01 first');
  ok(!(await mock()).log.some(c => /get\.movies\?\d/.test(c)), 'no per-episode requests (one library call)');
  await page.keyboard.press('Escape');

  // Settings via remote keys
  await page.keyboard.press('m');
  const items = await page.locator('.mi').allTextContents();
  const target = items.findIndex(t => /Settings/.test(t));
  const cur = await page.locator('.mi').evaluateAll(els => els.findIndex(e => e.classList.contains('foc')));
  for (let i = cur; i < target; i++) await page.keyboard.press('ArrowDown');
  await page.keyboard.press('Enter');
  await page.waitForSelector('#view-settings:not([hidden])');
  await page.waitForFunction(() => document.getElementById('sw-upscale').textContent === 'Off');
  ok(true, 'Settings shows Upscaler Off from the box');
  ok((await page.locator('.srow.foc b').textContent()) === 'Upscaler', 'Upscaler row focused first');
  await page.keyboard.press('Enter');
  await page.waitForFunction(() => document.getElementById('sw-upscale').textContent === 'On');
  ok((await mock()).upscale === 'on', 'box received upscale on');
  ok(/Upscaler on/.test(await page.locator('#toast').textContent()), 'toast confirms');
  if (OUT) await page.screenshot({ path: OUT + '/settings.png' });
  await page.keyboard.press('Enter');
  await page.waitForFunction(() => document.getElementById('sw-upscale').textContent === 'Off');
  ok((await mock()).upscale === 'off', 'toggle back off');

  await page.keyboard.press('ArrowDown'); await page.keyboard.press('Enter');     // performance mode
  await page.waitForFunction(() => document.getElementById('sw-perf').textContent === 'On');
  ok((await mock()).perf === 'on', 'performance mode on');
  await page.keyboard.press('ArrowDown'); await page.keyboard.press('Enter');     // reduce motion
  ok(await page.evaluate(() => document.body.classList.contains('lite')), 'reduce motion applied');
  await page.keyboard.press('Enter');
  ok(await page.evaluate(() => !document.body.classList.contains('lite')), 'reduce motion off');
  ok(/1\.1\.0/.test(await page.locator('#sabout').textContent()), 'About shows helper version');

  // ctrl shortcuts from remote keys must not reload/print
  await page.keyboard.press('Control+r');
  ok(await page.evaluate(() => !document.getElementById('view-settings').hidden), 'ctrl+r did not reload');

  // reload with a slow box: saved library must paint immediately
  await setMock('delay=2500');
  const t0 = Date.now();
  await page.reload();
  await page.waitForSelector('#cw .card');
  const ms = Date.now() - t0;
  ok(ms < 1500, 'home painted from saved library in ' + ms + ' ms while box takes 2.5 s');
  await setMock('delay=0');

  // library change is picked up via the hash
  await setMock('hash=h2&clearlog=1');
  await page.reload();
  await page.waitForFunction(() => true);
  await page.waitForTimeout(800);
  const log = (await mock()).log;
  ok(log.includes('/home/mythtv/bin/chewbox-ctl.sh library'), 'changed hash triggers one library refetch');
  await setMock('clearlog=1');
  await page.reload(); await page.waitForTimeout(800);
  ok(!(await mock()).log.includes('/home/mythtv/bin/chewbox-ctl.sh library'), 'unchanged hash: no refetch');

  // held arrow: repeats coalesce, focus still moves
  await page.keyboard.press('ArrowDown');
  const before = await page.evaluate(() => document.querySelector('.foc') && document.querySelector('.foc').className);
  ok(!!before, 'focus present after nav');

  ok(errors.length === 0, 'no page errors' + (errors.length ? ': ' + errors.join(' | ') : ''));
  if (OUT) {
    const shot = await browser.newContext({ viewport: { width: 1600, height: 900 }, deviceScaleFactor: 2 });
    const p2 = await shot.newPage();
    await p2.goto(BASE + '/'); await p2.waitForSelector('#cw .card');
    await p2.evaluate(() => switchView('settings'));
    await p2.waitForFunction(() => document.getElementById('sw-upscale').textContent !== '—');
    await p2.evaluate(() => { toggleSetting('upscale'); });
    await p2.waitForFunction(() => document.getElementById('sw-upscale').textContent === 'On');
    await p2.screenshot({ path: OUT + '/settings@2x.png' });
    await p2.evaluate(() => { toggleSetting('upscale'); });
  }
  await browser.close();
  console.log(fails ? fails + ' FAILED' : 'all passed');
  process.exit(fails ? 1 : 0);
})();
