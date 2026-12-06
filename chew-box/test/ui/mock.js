// Mock Chew Box: serves the Braun UI and fakes the :6555 POST API + chewbox-ctl.sh.
const http = require('http'), fs = require('fs'), path = require('path');
const ROOT = process.argv[2], PORT = +process.argv[3] || 8765;
// Answers are shaped like the real box's (see the simulation notes): manifest
// around get.movies, "Modulus HTTP server v…" for the version, helper status
// lines with homehook= and recording=.
const state = { upscale: 'off', perf: 'off', cbplayer: 'on', thumbs: 0, delay: 0, log: [], hash: 'h1', pb: 'Playback is stopped', recording: '', altplay: 0 };
const items = [];
let id = 100;
for (let e = 1; e <= 8; e++) items.push({ intid: String(id), title: 'The Bear', subtitle: e === 3 ? 'Brigade' : 'Episode ' + e, season: 1, episode: e, year: '2023', coverfile: 'bear.jpg', fanart: '', length: 30, resume: e === 3 ? 600 : 0, category: 9, contenttype: 'TELEVISION', hash: 'h' + id++ });
['How High', 'Love Hard', 'Oppenheimer', 'Dune Part Two'].forEach(t => items.push({ intid: String(id), title: t, subtitle: '', season: 0, episode: 0, year: '2024', coverfile: '', fanart: '', length: 100, resume: t === 'Oppenheimer' ? 3725 : 0, category: 1, contenttype: 'MOVIE', hash: 'h' + id++ }));
// a show with nothing in progress, its episodes listed out of order
[[2, 1], [1, 2], [1, 1]].forEach(([se, ep]) => items.push({ intid: String(id), title: 'Twin Peaks', subtitle: 'Part ' + se + '.' + ep, season: se, episode: ep, year: '1990', coverfile: '', fanart: '', length: 47, resume: 0, category: 9, contenttype: 'TELEVISION', hash: 'h' + id++ }));
const status = () => `version=1.5.0\nupscale=${state.upscale}\nperf=${state.perf}\ncbplayer=${state.cbplayer}\nthumbs=${state.thumbs}\nhomehook=yes\nrecording=${state.recording}\n`;
const CTL = '/home/mythtv/chewbox/bin/chewbox-ctl.sh';
const ctlArg = (cmd, verb) => (cmd.match(new RegExp('^' + CTL.replace(/[./]/g, '\\$&') + ' ' + verb + ' (\\d+)$')) || [])[1];
const str = (o) => Object.fromEntries(Object.entries(o).map(([k, v]) => [k, String(v)]));   // the box sends every field as text
const manifest = (list) => JSON.stringify({ manifest_version: '1', name: 'ModulusVideoMetadata', version: '1.8', itemcount: String(list.length), video_items: list.map(str) });

http.createServer((req, res) => {
  if (req.method === 'POST') {
    let body = '';
    req.on('data', d => body += d);
    req.on('end', () => {
      const cmd = decodeURIComponent((body.match(/^cmd=(.*)$/) || [])[1] || '').replace(/\+/g, ' ');
      state.log.push(cmd);
      let out = 'invalid API request\n';
      if (cmd === 'api://state.playback') out = state.pb + '\n';
      else if (cmd === 'api://sys.svrversion') out = 'Modulus HTTP server v7.7.5\n';
      else if (cmd === 'api://state.movies') out = 'state.movies=' + state.hash + '\n';
      else if (cmd === 'api://get.movies?limit=500') out = manifest(items.map(({ intid, title, year, coverfile, fanart }) => ({ intid, title, year, coverfile, fanart })));
      else if (cmd.startsWith('api://get.movies?')) out = manifest(items.filter(i => 'api://get.movies?' + i.intid === cmd));
      else if (cmd.startsWith('api://play.movies:')) out = '';
      else if (cmd.startsWith('api://')) out = 'ok\n';
      else if (state.nohelper && cmd.startsWith('/')) out = '';   // helper not installed: the shell finds no such file
      else if (cmd === CTL + ' status') out = status();
      else if (cmd === CTL + ' library') out = JSON.stringify({ items, full: true });
      else if (cmd === CTL + ' upscale on') { state.upscale = 'on'; out = status(); }
      else if (cmd === CTL + ' upscale off') { state.upscale = 'off'; out = status(); }
      else if (cmd === CTL + ' perf on') { state.perf = 'on'; out = status(); }
      else if (cmd === CTL + ' perf off') { state.perf = 'off'; out = status(); }
      else if (cmd === CTL + ' player on') { state.cbplayer = 'on'; out = 'cbplayer=on\n'; }
      else if (cmd === CTL + ' player off') { state.cbplayer = 'off'; out = 'cbplayer=off\n'; }
      else if (cmd === CTL + ' thumbs') out = 'thumbs_build=started\n' + status();
      else if (cmd === CTL + ' rec') out = 'recording=' + state.recording + '\naltplay=' + state.altplay + '\nappopen=0\nfront=home\n';
      else if (ctlArg(cmd, 'play')) out = state.recording ? 'play=recording\n' : 'play=' + ctlArg(cmd, 'play') + '\n';
      else if (ctlArg(cmd, 'open')) out = state.recording ? 'open=recording\n' : 'open=' + ctlArg(cmd, 'open') + '\n';
      else if (cmd === CTL + ' front') out = 'front=ok\n';
      else if (ctlArg(cmd, 'startover')) {
        const id = ctlArg(cmd, 'startover');
        if (state.recording) out = 'startover=recording\n';
        else { const it = items.find(i => i.intid === id); if (it) it.resume = 0; out = 'startover=' + id + '\n'; }
      }
      else if (cmd.startsWith('/')) out = '';      // the box runs any command; an unknown one answers nothing

      setTimeout(() => { res.writeHead(200, { 'Content-Type': 'text/plain' }); res.end(out); }, state.delay);
    });
    return;
  }
  const u = req.url.split('?')[0];
  if (u === '/__state') { res.end(JSON.stringify(state)); return; }
  if (u.startsWith('/__set')) { const q = new URL(req.url, 'http://x').searchParams; for (const [k, v] of q) state[k] = (v === '' || isNaN(+v)) ? v : +v; if (q.has('clearlog')) state.log = []; res.end('ok'); return; }
  const f = path.join(ROOT, u === '/' ? 'index.html' : u);
  if (!f.startsWith(ROOT) || !fs.existsSync(f) || fs.statSync(f).isDirectory()) { res.writeHead(404); res.end(); return; }
  const type = { '.html': 'text/html', '.js': 'text/javascript', '.css': 'text/css' }[path.extname(f)] || 'application/octet-stream';
  res.writeHead(200, { 'Content-Type': type }); fs.createReadStream(f).pipe(res);
}).listen(PORT, () => console.log('mock on', PORT));
