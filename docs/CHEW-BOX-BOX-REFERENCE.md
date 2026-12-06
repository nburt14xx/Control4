# Chew Box: how the box works (reference)

What the Modulus M2 ("Chew Box", 192.168.1.72, host `scooter`, user `mythtv`) does underneath, learned by
reading a copy of its software (`/opt/System`, ~600 scripts, 174k lines) and by running those scripts in an
isolated fake box. Our UI, helper and Control4 driver (version 1.4.0) are built on these facts.

**Evidence levels used below**
- **seen**: the box's own scripts were run in the fake box and the result observed.
- **code**: read in the box's source (file:line given, paths relative to `/opt/System/bin`).
- **box**: cannot be settled without the real box. Section 13 lists these questions; most are answered by
  `bash ~/chewbox/bin/chewbox-investigate.sh` (read-only).

The fake box has no GPU, no HDMI, no real streaming sites, no Widevine and no real MythTV players, so
anything that depends on those stays **box**.

---

## 1. The machine and its settings

- Model M2 (`sysmodel="M2"`, `swmodel` M2), master unit (`mcmode=master`), MythTV backend host `m1server`.
- Settings live in `/home/mythtv/.scripts.cfg` (about 150 `name="value"` lines). The vendor way to change one:
  append `name="value"`, then run `rebuild-scripts.cfg.sh`, which rewrites the whole file from a fixed template
  and drops unknown names. Every wizard executes the file as Python, so it must stay `name="value"`.
  `/etc/scripts.cfg` is only a fallback.
- Values that matter to us: `autonextep=y` (episodes roll on), `switch4k=y`, `mpswitch4k=y`, `stswitch4k=n`,
  `stickyfps=y`, `bpp=10`, `passthru=""` (= passthrough on), `speech=y` (spoken prompts), `vrecog=n` (voice off),
  `srecqual=""` (= 3: very_high, 30 fps), `streamrec="$storagef/Stream Recordings"`,
  `storagef="/home/mythtv/storage"`, `streamaccts=/home/mythtv/.streamaccts`, `httpsrvport=6555`,
  `swupdisable=""` (vendor updates not disabled), `repo=modulus-testing3`, `skipnetcheck=""`.
- Hardware: the scripts expect Intel graphics (i915, VAAPI). The exact CPU/GPU and what it can encode are **box**
  (investigation section 9).

## 2. Boot and what keeps running

Order (code): systemd hook → SDDM/XFCE as mythtv → `xinitcmds.sh` → `modulus-startup-loop.sh` (supervisor) →
`modulus-startup.sh` → `mythfrontend` wrapper → MythTV frontend.

At every X start `xinitcmds.sh`:
- forces **`/home/mythtv/bin` to be a link to `/opt/System/bin`** (a real folder there is moved to `bin.prev`,
  xinitcmds.sh:165-172). Anything "installed in ~/bin" lands in the vendor folder. That is why 1.4.0 uses its
  own folder, `/home/mythtv/chewbox/bin` (section 12).
- untars the vendor autostart set over `$HOME`, hides 13 known autostart entries (ours is not one), starts
  `netcheck.sh`, `kbdinput.sh` (key logger), `PwrKeyRestart.sh`, PulseAudio/PipeWire.

The supervisor (5 s loop) restarts the full startup whenever no frontend/setup is running. Every frontend exit
leads, within ~5 s, to a full re-initialisation: settings rewrites, logo animation, spoken greeting, and 10 s
later the "MythTV Frontend" window is moved to desktop 0. A hang check restarts the frontend if port 6542 stops
answering. So the frontend can reappear on top **at any time**, not only at boot.

`~/.modulus-startup.add`, if not empty, is sourced once per full start just before the frontend launches
(modulus-startup.sh:2031-2039). It lives in home and survives vendor updates.

`netcheck.sh` (30 s loop) shows popups on internet loss and watches service ports. Its restart branch for the
:6555 server is gated by `pidof httpsrv`, which most likely never matches, so a dead API server is probably
**not** restarted automatically (code, inferred; **box**).

Restart/power: the box's own commands are `boot r` (restart) and `boot p` (power off), via `svc -b`. Restart the
box with `/opt/System/bin/boot r`, not `sudo reboot`: a missing `/.t/.mysqlshutdownok` at start triggers a
database check/repair. Only the box's database shutdown step (`ms0`) writes that file; `boot r` is the vendor's
tested path, and whether a plain reboot runs `ms0` is **box**.

**Vendor updates exist.** `mod-auto-update.sh` (root cron) installs package `mms-scripts` and can replace files in
`/opt/System`, including a hand-edited `mainmenu.sh`. It runs unless `swupdisable="y"`. Whether the cron entry is
active on this unit is **box**. Our Home hook is re-added by the keep-alive loop if an update brings back a stock
`mainmenu.sh` (section 12).

## 3. The :6555 API server

`SimpleHTTPServerMMS.py` v7.7.5, started by `httpsrv.sh`, 20 threads, all interfaces, **no authentication**,
no CORS headers (a page on another origin can send but cannot read the answer).

Request: `POST` with form field `cmd=`:
- `api://<request>`: the table below. The request is cut to 1000 characters; the answer is plain text, always
  HTTP 200.
- `mfe:<text>`: sent to the MythTV frontend's network control port 6542.
- anything else: run as a shell command by user mythtv. The "blacklist" (rm, cp, mv, sudo, ...) only checks the
  first word and is not a security boundary.

A request **holds one of the 20 threads until its command and every child holding its output exit**; there is no
timeout. Arguments are pasted into shell strings, so callers must whitelist them.

The docroot `/.t/htsrv` is **wiped and rebuilt every time `httpsrv.sh` starts** (httpsrv.sh:287-304). Starts happen
at boot, on the box's service restarts (`modsvc`, also bound to Alt+8) and whenever `netcheck.sh` starts. Our
`/.t/htsrv/braun` link disappears with it; the 1.4.0 keep-alive loop puts it back within 10 s.

| Request | What runs | Notes |
|---|---|---|
| `state.playback` | `playback-stat.sh` | one line, see sections 7 and 8 |
| `state.movies` / `state.stream` | md5 of a library listing, last 8 hex | cheap change detectors; excludes trailers (6) and personal (7) |
| `state.menu` | `MFElocation` | wizard name, `Watching App (<name>)`, or the frontend's current screen |
| `get.apps:video` | `app -l -json -type video` | lists launcher files, not the `streamapps` table |
| `get.movies...`, `search.*` | `vm-export-json.sh` | **all write the same file** `/.t/htsrv/ModulusVideoMetadata.json`, no lock: overlapping calls can get each other's answer |
| `play.app:<x>` | `app -k; app <x>` | closes the open app first, then **blocks until the new app closes** |
| `play.movies:<id>` | `movie-play -i <id>` in the background | answers at once; see section 7 |
| `play.stop` | `app -k; mainmenu.sh` | closes the open app, then Home (section 4) |
| `key.home`, most `jump.*` menus | `mainmenu.sh` | closes every Chrome unless hooked, see section 4 |
| `key.play` / `key.pause` / `key.playpause` | `xdotool key ctrl+p` | one toggle, not separate play and pause |
| `key.stop` | `mythavtest -k; modrc "mfe:play stop"` | does not stop `Mpv` (section 7); the driver adds the helper's `stop` |
| `key.streamrecord` | `xdotool key ctrl+r` | the app recorder's key |
| `key.appexit` | `xdotool key ctrl+e` | the safe way to close an app |
| `key.exit` | `xdotool key Escape` | does **not** close an app |
| `keydn.*` / `keyup.*` | xdotool keydown/keyup | arrows, digits, page keys only |
| `sys.restart` / `sys.shutdown` / `sys.restart.MFE` | `boot r` / `boot p` / `mf0; mf1 -f` | destructive |

Known bugs in the table (code): `state.playback?details:<var>` cuts one character wrong; `search.dvr?` runs the TV
search; `jump.importwiz` has an unclosed bracket; `key.chan-` has `&` inside the quotes; `play.music:<id>` ignores
the id; `coverfileURL`/`fanartURL` in JSON lack the port.

Other ports: 6550 modrcsvr (runs any command for a fixed, public key; the vendor Control4 driver uses it; we never
call it ourselves, but the box's own `key.stop`, `key.chan+/-` and `jump.dvr.*` reach MythTV through it via
`modrc`), 6545 MythMote, 6542 frontend network control, 6547 frontend services API (GetStatus, PlayVideo, SendKey).

## 4. Home, the stock home screen, and closing windows

`mainmenu.sh` (run by Home, Stop Playback, most `jump.*`):
1. kills mythavtest, movie-play, mpv, wizards, yt-dlp; stops live TV;
2. moves the frontend to desktop 0 and sends it Escape twice through port 6542;
3. when the frontend reports `mainmenu`, **clicks the mouse at (50,50)** (whatever window is in front gets it);
4. runs `chrome -k` unless a recorder process (`/tmp/gsr*`) exists. `chrome -k` kills **every process whose
   command line contains "chrome"**, our home screen included.

Stop Playback (`play.stop`) runs `app -k` before all this, so it also closes the open app on its own.

The stock home screen is an HTML page inside the MythTV frontend (`<modulusbrowser>` widget).

Our Home hook, `apply-braun-hook.sh` (tested in the fake box against the stock file; section 12 for where it
keeps the box's copy), attaches to three stock lines of `mainmenu.sh`. With it:
- every other Chrome (apps, the box's browser and help pages) is closed as before; our home screen (Chrome profile
  `.../braun-kiosk`) and its child processes are left running;
- a plain Home then brings the home screen to the front. When one of the box's own flows calls `mainmenu.sh` and
  then types into MythTV (app menu, voice commands, settings and disc menus), MythTV is brought to the front
  instead, as on a stock box;
- the (50,50) click is meant for MythTV: with the home screen in front it is skipped on a plain Home, and in a box
  flow MythTV is raised first. It never lands on the home screen's menu button;
- while a stream recording runs nothing changes (the box leaves Chrome alone then; the stock click still happens
  and may land on the recorded app, which keeps the focus).

It only edits a stock copy it recognises (each of the three lines exactly once, no other Chew Box/Braun change).
Without the hook, Home and Stop Playback close our home screen (the keep-alive loop starts it again once nothing
plays, section 12).

Safe ways to close a streaming app: `api://key.appexit` (ctrl+e) or `app -k <Name>`. Never `modbrowser stop`
or `app -setXY`: both end in `chrome -k`. ctrl+e is ignored for the first ~8 s after an app starts (section 6).
`app -k` without a name closes nothing when two app windows are open (seen).

## 5. Remote keys and input

Most `api://key.*` requests are an `xdotool` key sent to **whichever window has focus** (`key.stop`, `key.home`
and `key.chan+/-` run box commands instead, see the table). In parallel the box's key
logger (`kbdinput.sh`, started at X start) records every key event to `/.t/.kbdinput.0`, and while a streaming app is
open its wrapper (`modbrowser` waitloop) reacts to some of those keys **whichever window has focus** (seen):

| Key (our request) | Reaches the focused window as | While an app is open, the box also |
|---|---|---|
| Up/Down (`key.up/down`) | Up/Down | nothing |
| Left/Right (`key.left/right`, also `key.backward/forward` = Scan) | Left/Right | **back/forward**: alt+Left/alt+Right (browser history) for apps without coordinates (YouTube, Max, Peacock, STARZ, Tubi, YouTube TV, ESPN+, web browser, ...); a click on the skip button plus a double-click at the pointer for Hulu, Disney+, Paramount+, Apple TV+, Discovery+, AT&T, CBS, Spectrum; only a pointer jump to (0,0) for Netflix, Amazon, NFL Sunday Ticket, Plex. **The app window is also raised and focused.** |
| OK (`key.enter`) | Return | nothing |
| Back (`key.exit`) | Escape | nothing (does not close the app) |
| Play/Pause (`key.play/pause/playpause`; our driver's Stop in apps sends `key.pause`) | ctrl+p (one toggle) | pause toggle: space (YouTube, Max, Amazon), a click (Netflix, Hulu, Peacock), **nothing for Disney+, Paramount+, Apple TV+, Discovery+ and Plex** (broken `click` / `null` values) |
| Page Up/Down (`key.pgup/pgdn`) | Prior/Next | **page zoom in/out** (ctrl+plus/minus) |
| Skip (`key.comskip/comskipback`) | End/Home (in a web player: jump to the end / the start) | - |
| Guide (`key.guide`) | ctrl+g | (in Chrome: opens the Find bar, which then eats Left/Right) |
| Favorites (`key.chanfav`) | ctrl+n | (in Chrome: opens a second, normal browser window) |
| Record (`key.streamrecord`) | ctrl+r | starts the box's record dialogs (section 8) |
| Exit app (`key.appexit`) | ctrl+e | closes the app (safe path); while recording the box asks first, if the app's launcher still watches keys (code; section 8) |
| `key.chanprev` | **only Alt** (the `;` in its command ends the shell line) | - |
| `key.chan+/-` | nothing; goes to MythTV through port 6550 | - |
| unknown `key.x` | nothing, empty answer | - |

- **Alt race (seen):** the box's alt+Left/alt+Right holds Alt for ~30-40 ms. A digit sent right after Left/Right
  arrived as **Alt+digit** in 2 of 8 tries; Alt+6 is the box's restart shortcut. Keys must not be sent back to back
  after Left/Right while an app is open.
- **What the 1.4.0 driver does about it (ours):** in apps, Left/Right, Scan and Page Up/Down go **once per press**
  (no hold-repeat; the box would act on every repeat), the next key waits 500 ms after them, and Guide and
  Favorites are not sent at all.
- Page zoom: there is no zoom reset through the API (ctrl+0 is not an API key). Whether a zoom sticks to the app's
  profile for its next launch: **box**.
- While a stream recording runs, the box keeps MythTV in front with the keyboard focus and the app behind it
  (seen on the box; section 8), so keys go to MythTV and the 1.4.0 driver sends them as usual. Only while the
  recording app itself is in front (the helper's `front=app`) does it hold back Left/Right/Scan/Page/Play/Pause/
  Stop/Skip, and a bound key or
  Run Action that sends one of them (Page Up/Down, Skip Ahead/Back, Play/Pause; by default Ch ± and
  Yellow/Blue are bound to Skip or Page). Up/Down/OK/Back and digits still go (to answer an app's "Are you still
  watching?"). This needs the 1.4.0 helper: without it nothing is held back or refused, because the status line's
  `App Recording:` stays after a recording ended (section 8).
- `keydn.*`/`keyup.*` (arrows, digits, page keys) give real press-and-hold with X auto-repeat; the box's side effect
  then runs once per hold.
- `mfe:play speed pause` / `mfe:play speed normal` are a **discrete** pause/resume for MythTV playback.
- Apps have no discrete pause in the box. Each app's Chrome listens on a local debugging port
  (`--remote-debugging-port=1122<n>`); a page-level `video.pause()` through it is possible (untested on real sites).
- `/.t/.xbindkeysrc` (remote button bindings) is not in our copy: **box**.
- XFCE shortcuts that no page can intercept: Alt+6 restart, Alt+F6 power off, Alt+8 restart services, Alt+9 setup,
  Alt+4 network reset, F12 system info.

## 6. Streaming apps

`play.app:<name>` → `app -k` (closes the one open app; does nothing if two are open) → `app <name>` picks the
**first launcher file whose name contains the text** → `modulus-<App>.sh` → `modbrowser` → Chrome as Linux user
`web`..`web5`, kiosk mode, profile `/home/mythtv/.streamaccts/<Name>`. Seen for every tile:

| We send | Launcher | Status line while open |
|---|---|---|
| Netflix | modulus-Netflix.sh | `Video Playback is active (App open: Netflix:0)` |
| Disney | modulus-Disney+.sh | `... (App open: Disneyplus:0)` |
| Paramount | modulus-Paramount+.sh | `... (App open: Paramountplus:0)` |
| YouTube / YouTubeTV | modulus-YouTube.sh / modulus-YouTubeTV.sh | `YouTube:0` / `YouTubeTV:0` |
| Max, Hulu, Amazon, AppleTV | modulus-<same>.sh | `<same>:0` |

- `Disneyplus` and `Paramountplus` (names `get.apps` lists) match **no launcher**: the request still closes the
  open app and answers `state.videoapps=<name>`, the same text as a real launch (seen). A name with a space
  (`YouTube TV`) is split by the shell into a name and an extra word (code), so never send spaces. The driver turns
  listed names into launcher words (spaces and a trailing "plus" removed; `AT&T TV NOW` becomes `ATT`).
- The request is **held until the app closes**. In the fake box the window came ~6 s after the request on a
  profile's first launch and ~2 s warm; real times are **box**. The ctrl+e/ctrl+r watcher only starts ~8 s after
  Chrome starts (a wait loop that, through a box bug, always runs to its end; code), so Exit App right after a
  launch is ignored.
- The window is titled `<Name>0 - Google Chrome` until the page sets its own title.
- Same app twice: the old Chrome is killed, a new one opens, but the first request stays held until the end. The
  1.4.0 driver counts the same app asked for twice within 5 s as one launch.
- Closing: `key.appexit` (ctrl+e, ~0.5 s), `app -k` (~1.2 s), Home (closes every Chrome; with the hook, all but
  our home screen; nothing while a recording runs). Never `modbrowser stop`.
- After an app closes with our home screen underneath, the home screen is in front without pressing Home (seen).
- Deep link: `play.app:<Name> -goto <url>` opens that page in the app's signed-in profile (seen). The URL goes into a
  shell unquoted and ` as` at the end starts a 60-minute recording, so only a whitelisted form is safe.
- The web browser (`jump.browseweb`) is a normal (non-kiosk) Chrome with tabs and address bar, run like an app:
  status `App open: VoiceWebSearch:0`. From Control4 there is no typing and no pointer; Home, Exit App or Stop
  Playback close it (Back does not). It is a second `modbrowser` (`-norec`) opened over the app in front, without
  `app -k`. What its start and exit do to a running recording is not known, so 1.4.0's driver does not open it
  while one runs (*Refused While Recording*).
- Search: `search.global.UI` opens the box's own search dialogs on the TV; `search.movies?<t>` returns library JSON;
  streaming search opens JustWatch in its own profile. No search result deep-links into an app.
- Sign-ins are kept per profile and synced to `.streamaccts/.shared/<Name>.ld`.
- Streaming resolution is capped by Linux Chrome's software Widevine (L3): ~720p-1080p, no 4K/HDR. Netflix 1080p needs
  the box's "Netflix 1080p" extension, which the box re-installs automatically.

## 7. Library playback, status line, resume

**How a library item starts.** `play.movies:<id>` runs `movie-play -i <id>` in the background and answers at once
with an empty body (seen). In order (code, `movie-play`):
1. It stops other players (`mythavtest`, `Mpv`) and runs **`app -k` on every play**, whatever is played
   (movie-play:2050-2053, top level, in the background). That closes the one open app window (a window whose title
   contains "Chrome"). Our home screen is titled `Modulus`, so it is not counted and stays. With two app windows
   open it closes nothing. **During a stream recording it closes the recorded app**, and the recorder goes on with
   a dead window (section 8). So 1.4.0 refuses library play while a recording runs: the helper's `play`, `open` and
   `startover` answer `<verb>=recording` and do nothing, the driver's Play Library Item fires
   *Refused While Recording*, and the UI shows a message.
2. Early switch to desktop 1 with a black background (`xres -d 1`, movie-play:2058).
3. Picks the player:
   - Series episodes (`.ts`, or `Series/...mkv` / `Stream Recordings/...mkv` with content type TELEVISION):
     MythTV's own player (`MFEsvc -playvideo <id> 0`), status `(MFE)`. With more episodes of that season and
     `autonextep=y`: a **season run** (below).
   - Movies and other files: the `mythavtest` wrapper (`forceexternal=y`), status `(MAV)`. Seen:
     `mythavtest -pt --geometry 1920x1080+0+0 "<path>"`, plus a spoken title and a cover-art splash.
     This includes **shows kept outside the Series and Stream Recordings folders** (Twin Peaks).
     The player's window starts hidden; once frames play the wrapper unhides it (`wmctrl -r mythavtest -b
     remove,below,add,above`, then clears both) but **never gives it the keyboard**. Over the stock MythTV menu that
     is enough. Over our home screen (a full-screen Chrome that has the keyboard) it was not: seen Dec 2026 with
     Twin Peaks, the sound played with the home screen still in front and the remote's keys going to it, while
     Close Enough (Series folder, MythTV's player, which movie-play brings in front with `winctl a Frontend`)
     worked. The 1.4.1 helper gives the player's window the keyboard after every play it starts (README,
     "Library videos in their own window"); the cause is inferred from the code (the box's check of the window
     list and the keyboard while it happens: **box**).
   - An MKV with no index ("Non-indexed MKV file") plays in `Mpv` (status `(Mpv)`): a stream recording still being
     written, one the box has not finished indexing after its timer ended, or one that was cut off (a MythTV
     restart, a closed window). Seen on the box: a recording that ended on its timer was indexed within 5 minutes
     and then played in mythavtest, `(MAV)`. mythavtest also retries in Mpv when decoding fails in the first 20 s.
4. Output mode: section 10 (library movies go to 4K at the film's frame rate when the TV offers it).
5. Restores the resume point (below) and plays.
6. On exit: `xres -lock -d 0 hd` (back to 1080p; `hd 60` only when `stickyfps` is off) and `winctl a Frontend`:
   **the MythTV window comes to the front**, over our home screen. The driver (when a video ends with the room on)
   and the UI (playlists) then ask the helper (`front`) to bring the home screen back.

The "takeover" step at movie-play:2691-2709 has three branches. `*"App: "*` (2692-2699) would run
`modbrowser stop` (which closes every Chrome, home screen included), but it **never matches on M2**: the status
line says `App open: ` or `App Recording: `, never `App: ` (code; earlier notes said it runs). MythTV playing: Alt+Home to MythTV and a 3.5 s
wait. mythavtest playing: it is stopped.

**Season run** (`autonextep=y`; code, the start seen): the same title and season from the chosen episode on, one
after the other, in MythTV's player. The run ends when the last key the box logged was Back (Escape), Exit App
(ctrl+e) or alt+Home (and neither Info nor Menu was among the last few keys), or when `mfe:play stop` is sent;
otherwise, when an episode ends, the next one starts. Safe ways out: Stop (`key.stop` sends `mfe:play stop`), Home
and Stop Playback (they kill movie-play). Back can be missed (after Menu or Info, or with another key within about a
second): then the next episode starts (**box**). `movie-play -noautonext` plays one item only: the helper's
`play <id>` (used for playlists) passes it; `open <id>`, `startover <id>` and `api://play.movies` do not.

**Stop.** `key.stop` = `mythavtest -k; modrc "mfe:play stop"`: it stops mythavtest and MythTV's player but does not
touch `Mpv` (code). `movie-play -k` is the box's own stop for all three: with no mythavtest running it sends
`mfe:play stop` and `Mpv -k`, then movie-play's normal exit (1080p, MythTV in front). Home stops it too
(`mainmenu.sh` kills mpv). 1.4.0 (ours): the helper's `stop` runs `movie-play -k` when a library video plays in Mpv
(a movie-play process, an mpv that is not the box's animation or a background encode, no mythavtest) and does
nothing otherwise. Once movie-play and its switch back to 1080p are done, it brings the home screen in front: the
status line never showed that video playing, so the driver would not notice it ended. The driver sends it next to `key.stop` for the Stop key, the Stop action and its room-off stop.
Whether it ends a real Mpv playback cleanly: **box** (runbook stage 11).

**Status line** (`state.playback` = `playback-stat.sh`; code unless marked):

| Playing | Line |
|---|---|
| nothing, or MythTV at its main menu | `Playback is stopped` (seen) |
| MythTV's player | `Playback is active (MFE)`, `Playback is paused (MFE)`, `LiveTV is active (MFE)`; in a MythTV screen with nothing playing `Video Playback is stopped (MFE)` (seen, at its list of apps) |
| mythavtest | `Video Playback is active (MAV)` (seen), `Video Playback is paused (MAV)` |
| Mpv | `Video Playback is active (Mpv)` |
| music in MythTV | `Music Playback is active (playing: Album/Song.mp3)` |
| an app in front | `Video Playback is active (App open: Netflix:0)` (seen; the web browser: `VoiceWebSearch:0`) |
| an app that records, behind MythTV | `Video Playback is stopped (App open: Netflix:0, App Recording: Netflix:0)` (seen; section 8) |

- While the player starts and exits, the line is `Video Playback is ` with no state word, for a few seconds (seen).
  The driver ignores such a line and keeps what it knew; the UI's playlist watcher counts it as "not playing".
- Pause comes from MythTV's or mythavtest's log. Apps never report pause. The real lines while MythTV, mythavtest
  or Mpv play and pause: **box**.
- **A lone Mpv playback may read `Playback is stopped`** (seen with a stand-in player): playback-stat.sh:54-58 puts
  every `/usr/bin/mpv` that is not an encoder on an "omit" list, then leaves those out. Two mpv processes (e.g. a
  spoken prompt and the video) read `active (Mpv)`. It depends on whether the box's `Mpv` wrapper (not in our copy)
  runs as `/usr/bin/mpv`: **box**. If it does, a playlist would move on (or end after 90 s) and the driver's
  room-on (default) would send Home and stop the video. So 1.4.0 asks the helper: its `rec` answer has
  `altplay=1` while a library video plays in Mpv (the same test as `stop`). The UI's playlist then waits for it, and
  room on sends no Home.
- **Once MythTV's music player has played, a recording app reads as stopped (MFE)** (code, playback-stat.sh's last
  step): when the last decoder line in the MythTV log is "Stopping decoder", every `stopped...` line becomes
  `... is stopped (MFE)`, `stopped (App open: X, App Recording: Y)` included, until music plays again. An app in
  front reads `active (App open: ...)`, which that step leaves alone. The 1.4.0 helper's `rec` answer has
  `recording=`, `appopen=1` while an app window (`/tmp/chrome.*`) is open, and `front=`: which window has the
  keyboard (`app`, `mythtv`, `home`, `player`, `other`; from `xdotool getactivewindow getwindowname`). The driver
  takes "an app is in front" from `front=` when it has one from the same poll, else from the status line. It asks
  the helper with every poll while an app is or was open, a recording runs or the line mentions one, and before
  every command that waits for a fresh answer.

**Resume points** (code; the arithmetic seen):
- At the end of a play `bookmark-manage.sh -s` saves the position into table `bookmarkdb` (type `Video`, keyed by
  `videometadata.hash`), data `mark@@@offset@@@type@@@file@@@host@@@date@@@fps@@@path@@@`. It copies the **last
  `filemarkup` row of any type** for that file name; whether a row other than the bookmark can be last: **box**.
- Restore (`bookmark-manage.sh -r`) **rewinds 240 frames** (10 s of film) and replaces the file's `filemarkup` rows
  with that one mark, where the player starts. Seen: a saved mark of 960 became 720 after a play. The 1.4.0
  library subtracts those 240 frames, so "Continue from" shows where playback really starts.
- After two plays shorter than 30 s in a row the box ignores the saved point and starts at 0.
- Items whose title/season/episode also exist as a MythTV TV recording keep their position with that recording
  (`recordedmarkup` / `filemarkup` type 2), never in `bookmarkdb`: our library shows no resume point for them.
- Personal videos and trailers are never saved. Discs use their own types and layouts; our library reads only
  `Video`.
- Start over (helper `startover <id>`) clears the item's place, then plays it like `play.movies` (a series
  episode starts a season run). The clear (`forget_position`, 1.5.0; also used by the Chew Box player when a film
  is watched to the end) deletes, all directly: the type-2 `filemarkup` rows of the file (by
  `videometadata.filename`, and by the name in its `bookmarkdb` record); the type-2 `recordedmarkup` mark of the
  TV recording whose file it is (`recorded.basename`, see the Chew Box player below), or, when the file is not on
  disk, of the one recording with its title, season and episode (none when two match); and every `bookmarkdb`
  record of its hash. Other kinds of mark stay (a recording's seek table, commercial marks, cut list). The box's
  own clear (`bookmark-manage.sh -c`) is not used: it takes the record type from the file's folder and gives up
  outside the folders it knows (the item stays in Continue Watching), leaves the `filemarkup` row behind, and
  deletes **every** `recordedmarkup` row of a recording it matches by title.

**The Chew Box player (1.5.0, ours; tested in the fake box with the real mpv, ffprobe and python3).** With the
switch on (`~/.chewbox/cbplayer`, `player on|off`, Settings > Playback; on when `/usr/bin/mpv` and python3 exist),
the helper's `open`, `startover` and `play` and the driver's Play Library Item (`ctl:open <id>`) start the box's
`/usr/bin/mpv` themselves instead of `movie-play`. MythTV's players are not used for library films and shows; the
box's files are not changed. The recording guard above still applies (`<verb>=recording`).
- **Which file:** `videometadata.filename` under `/home/mythtv/storage/Top` (links followed; `By App/<app>/...`
  and `myth://` names resolved as the library does). A disc folder or image, the box's link files, a file under
  1 MB, or one it cannot find or read go to the box's player as before (`movie-play -i <id>`; `play` adds
  `-noautonext`).
- **What it stops first:** the box's player (`movie-play -k`), an open app (`app -k`, as movie-play does on every
  play) and MythTV's player or live TV (`mfe:play stop` when the status line says `active`/`paused (MFE)`). Each puts
  the screen back on its way out, in the background (movie-play's exit: `xres -lock -d 0 hd 60` and `winctl a
  Frontend`; an app's launcher: `xres -lock 0`, and `xres hd 60` with 4K on), so the run then waits (up to 15 s) until
  no `movie-play`, `mythavtest`, `modbrowser`, `xres` or `bookmark-manage.sh` process is left before it sets the
  screen. The box's player and MythTV save their own place as they stop, so when one of them was stopped (an app
  saves nothing) the items' marks are read again: an item opened here while it plays there continues where it was
  stopped. Should the wait give up while it may still be saving, the marks are taken as not known. The recordings'
  own marks and the kept places (below) are read after the stop for the same reason; a Stop or another play that
  comes during those questions still ends the run before the screen changes.
- **Queue:** `open` and `startover` of an episode add the same title's later episodes (season, then episode; not
  category 6; at most 60; one copy per season and episode, so a `By App` copy is skipped). Two shows of one name
  stay apart when both have an online id (`inetref`; only its number counts, the part after the last `_`, since
  grabbers write one show as `tvdb_78804`, `ttvdb.py_78804` or `ttvdb4.py_78804`); a special (season 0) queues
  only the later specials. `play` (playlists) plays one item.
- **Screen rate:** `ffprobe` gives the frame rate and field order. The screen goes to 1080p at that rate with the
  box's own `xres -nowallp hd <rate>` (23.976 -> 23.98, 24, 25; 29.97 -> 59.94 and 30 -> 60, each frame twice;
  59.94 and 60 as they are; any other rate leaves the screen alone) only when it is not there already, and back
  after with `xres -nowallp` (the saved mode in `~/.xresrc`). The change is remembered in
  `~/.chewbox/player/screen.changed`, not by the run alone: after a hand-over to a film at the same rate (which
  changes nothing itself) the screen still goes back when that one ends. Interlaced files are deinterlaced. Never 4K: the encoder's 4K limit is 30 fps, and 1080p at the
  file's rate shows every frame. A screen-mode lock (section 10) makes `xres` refuse: the file then plays at the
  current rate.
- **Window and keys:** `--fs --ontop --force-window`, mpv's own key table off (`--input-default-bindings=no`) and our
  `input.conf` (README, "The Chew Box player"): the box's server types the remote's keys into the window in front,
  so they reach mpv. Volume and mute stay with the box.
- **Sound and video:** `--ao=pulse,alsa --audio-channels=stereo` through PipeWire, as the apps do (no passthrough;
  the chain is 2-channel LPCM anyway, section 10). `--hwdec=vaapi`.
- **Resume:** it starts where the box's own restore would: (mark - 240) / fps from the item's `bookmarkdb` `Video`
  record (Start over: 0). It saves on every stop in the box's own layout (`mark` = position x fps, the middle fields
  copied from the old record, or `NULL@@@2@@@` and the file by MythTV's own name for it, `videometadata.filename`, as
  the box's save takes it from `filemarkup`; the path last; host `devhostname`, the file's fps), so the box's player
  resumes there too. The new record goes in first and only then the older ones go, so a write that fails leaves
  the last place. A path the database's `utf8` (3 bytes a character) cannot hold (not UTF-8, or emoji) is written
  as MythTV's name instead (an insert with it would fail outright). **A show that is a MythTV TV recording** (the
  library's file is a link to the recording's own file: `recorded.basename` is the played file's name, which is how
  the box's `manage-recordings.sh` mirrors recordings into the library) starts from the recording's own mark
  (`recordedmarkup` type 2, mark / fps, no step back, as movie-play's `dvr2vid` restores it) when it has one, and its
  place is saved there too (as `vid2dvr` writes it; not past the column's limit) as well as in `bookmarkdb` (for
  Continue Watching). If the question about recordings gets no answer as the play starts, the list says `?` and each
  save asks by the file's name (else an old mark would win at the next play). A record equal to the new one (the same
  mark, minute and rate: a save that went partly through and was tried again) is not added twice; the box's own
  restore reads every record and would choke on two. The box's own player matches recordings by title, season and episode instead (`LIMIT 1`):
  unnumbered recordings and films of one name would share a mark, so the Chew Box player goes by the file. Stopped
  within the last minute or the last 5 %, whichever is longer (at most the last quarter of a short clip), or played
  to the end: the mark is cleared as by Start over. Stopped in the first 30 s: the old mark is kept. Page Down/Up
  (the next or previous episode) keeps each episode's own place: mpv 0.33 and later name the entry in their
  `start-file` and `end-file` messages, and the watcher goes by those, not by `playlist-pos` (which is what was asked
  for: it changes before the old entry ends, and two Page Downs handled at once skip an entry that never starts). An
  mpv that names no entries is followed by `playlist-pos`, the new entry taken over at the old one's end.
- **The database not answering** (each question has a time limit, section 11): a place it did not take waits in
  `~/.chewbox/player/keep` (one line each, the newest of an item only, the last 30 at most) until it answers again.
  It is where the item's next play starts (nothing is written for that: the play does not wait), and it goes in at
  the end of a later play (once the screen and the home screen are back) and at boot, each time only after a short
  question (`select 1`, 3 s) is answered: an outage costs no tries. The first one the database still does not take
  ends that round (it is tried three times in all, then given up, in the log); so does a play or a Stop asked for
  meanwhile, after the one in hand: the rest wait, untried. A run replaced by a newer play does not try them (the
  newer one waits for its lock). A newer place of the same item, saved or cleared, replaces it; Start over drops it.
  Each kept place carries the marks its play found (the box's bookmark, and a recording's own mark): it is used
  and written only while the item's marks are still those, or already show the place itself (a save that went
  partly in). Else another player saved a newer mark meanwhile (the box's player; MythTV's Recordings for a
  recording) and the kept place is dropped, in the log, rather than written over it. A mark a play could not read
  (its question got no answer) stays "not known" with the place and is not compared. A play whose item can't be
  looked up (after one longer try) is not started, and not handed to the box's player either.
- **Home and Stop:** the box's Home (`mainmenu.sh`) kills every process whose `ps ax | colrm 200` line matches
  `mpv ` or ends in `mpv`, so it ends ours too (intended). The run (`bash chewbox-ctl.sh player-run ...`) and its
  watcher (`python3 -`) never have `mpv ` in their command lines, so they survive it and save; the watcher writes
  the position every 2 s (`~/.chewbox/player/pos`), so a kill loses at most that. `key.stop` does not touch mpv
  (above); the helper's `stop` (which the driver sends with it) asks mpv to quit over its socket. The driver
  (1.5.0) sends the helper's `stop` before every Home as well: ours then saves and ends itself, and a play still
  getting ready (no mpv yet for Home to kill) is called off instead of starting over the home screen. Known
  limit: the box's own Home pressed in those few seconds (not through Control4) is not heard by the helper, so the
  film still starts; Stop or Home again ends it. (Hearing it would mean a change to the Home hook in the box's
  `mainmenu.sh`.)
- **Status line and Control4:** a lone `/usr/bin/mpv` reads `Playback is stopped`; the helper's `rec` answers
  `altplay=1` while ours plays (playlists wait for it) and `cbplay=playing`, `paused` (the watcher keeps
  `~/.chewbox/player/paused` while mpv is paused), `busy` (getting ready, or saving after) or empty. While the room
  is on the driver asks `rec` with every poll the line says stopped, and takes `cbplay` as the state (engine `CB`):
  PLAYBACK_STATE, the Playback Started/Paused/Stopped events, the status text and the `Playing:` key bindings follow
  a film in our player, also one started on the home screen. The box types the same Ctrl+P toggle for Play, Pause
  and Play/Pause, and OK toggles too, so Control4's Play and Pause go through the helper's `player play` /
  `player pause` instead, which set mpv playing or paused outright (`play=chewbox|none`): Play stays Play whatever
  OK did since the last poll. After OK or Play/Pause in our player the driver asks again within a second. One poll
  runs at a time, up to the helper's answer, so an older state never lands after a newer one. A `rec` answer missed
  once (slow or lost) keeps the last state, so a film does not read Stopped then Started; missed twice in a row,
  it is dropped.
- **Apps and MythTV screens:** neither the box's app launcher (`app -k` kills Chrome only; modbrowser's
  `nkill -f "mpv --fs --ontop"` does not match our command line) nor MythTV's screens end our player, which stays on
  top with its sound. So the driver sends the helper's `player stop` (ours only; `stop=chewbox|none`) before Launch
  App, the web browser, MythTV Recordings and Search, Restart MythTV and Stop Playback, in the order of its
  requests. It marks the end as a hand-over (`want` = `handoff`): the run still saves and puts the screen's rate
  back, but leaves the front to what Control4 opens next (the app, MythTV's Recordings or its search prompt), which
  lands well before the run's end. Stop and Home (`stop`) still bring the home screen back; no run brings it over an
  app that has the keyboard. A run still getting ready when the stop comes closes nothing (no `movie-play -k`,
  `app -k` or MythTV stop: each is checked just before), so the app Control4 opens next stays open.
- **A play that can't start** (mpv exits with its error 1 or 2 having played nothing, the item not found, the
  database not answering): an eight-second message on the TV the box's way (`modmsg -subsys "Chew Box player"`), as
  the box's player shows "Invalid or missing video content". After mpv's error it comes once the screen rate and
  the home screen are back (the TV is dark for a few seconds while the rate changes).
- **One at a time:** a new play replaces the one playing (its place saved): the run holds `~/.chewbox/player/run.lock`
  on its own descriptor only (nothing it starts inherits it: the box's player, `xres` and their background helpers
  would otherwise hold it); the next asks mpv to quit, then TERM after 10 s, KILL after 20 s. A run that is replaced
  while it waits leaves at once and never ends a newer play's mpv. A play that is replaced before it starts never
  opens a window. Positions left by a run that died are saved by the next run or at boot (`boot`) when the
  database answers, else kept as above.
- **Files:** `~/.chewbox/player/` (`list`, `pos`, `want` (the run's token, `stop` or `handoff`), `run.pid`,
  `mpv.pid`, `ipc.sock`, `paused`,
  `screen.changed`, `keep`, `conf/input.conf`); log
  `~/.chewbox/player.log` (the last 300 lines). `player check` prints the switch, mpv's version, python3, ffprobe,
  the PipeWire default sink, the screen mode and the last log lines.
- **Box (to confirm, runbook stage 5b):** the box's mpv version accepts every option (0.37 tested); sound through
  `pulse`; VAAPI decode; `xres` changes and restores the rate; mpv gets the keyboard over the home screen; the
  Control4 status follows a film (playing, paused, stopped); the failure message shows.
- **Tests:** `chew-box/test/test_player.sh` (real mpv, fakes for the box), `chew-box/test/test_sql.sh` (every
  database statement of the player on a real MariaDB with MythTV's tables, where `mariadbd` is installed).

## 8. Recording (stream apps)

**The recorder on this M2 is `gpu-screen-recorder`**, driven by `modbrowser`. The older `srecord.sh` /
SimpleScreenRecorder path is dead on this build.

What a recording is (seen): `timeout <min>m /tmp/gsr-record.<App><n> -w <window> -c matroska -q very_high -k hevc
-ac aac -f 30 -cursor no -cr full -o "<file>" -a SRecord<App><n>.monitor`. HEVC + AAC in MKV, 30 fps by default
(`srecqual` 0-8: ultra/very_high/high at 60/30/23.98 fps; read at app launch). Audio: the app's sound is moved into a
private null sink `SRecord<App><n>`, so **the room goes silent while recording**; 2 or 6 channels depending on what
Chrome outputs. Max 3 recordings. Refused with no sound from the app, or no connected HDMI output.

**When the recording starts the box puts MythTV in front** (seen on the box, Dec 4 2026; code `startrec`: `winctl f
Frontend; winctl b -w <app window>`): MythTV comes up at its list of apps (`stream_services.xml`) with the keyboard
focus, and the app records behind it (gpu-screen-recorder captures the covered window: the file was whole). Then the
box's launcher exits, key watcher included. So **the remote's keys reach MythTV, not the recorded app**, and the
status line reads `Video Playback is stopped (App open: Netflix:0, App Recording: Netflix:0)`. To the person in the
room the app seems to close when the recording starts. Earlier notes (from the fake box) said the app stays in
front with the focus: wrong on the real box.

The stop timer is an `at` job set to the minute: it fires at hh:mm:00 of start + duration, so a recording is short
by the seconds past the minute it started (seen: "5" started at 19:41:51, stopped at 19:46:00, 4 min 8 s of video).
Ask for one minute more than needed.

Two ways to start:
1. **Interactive** (`key.streamrecord`, ctrl+r): the box's dialogs. Seen, for Netflix:
   `Click OK to start recording ...` [OK] [Edit] → (Edit) title list / new title → category (Movie, Misc, Season 1-9)
   → episode → duration → toast "Stream Recording Started".
   - **OK on the first dialog fails and closes every Chrome, our home screen included** (Netflix, Hulu, Tubi: no
     file name is set unless the app's page metadata was read, which never happens because of a box bug: the
     debugging port is lost). Press **Edit**. The 1.4.0 keep-alive loop starts the home screen again once nothing
     plays.
   - **Duration "1" means one hour**; 2..55 are minutes ("Input H:MM" with `0:01` gives one minute).
   - The Edit path files correctly: `Stream Recordings/<Title>/Season 01/<Title> S01E02.mkv`, a library row with
     season, episode, TELEVISION, category 9. Same title again gets a numeric prefix; nothing is overwritten.
   - Once the recording starts, the launcher's own key watcher exits (seen).
2. **Scripted**: `modbrowser -n <App>:<n> rec "<title>" <season> <episode> <minutes>` (no dialogs, returns in ~2 s).
   - File is always `Stream Recordings/<title>.mkv`: no Season folder; **the same title overwrites the earlier file**.
   - Season/episode reach the library only if the title itself contains `S01E02`; category is inherited from the
     app's previous recording.
   - Sends 4 Left keys first ("rewind"); for apps with click coordinates they become 4 Back clicks.

How it ends (seen):
- **Timer** (seen on the box): the `at` job runs `gsr-monitor.<App><n> appexit` ("'at' timeout reached => exiting
  app"): the recorder stops, the box closes the app, the sound comes back to the room, and the file is indexed in the
  background ("Indexing ... (in bg)"): length stored, seeking works, the library lists it, and it plays in
  mythavtest. MythTV stays at its list of apps: `Video Playback is stopped (MFE)`. (In the fake box, which ran no
  `at` jobs, only the recorder stopped and the app stayed open and silent: that was the simulation.) The screen-mode
  lock the recording set stays behind (seen; section 10).
- `modbrowser -n <App>:<n> stop` stops and post-processes, but **also kills every Chrome** (our home screen and any other
  app) and fails silently if the box already lost the recorder's pid.
- Closing the app (play.stop, `app -k`, launching another app, ctrl+e "Yes" with a stale recorder pid) kills the
  window but the recorder keeps running on a dead window until its timer; the room stays silent; the status line
  forgets it. A library play does the same (its `app -k`, section 7). Home alone closes nothing while a recorder
  runs (section 4).
- Launching the same app again offers "Open New Instance", which **kills the recording**.

Status line problems (seen): `App Recording:` appears for any app that **ever** recorded in this session (stale state
file), names only the last app, and misses recorders whose window closed. The reliable test is the process list:
`timeout <n>m /tmp/gsr-record.<App><n> ... -o <file>` (one per recording; carries app, duration, file, elapsed time).

Library: the row is inserted when recording starts (file still 0 bytes). The interactive (Edit) path files it
correctly from the start. In the fake box nothing looked the file up again afterwards (`dovidscan` never ran). On
the real box the file was indexed at the timer's end (above), and MythTV's video list showed "scanning" for a while
before it played; whether art and metadata get added later: **box**.

**MythTV restarted at a recording's start** (seen once, Dec 4 2026; cause unknown, the owner has seen such restarts
before): 9 s after a 60-minute Netflix recording started, MythTV quit with nothing in its log (no crash, no
signal). The box's start-up loop started it again, and its start-up script, as at every start, closed every Chrome
window: it means to spare the one recording, but the app and the recorder went too, leaving a 0-byte file. A second
recording right after worked. If it happens again, the frontend-restart capture in
`docs/CHEW-BOX-INVESTIGATE-TONIGHT.md` (section E) collects the logs that would show why.

What 1.4.0 does about all this (ours):
- `chewbox-ctl.sh rec` lists recordings from the process list: `recording=<App>:<n>[,...]` (empty when none) and one
  `rec=<App>:<n>|<seconds running>|<length>|<file>` line each, plus `altplay=` (a library video in Mpv or the Chew Box
  player, section 7), `cbplay=` (the Chew Box player's own state, section 7) and `appopen=` (an app window is open). The driver and the UI use it, not the status line. Without the 1.4.0
  helper the driver refuses nothing and holds back no key.
- While a recording runs, these are refused: opening an app (driver Launch App, UI tiles), the web browser
  (driver Run Action "Web Browser", the UI's Web button), library play (driver Play Library Item; helper `play`, `open`, `startover`)
  and the driver's Stop Playback. The driver fires
  *Refused While Recording*. Exit App is still sent, but once the recording has started the launcher that would
  ask "stop and exit?" has exited (seen) and the key reaches MythTV: the box offers no early stop, a recording ends
  on its timer.
- Keys: while a recording runs behind MythTV the driver sends every key (they reach MythTV's menus) and uses the
  Menus key bindings. The keys that would act on a recording (Left/Right, Scan, Page, Skip, Play, Pause, Stop) are
  held back only while the helper says an app window has the keyboard (`front=app`): a recorded app brought back in
  front.
- Room off asks the helper first: it leaves a running recording alone, and closes an app still open after its
  recording ended (the box normally closes it itself at the timer).
- The installer does not reload the home screen while a recording runs.

## 9. The library database and artwork

- Library = MythTV table `videometadata` in database `mythconverg`. `filename` is relative to
  `/home/mythtv/storage/Top`; `coverfile`/`fanart` are bare names inside `/home/mythtv/storage/video-metadata`,
  served at `http://box:6555/video-metadata/<coverfile>`.
- Categories: 1 movie, 3 DVD, 4 video file, 5 Blu-ray, 6 trailer, 7 personal, 8 stream recording, 9 series,
  10 UHD, 11-14 3D. `contenttype` MOVIE / TELEVISION / HOMEVIDEO.
- **`hash` is the stable identity; `intid` is not.** A library reset truncates the table and restarts ids at 1;
  trailers are purged monthly. Resume points, edits and groups key on `hash`.
- Extra rows that are not titles: bookmark objects (`<file>.bookmark:N.bm`, title `Title:N`), video links,
  DVR mirrors under `Series/DVR/`, trailers, personal videos. The helper's `library` leaves out trailers and
  bookmark objects and gives each row its category, content type and hash.
- Missing-art markers: `''`, `DEFAULT`, `FAIL1`..`FAIL3` (fanart `FAIL1FA`..). `FAILn` are real files that copy the
  vendor's default cover.
- Metadata comes from TMDB (`tmdb-search.sh`, `manage-videos.sh`). `processed=1` doubles as an edit lock. Edits
  survive rescans only if saved with `video-edit-item.sh -s <intid>`.
- The `Mysql` wrapper: rewrites ` v ` to ` videometadata ` (never use `v` as an alias), **waits while any other
  query runs** (no limit; `-f` skips the wait, `-to <s>` caps the client), and can restart MariaDB after a
  temp-table error. `manage-db.sh` can roll the whole database back to a snapshot.
- **Seen Dec 2026: the wait never ends when a connection is stuck.** Two MythTV connections sat in command `Killed`
  (they never went away). Every `Mysql` call then waited forever: thousands of waiting processes, a load of 388,
  `sudo`, `ps` and `pgrep` hanging, all 20 threads of the :6555 server busy (the Control4 driver showed the box
  offline), MythTV's frontend not started. Only a reboot (`sudo reboot`; `systemctl reboot` asks for root's
  password) cleared it. What leaves a connection in `Killed` is unknown. Since 1.4.1 the helper calls the wrapper
  with `-f` and a time limit, so it never joins such a pile-up, and `chewbox-ctl.sh health` shows one
  (`dbwaiting=`, `dbkilled=`).

## 10. Display and audio

- Desktop 1920x1080 @ 60 Hz, 10-bit colour.
- **The video chain (Dec 2026):** the box's HDMI goes into one of the four inputs of a Just Add Power Ultra (3G)
  **747POE** rack encoder ("four 707POE encoders in one"), over the network to a Just Add Power receiver at the TV.
  From its spec sheet (Jan-26): maximum input 4096x2160 60 fps 4:2:0 8-bit, 4K 30 fps 4:4:4 8-bit or 4:2:0 12-bit,
  2560x1440 60, 1920x1080 120, 1920x1080 60 4:4:4 12-bit; **maximum output 4096x2160 30 fps 4:4:4 8-bit**; HDCP 2.2;
  SDR, HDR10, HLG; all audio formats; EDID Default, Built-in, Custom or Captured; "visually lossless" compression,
  50-300 Mbps on average. The 3G planning guide: 3G receivers have a scaler ("Watch 1080p sources in 4K with
  built-in scaler on 3G Receivers"); the 1080p-only 2GΩ/3G receivers "cannot scale 4K sources to 1080p". So
  **4K stops at 30 frames a second here, and 1080p60 is the chain's best smooth mode.**
- The EDID the box sees is the encoder's own: "3G Ultra TX" (maker `JUS`; Xfce calls it "Arcus Technology Ltd"),
  preferred **3840x2160 @ 30** (297 MHz), 24-75 Hz, at most 300 MHz, no deep colour; 1080p at 60, 50, 59.94, 24 and
  23.98, 2160p at 24, 25 and 30. With no deep colour in the EDID, the 10-bit desktop goes out as 8-bit.
- **Rate changes pass:** tested Dec 2026 on the right input, 23.98 Hz showed normally and 59.94 Hz after a few
  seconds of black while the chain re-synced. (An evening's "no picture" that looked like a rate or HDCP problem
  was the box plugged into the wrong Just Add Power input.)
- `xinitcmds.sh` (X start-up) turns HDMI `Content Protection` on, `HDCP Type1`, every time X starts; the encoder is
  HDCP 2.2, so that is fine. Its 60 Hz check (line 42) is flawed: every rate is on one line of `xrandr`.
- **At boot and when the encoder's link comes back (hotplug), `xres` restores the mode from `~/.xresrc`** (seen: it
  set 24 Hz at 22:05:55 and 22:17:52 while `~/.xresrc` said `fps=24.00`, left there by `stickyfps`). `xres` picks the
  nearest rate on offer (30 at 1080p becomes 24.00) and writes its last command to `/tmp/.xrandr`. `xres -lock off`
  has a bug (it goes on to restore a mode); remove `/tmp/.xrandrlock.0` instead.
- **Settings for this chain (Dec 2026 plan; box settings tool `settings -set`, copy saved first):**
  `fixedresfps` off (library videos play at their own rate: 23.98 for film), `stickyfps=n` (menus and the home
  screen go back to 60 Hz after every video, and 24 Hz is no longer saved as the start-up rate), `switch4k=n` (no
  upscaling of every video to 4K: 4K caps at 30 fps, so 60 fps TV would lose half its frames; the receiver or TV
  scales), `mpswitch4k=y` (real 4K films, 24 fps, stay 4K), `stswitch4k=n`, `mfegui4k=n`, `~/.xresrc fps=60.00`.
  **Trap in `settings -set`:** for a `~/.scripts.cfg` value it keeps only the lines that do not contain
  `<name>=` anywhere (`grep -v "$setval="`), then appends the new line. So `settings -set switch4k=n` also deletes
  the `mpswitch4k` and `stswitch4k` lines, and the rebuild that follows writes them back empty (it has no default
  for them; empty `mpswitch4k` is not `y`). Set `switch4k` first, then `mpswitch4k` and `stswitch4k` again (each
  of those only matches itself). The rebuild also runs `sudo`, so it may ask for mythtv's password. Commands:
  runbook, "Always available".
- **Applied on the box, 6 Dec 2026** (copies in `~/chewbox/backup/*.before-display-plan`). Before: `fixedresfps="y"`
  (rate switching off, probably set the day before), `stickyfps="y"`, `switch4k="y"`, `mpswitch4k="y"`,
  `stswitch4k="n"`, `mfegui4k="n"`, `srecqual=""` (apps open at 60), `~/.xresrc fps=24.00`. After: as planned, all six
  checked, `fps=60.00`.
- **Sound (6 Dec 2026):** the sound server is **PipeWire** (`pactl` says so; no `pulseaudio` process), and it holds the
  HDMI device open all the time (`/dev/snd/pcmC1D3p held by: pipewire`). The apps and MythTV's own player go through it.
  The film player's wrapper (`mythavtest`) does not: on an M2 with `passthru=""` it takes the passthrough path, writes
  `AudioOutputDevice=ALSA:hdmi:CARD=PCH,DEV=0` to the database and opens that device directly (`pasuspender` only
  when a `pulseaudio` process exists, so never here). The open fails, `ALSA: snd_pcm_open(...): Device or resource
  busy`, and MythTV logs `Disabling Audio, reason is: AudioOutput has not been successfully configured` (the dialog
  on the TV). The database has every passthrough flag at 0 and `MaxChannels=2`; the encoder's ELD offers LPCM,
  2 channels, 48 kHz only (so the whole chain is stereo PCM, whatever the box is told). Fix: `chewbox-ctl.sh
  audioshare on` (helper 1.4.4) redefines the `hdmi` ALSA device in `~/.asoundrc` as the PipeWire plugin, which
  the box has (`libasound_module_pcm_pipewire.so`, `/etc/alsa/conf.d/99-pipewire-default.conf`).
  **Withdrawn the same night:** PipeWire opens its HDMI sink by the name `hdmi:...` too and reads the same
  `~/.asoundrc`, so it looped into itself and hung (`pactl get-default-sink` never answered, mpv and the film player
  stalled at start). Never redefine `hdmi` for this user. Also tried: the wizard's "PCM (Forced)" (`audio-setup.sh
  pcmf`, `passthru="n"`): the film player still opened `hdmi:CARD=PCH,DEV=0` directly. mpv with `--ao=null` played
  the same file smoothly at 1080p60 with VAAPI. Direction: Chew Box's own player on mpv (roadmap).
- **Rate rule (6 Dec 2026):** `movie-play` picks the rate by folder: `Stream Recordings`, `Trailers`, `Series` get
  1080p60, DVDs 59.94, everything else the default 23.97; only the 4K path (`use4k=y`) uses the measured
  `vidfps`. A stream recording added to the movie library is a link in `Top/Movies` to the file in `Stream
  Recordings`, and `dirname` sees `Movies`: a 30 fps recording then plays at 23.98 Hz (skipped frames). With
  `switch4k=y` it plays at 2160p30 (the JAP's 4K limit), so `switch4k` was set back to `y` on the box; the
  proper rule (measured rate for every library video) is a roadmap item.
  Streaming apps ask for their own rate when they open (`xres $appfps`, modbrowser:2797): 60, or 23.98 when the
  stream-recording quality `srecqual` is 6, 7 or 8. Which of these the box actually runs at while an app streams:
  **box**.
- **This M2 switches library movies to 4K itself** (`switch4k=y`, until the plan above): every library movie, not only UHD ones, plays at
  3840x2160 and the film's frame rate when the TV offers a 4K mode (code). DVDs (1080p, 59.94), stream recordings,
  series and trailers (1080p, 60) stay at 1080p. Apps stay at 1080p (`stswitch4k=n`). Which modes the TV offers:
  **box**.
- After playback the box goes back to 1080p. It returns to 60 Hz only when `stickyfps` is off; this box has
  `stickyfps=y`, so the desktop and our home screen keep the film's rate (e.g. 24 Hz) afterwards (code; what the
  home screen really runs at after a movie: **box**).
- Model table (`hwconfig`): boards NUC11PABi5 and Z690I A ULTRA PLUS D4 are "M2", so the GPU is an Intel Iris Xe or
  UHD 7xx: both decode HEVC/VP9/AV1 and encode HEVC in hardware (to confirm with `vainfo`: **box**). The "no HEVC"
  limit in old notes belongs to the Mx1.
- Playback profiles: `mythconverg-vpp.sh -init` **drops and recreates** `displayprofiles` (upscaler `bilinear`) at
  every frontend start-up, in the background. Our Upscaler setting is put back by the keep-alive loop within two
  minutes (section 12). Legal upscalers: `bilinear`, `bicubic`. The upscaler matters for DVDs, lower-resolution
  files and 1080p movies shown at 4K; not for 1080p stream recordings or series (1080p out).
- A screen-mode lock (`/tmp/.xrandrlock.<display>`) is set when a stream recording starts (`xres -lock 1`,
  modbrowser:1109; nothing else sets it) and removed by the app's launcher when it exits with no recorder left
  (code). A recording started with the Record dialogs outlives its launcher, so one that ends on its timer leaves the
  lock behind, as does an app that died or one closed while another records. It stops library videos from
  switching to 4K or to their frame rate. The box clears a stale one only when no Chrome runs at all, and our home
  screen always is one. 1.4.0 clears it once no recorder runs (section 12).
- Sound server: PipeWire (pulse-compatible). Library playback and MythTV use HDMI passthrough (`passthru=""` = auto =
  passthrough) under `pasuspender`; apps play PCM through PipeWire. The Chew Box player (1.5.0, section 7) plays
  stereo PCM through PipeWire too.
- The box never blanks its output (DPMS off). A TV in standby may or may not count as "connected" (**box**); recording
  refuses to start without a connected output.
- Volume belongs to the AVR; the box's own `vol+` has no ceiling.

## 11. Popups, dialogs, global shortcuts

- Vendor toasts (`modmsg`) are dropped during playback but **not** over our home screen (it only counts Chrome
  windows whose command line contains `streamaccts`). `netcheck.sh` shows internet-loss and setup-wizard popups.
- `ModDialog.py` dialogs are modal, frameless and always on top; the answer is the last stdout line, the exit code
  is always 0.
- XFCE global shortcuts are active even in the box's locked mode: **Alt+6 restart, Alt+F6 power off, Alt+8
  restart services**, Alt+9 setup, Alt+4 network reset, F12 system info. No page can intercept them.
- Spoken prompts (`speech=y`) play through `pasuspender`, which suspends the default (HDMI) sink while speaking
  (code). The box's recorder speaks without it, and the vendor's own note says a recording's private sink is not
  affected; the real effect of a prompt during a recording is **box**.

## 12. Our files on the box, and what keeps them working (1.4.0)

Everything in this section is our own code (ours), tested in the fake box.

| Our piece | Where | What could undo it, and what 1.4.0 does |
|---|---|---|
| Helper, launcher, hook script, investigation, diagnostics | `/home/mythtv/chewbox/bin` | Our own folder. `~/bin` **is** `/opt/System/bin`, the vendor's folder: versions 1.3.0 and older put copies there. The installer moves the ones that are ours into `/home/mythtv/braun.prev-<date>/old-bin`. |
| Home screen (web page, poster thumbnails) | `/home/mythtv/braun` (`thumbs/` inside) | - |
| `/.t/htsrv/braun` link (page at `http://<box>:6555/braun/`) | box docroot | Wiped whenever the API server restarts. The keep-alive loop re-creates it within 10 s. |
| Saved settings and state | `/home/mythtv/.chewbox` | Upscaler and performance choices, Home hook state and the path of its backup, locks, `kiosk-off`. |
| Start at login | `~/.config/autostart/braun-home.desktop` runs `braun-launch.sh` | The box hides 13 known autostart entries at X start; ours is not one. An older entry for `braun-launch.sh` is moved into the backup folder, so the launcher never starts twice. |
| Home screen's Chrome profile | `/home/mythtv/.config/braun-kiosk` | Was `/tmp/braun-kiosk`, emptied at boot (**box** to confirm /tmp). The installer and launcher copy an old one once. |
| Home hook | inside `/opt/System/bin/mainmenu.sh`; the box's copy saved as `/home/mythtv/chewbox/backup/mainmenu.sh.stock-<md5>` | A separate, optional step: `bash ~/chewbox/bin/apply-braun-hook.sh` (`--check` first, `--undo` puts the box's copy back). A vendor update can bring back a stock copy: once the hook was applied, the keep-alive loop adds it again if it recognises the new copy (checked every 10 minutes). |
| Upscaler | MythTV `displayprofiles` | Every MythTV start rebuilds the profiles as `bilinear`. The loop (every 2 minutes) and the helper's `status` put a saved "on" back, never while the box is rebuilding them. |
| Home screen in front | - | The MythTV window appears late at boot and after every MythTV restart. The launcher keeps the home screen on top for ~30 s after its window appears; the loop brings it back once when a new MythTV window covers it, nothing plays and MythTV is at its main menu (it watches for ~80 s). Neither pulls it in front while the box says MythTV's own player or its music plays. |
| Home screen running | - | Closed by Home without the hook, by a box tool that closes every Chrome (`chrome -k`, `modbrowser stop`, Record "OK"), or by a crash. The loop starts it again when nothing plays and MythTV is at its main menu (where Home leaves it; not over one of its screens in use): at most once in 5 minutes, only after it has run once, never while `~/.chewbox/kiosk-off` exists (touch that file to keep it closed on purpose, remove it to go back). |
| Screen-mode lock | `/tmp/.xrandrlock.<display>` | The loop (every minute), `status` and `boot` remove a lock older than a minute when no recorder runs (the launcher's own rule). |
| Previous version | `/home/mythtv/braun.prev-<date>` | Old UI files, old scripts, old autostart entry, `old-bin/`. Never overwritten. |
| Chew Box player (1.5.0) | `/home/mythtv/.chewbox/player/`, `~/.chewbox/player.log`, switch `~/.chewbox/cbplayer` | Uses the box's own `/usr/bin/mpv`; nothing is installed. Home kills mpv: the run saves the position (section 7). `player off` hands every film and show back to the box's player. |

The keep-alive loop is `chewbox-ctl.sh watch`. `braun-launch.sh` starts it at login and the installer starts it too;
one copy only (lock `~/.chewbox/watch.lock`); it wakes every 10 s.

Undo 1.4.0: copy the files back from `/home/mythtv/braun.prev-<date>`, remove
`~/.config/autostart/braun-home.desktop`, run `bash ~/chewbox/bin/apply-braun-hook.sh --undo`, stop
`chewbox-ctl.sh watch`. Restart the box with `/opt/System/bin/boot r`.

Commands we never call: `modbrowser stop|kill|0|-k`, `app -setXY`, `chrome -k`, `boot userreset`,
`boot systemreset`, `manage-db.sh` (no args), `videoscan.sh -c`, `manage-videos.sh rstdb*`, `music-ctl.sh delplfiles`,
`modmsg -r`, anything sent to port 6550 directly. (The hooked `mainmenu.sh` still runs the box's own `chrome -k` when no home screen
is running, as stock.)

## 13. Open questions only the real box answers

Merged from all notes, duplicates removed. "inv. N" = section N of `chewbox-investigate.sh`; "runbook" = a check in
`docs/CHEW-BOX-HOME-RUNBOOK.md`.

**Answered on the box** (the investigation of Dec 4 2026: idle, movie, browser, app, recording, after, mpv, tvoff):
- Where keys go during a recording: MythTV is in front with the focus, the app records behind it (section 8).
- The recording window is titled `Netflix0 - Google Chrome`; with the app in front it read `Netflix - Google Chrome`.
- `atd` runs and the stop job fires as mythtv; the timer ends the recording cleanly: app closed, sound back, file
  indexed and seekable (section 8). The file: HEVC 1080p30 10-bit, AAC stereo 48 kHz, about 1.4 Mbit/s.
- One recording: load about 4.7 on the 4 threads, graphics render engine about 40 %.
- A screen-mode lock is left behind after a timer end (1.4.0's helper clears it).
- With Just Add Power between the box and the TVs, turning the TVs off changes nothing the box can see: HDMI stays
  connected, so recording works with the TVs off. (A TV wired straight to the box: still open.)
- Status lines seen: section 7's table. mythavtest playing: `Video Playback is active (MAV)`, MythTV's location
  `Watching Video (mythavtest)`; Stop on the box's remote returned to MythTV's details screen for the video.
- `/home/mythtv/bin` is a link to `/opt/System/bin` (inv. 3); the live `mainmenu.sh` is unedited but a **newer**
  stock version than the hook knows (md5 b092294500d2, package mms-scripts 5.0.257, 3802 bytes): its line reads
  `  1) chrome -k live >/dev/null;;` where the older one had `  1) chrome -k >/dev/null;;`. The box's `chrome`
  script: `-k live` closes, with `winctl k`, each app window listed in a `/tmp/.srecvars.*` file whose recorder is
  not running, then `nkill /tmp/.chrome/chrome` (the box's own browser, run from its copy of Chrome in
  `/tmp/.chrome`). The home screen runs from `/opt/google/chrome`, so Home no longer closes it, but MythTV is left
  in front. The hook (still v2) knows both versions. The vendor updater is configured (pacman repo and cron).
- The box's app list (`get.apps:video`) answered with its manifest name and no apps; the driver's Launch App then
  offers a standard list.

**Install, files, updates**
- Is `/home/mythtv/bin` a link to `/opt/System/bin` on this unit, and may mythtv write there? (1.4.0 only needs it
  to move old copies out.) inv. 3.
- Is the vendor updater live: root cron entry for `mod-auto-update.sh`, `[mod-prop]` in `/etc/pacman.conf`,
  `/.t/mod-update.log`, which package owns `mainmenu.sh`? inv. 2.
- Is `/tmp` emptied at boot, and does `/.t` survive a reboot (recording title history, state files)? inv. 3.
- Did earlier plain reboots count as unsafe and trigger a database repair (`grep -c 'not shutdown safely'
  /.t/ms1.log`)? inv. 6.
- Does `pidof httpsrv` match anything (decides whether a dead API server is restarted)? How often does the API
  server restart mid-session? (`/.t/httpsrv.log` is rewritten at each start: its first line gives only the last
  start time.)
- Could the vendor autostart/config tarballs untarred at X start overwrite a file named like ours?
- Do stock apps' hide flags and order survive a reboot (`add-stream-svc.sh -upd` runs at every start)? Does
  `~/.streamaccts/.stream-services` exist (custom apps reachable through the API)?

**Home button, home screen, windows**
- Why does `get.apps:video` list no apps (`app -l -json -type video` skips launchers without a logo in its icon
  map)? `curl -s --data-urlencode "cmd=api://get.apps:video" http://localhost:6555/ | head -c 600`.
- What does `key p 110 Home` (a stock line the hook attaches to) do: does the home screen receive a Home key on
  every Home press?
- Reply time of Home and Stop Playback with spoken prompts on (a prompt can hold the reply; seen only with a
  stand-in).
- Which desktop the home screen lives on while playback runs on desktop 1; who is in front ~5 s after an app's
  first launch; does an app window stay full screen after the box's `winctl s`?
- Are box dialogs and toasts visible and usable over the full-screen home screen and over an app?
- Does the stock home page inside MythTV keep using CPU/GPU while ours covers it?

**Keys and remote**
- Contents of `/.t/.xbindkeysrc`: are ctrl+p, ctrl+n, ctrl+g, arrows or Page keys grabbed by the remote bindings?
- The Chrome template's key settings: in an app, does ctrl+p do nothing (not Print), Escape go back, ctrl+r leave the
  page alone? runbook.
- `xdotool version`: do `mousemove null ...` and `mousemove click ...` fail the same way on the box? That decides
  whether Left/Right in Netflix, Amazon, NFL, Plex and Pause in Disney+, Paramount+, Apple TV+, Discovery+, Plex do
  anything beyond the key itself.
- What Left/Right really do on the sites: YouTube/Max (does Back leave the video?), Hulu/Disney+ (does the click plus
  double click pause or change full screen?), Netflix (arrow only). runbook.
- Do Pause, Play and Stop do anything on Disney+, Paramount+, Apple TV+, Discovery+ and Plex? runbook.
- Does a Page Up/Down zoom stay for the app's next launch? runbook.
- Timing of the Alt race on the real hardware (test with a harmless digit such as 1, never 6), and the active XFCE
  shortcut list (`xfconf-query -c xfce4-keyboard-shortcuts -l -v`). inv. 6.
- Chrome `--kiosk`: does ctrl+n open a second window; where does Tab move the focus?
- X auto-repeat (`xset q`) for press-and-hold requests.
- Do `key.chan+/-` and the `mfe:play stop` of `key.stop` reach MythTV (through modrc and port 6550)? What line does
  modrc write to `/.t/modrcsvr.log` for `mfe:play stop` (a season run stops on it)?
- Are keys sent through the API logged by the box's key logger on the real box (expected yes, seen in the fake box),
  and is `/.t/.kbdinput` (read by movie-play and mythavtest) the same file as `/.t/.kbdinput.0`? This decides
  whether Back ends a season run.
- Does the M2 remote have letter keys (typing in the web browser)?
- Would a page-level `video.pause()` through Chrome's debugging port work on each real player (a discrete pause,
  later)?

**Streaming apps**
- Real seconds from launch to window (first and warm launch) and until Exit App is honoured (expected window + ~8 s).
- Which launcher wins for ambiguous names: `app -t Amazon` (must be modulus-Amazon.sh, not AmazonMusic), Max,
  YouTube, Plex, Disney.
- Login shell of users web..web5 (`getent passwd web`); can a `/tmp/.chrome.<uid>.lck` left by a crash block a user?
- Real page titles after the box's rename; sign-in and DRM behaviour.
- Is the Chrome debugging port (1122x) bound to localhost only?
- `grep rdport= /tmp/.srecvars.*` with an app open (expected empty after the first launch): can the box ever read the
  page's address and title (Record pre-fill)? inv. 1.

**Recording**
- What happens to the file when the recorded window is closed (most loss paths end there), and after a stop
  (SIGINT)? Why did MythTV restart 9 s into the first test recording (section 8)?
- Does `srecord.sh s` print nothing on M2?
- `which titlecase`: without it a typed title is lost.
- Does Chrome send 6 channels for any service (5.1 recordings, with HDMI set to 5.1)? inv. 6 during a recording.
- With a TV wired straight to the box (no Just Add Power), does a TV that is off still count as connected?
  Recording refuses otherwise.
- Does a spoken prompt during a recording affect the recording or the room's sound?
- MariaDB `sql_mode` and the real type of `videometadata.contenttype` (for setting a recording's category later).
- Load of two recordings; are the 60 fps levels sustainable? inv. 1.
- Do the box's scans ever add season, episode and art to a timer-ended `Title SxxEyy.mkv`?
- Is the legacy SimpleScreenRecorder path really unused (no `/dev/shm/ssr-channel-*` during a recording)?
- For a later one-press Record: does `nkill /tmp/gsr-monitor.<n>` match, and would a `modbrowser` started by our
  helper be killed as a stale instance by the next one?

**Library playback and resume**
- Exact `state.playback` lines while MythTV and Mpv play, and while any of them pauses.
- Does the box's `Mpv` wrapper run as `/usr/bin/mpv` (a lone Mpv playback then reads "stopped")? Does the helper's
  `altplay=` see a real Mpv playback, and does Stop from Control4 (with the helper's `stop`) end it? runbook stage 11
  (Mpv check).
- Which `filemarkup` types exist after a play (`select type,count(*) from filemarkup group by type`), and can a row
  other than the bookmark be last (wrong resume point)? Which path form does the real player write there (inv. 7)?
- Does Back end a season run, or does the next episode start?
- Is `signature -fast` always equal to `videometadata.hash`, also for a stream recording still being written?
- Does `MFEsvc -playvideo <id> 0` really mean "don't use the bookmark" (from its help text only)?
- Row counts per category; any two movies with the same title; how many trailers and bookmark rows exist.

**Display, GPU, sound**
- Which CPU/GPU, and what `vainfo` lists (HEVC/VP9/AV1 decode, HEVC encode). inv. 9.
- Does the TV offer 3840x2160 (4K switching), what is in `/.t/HDRmodes`, and what rate does the home screen run at
  after a movie (`stickyfps=y`)?
- `mythfrontend --version`; does "Bicubic" show in Setup > Video > Playback Profiles?
- After a reboot and after Restart MythTV Frontend, is the upscaler "on" again within ~2 minutes
  (`chewbox-ctl.sh status`, `/tmp/chewbox-boot.log`)? inv. 7.
- Sound server and routing: `pactl info`, sinks, `~/.config/.pulsechanpref`, `.pulsecurrent`, `.pulseprofiles`,
  MythTV's audio settings (MaxChannels, passthrough), `amixer` numid 5. Does `passthru=""` really give passthrough
  (needs an `hdmi:` ALSA device)? Is the spoken "playing ..." heard? inv. 6.

**API server and network**
- Can 6555, 6550 and 6545 be reached from other parts of the network (no key on 6555 and 6545; the 6550 key is
  public)?
- Can held `play.app` requests pile up to the 20-thread limit when an app never exits? Do `jump.music`,
  `jump.radio` and `jump.photos` block until closed?
- Do overlapping `get.*`/`search.*` calls mix up answers in practice?

**Other, low priority**
- Capture cards: do Live TV and Guide open a tuner or a streaming app here?
- Disc drive: `ls /dev/sr*; playdisc -s`, and the `discautoplay` setting.
