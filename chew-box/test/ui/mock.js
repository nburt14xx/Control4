// Mock Chew Box: serves the Braun UI and fakes the :6555 POST API + chewbox-ctl.sh.
const http = require('http'), fs = require('fs'), path = require('path');
const ROOT = process.argv[2], PORT = +process.argv[3] || 8765;
const state = { upscale: 'off', perf: 'off', thumbs: 0, delay: 0, log: [], hash: 'h1', pb: 'Playback is stopped' };
const items = [];
let id = 100;
for (let e = 1; e <= 8; e++) items.push({ intid: String(id++), title: 'The Bear', subtitle: e === 3 ? 'Brigade' : 'Episode ' + e, season: 1, episode: e, year: '2023', coverfile: 'bear.jpg', fanart: '', length: 30, resume: e === 3 ? 600 : 0 });
['How High', 'Love Hard', 'Oppenheimer', 'Dune Part Two'].forEach(t => items.push({ intid: String(id++), title: t, subtitle: '', season: 0, episode: 0, year: '2024', coverfile: '', fanart: '', length: 100, resume: t === 'Oppenheimer' ? 3725 : 0 }));
const status = () => `version=1.1.0\nupscale=${state.upscale}\nperf=${state.perf}\nthumbs=${state.thumbs}\n`;
const CTL = '/home/mythtv/bin/chewbox-ctl.sh';

http.createServer((req, res) => {
  if (req.method === 'POST') {
    let body = '';
    req.on('data', d => body += d);
    req.on('end', () => {
      const cmd = decodeURIComponent((body.match(/^cmd=(.*)$/) || [])[1] || '').replace(/\+/g, ' ');
      state.log.push(cmd);
      let out = 'invalid API request\n';
      if (cmd === 'api://state.playback') out = state.pb + '\n';
      else if (cmd === 'api://sys.svrversion') out = '7.7.5\n';
      else if (cmd === 'api://state.movies') out = 'state.movies=' + state.hash + '\n';
      else if (cmd === 'api://get.movies?limit=500') out = JSON.stringify({ video_items: items.map(({ intid, title, year, coverfile, fanart }) => ({ intid, title, year, coverfile, fanart })) });
      else if (cmd.startsWith('api://get.movies?')) out = JSON.stringify(items.find(i => 'api://get.movies?' + i.intid === cmd) || {});
      else if (cmd.startsWith('api://')) out = 'ok\n';
      else if (cmd === CTL + ' status') out = status();
      else if (cmd === CTL + ' library') out = JSON.stringify({ items, full: true });
      else if (cmd === CTL + ' upscale on') { state.upscale = 'on'; out = status(); }
      else if (cmd === CTL + ' upscale off') { state.upscale = 'off'; out = status(); }
      else if (cmd === CTL + ' perf on') { state.perf = 'on'; out = status(); }
      else if (cmd === CTL + ' perf off') { state.perf = 'off'; out = status(); }
      else if (cmd === CTL + ' thumbs') out = 'thumbs_build=started\n' + status();
      else if (/^\/home\/mythtv\/bin\/chewbox-ctl\.sh play \d+$/.test(cmd)) out = 'play=' + cmd.split(' ').pop() + '\n';
      else if (cmd === CTL + ' front') out = 'front=ok\n';
      else if (/^\/home\/mythtv\/bin\/chewbox-ctl\.sh startover \d+$/.test(cmd)) { const id = cmd.split(' ').pop(); const it = items.find(i => i.intid === id); if (it) it.resume = 0; out = 'startover=' + id + '\n'; }

      setTimeout(() => { res.writeHead(200, { 'Content-Type': 'text/plain' }); res.end(out); }, state.delay);
    });
    return;
  }
  const u = req.url.split('?')[0];
  if (u === '/__state') { res.end(JSON.stringify(state)); return; }
  if (u.startsWith('/__set')) { const q = new URL(req.url, 'http://x').searchParams; for (const [k, v] of q) state[k] = isNaN(+v) ? v : +v; if (q.has('clearlog')) state.log = []; res.end('ok'); return; }
  const f = path.join(ROOT, u === '/' ? 'index.html' : u);
  if (!f.startsWith(ROOT) || !fs.existsSync(f) || fs.statSync(f).isDirectory()) { res.writeHead(404); res.end(); return; }
  const type = { '.html': 'text/html', '.js': 'text/javascript', '.css': 'text/css' }[path.extname(f)] || 'application/octet-stream';
  res.writeHead(200, { 'Content-Type': type }); fs.createReadStream(f).pipe(res);
}).listen(PORT, () => console.log('mock on', PORT));
