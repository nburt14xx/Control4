# Chew Box — Roadmap & Running List

> **"Chew Box"** = the Modulus M2 media server (the $8,000 streaming/DVR appliance).
> When the user says *Chew Box*, they mean the Modulus.
> Box: IP `192.168.1.72`, hostname `scooter`, Linux user `mythtv`. (User's own office demo unit.)

This is the living plan. Check items off as we go. Priorities: **Recording first**, then **UI polish**, then **Control4 driver**, then **Quality**.

---

## 0. Control model (applies to everything)

- **Target input = the Control4 remote only.** Design every flow to be completable with a D-pad + transport buttons.
- Wireless keyboard/mouse is an acceptable *fallback for setup*, but never required for daily use.
- The stock Modulus remote is out — we don't design for it.

---

## 1. RESUME POINT — do this first when back home

We made Braun the real home screen (autostart on boot + Home button → Braun, both reversible). The reboot test showed Braun was **running fine but launching *behind* the stock MythTV Frontend** (a window-stacking race, not a crash — Braun returned `http=200`, window present).

**Steps waiting to run (in order):**

1. Reconnect (it will prompt for the `mythtv` password):
   ```
   plink -ssh mythtv@192.168.1.72
   ```
2. **Instant proof the fix works** (flips the TV to Braun right now):
   ```
   DISPLAY=:0 wmctrl -a "Modulus"
   ```
3. **Install the Chew Box bundle** (UI + race-winning launcher + settings helper, one installer) — `pscp` `dist/chewbox-bundle.tgz` (built by CI too) to `/home/mythtv/`, then on the box:
   ```
   mkdir -p ~/chewbox-pkg && tar xzf ~/chewbox-bundle.tgz -C ~/chewbox-pkg && bash ~/chewbox-pkg/install.sh
   ```
   It prints the settings status (upscale/perf should read `on`/`off`, not `n/a`) and reloads the home screen. Previous UI is kept in `~/braun.prev`.
4. `sudo reboot` and confirm the box settles on Braun on its own (this also picks up the new Chrome speed flags).
5. **Try the new Settings tab** (Menu → Settings): turn **Upscaler** on, play a DVD rip or 720p recording, compare with it off. Try **Performance mode** (if it says it needs permission, tell me — the fix is a one-line sudo rule). About should show *Settings helper 1.3.0* and *Library … box (fast)*.
6. **Try the 1.2.0 features:** a poster → **Continue from …** (does it resume at that time?) and **Start over**; Menu → **Search** / **Movies**; add a few titles to a **Christmas** playlist and **Play all** (Up next should appear when each ends). The kiosk profile moved from `/tmp` to `~/.config/braun-kiosk` so it survives reboots: the installer copies the old profile across (best effort); if the app order still looks reset after the first boot, re-arrange it once (it sticks from then on).
7. **Run the quality diagnostics** (read-only) — `chew-box/scripts/diagnostics.sh`; paste the output back so we confirm capture resolution/audio and tune anything recoverable.
8. **Install the Chew Box Control4 driver** — `dist/chewbox.c4z` (built by CI too). In Composer Pro: Driver → Add or Update Driver → pick the file, add **Chew Box** to the room, connect **Video - HDMI Out** / **Audio - HDMI Out** to the TV/AVR inputs, type `192.168.1.72` in **IP Address**, then Actions → **Test Connection** (should print OK + version) and **Refresh App List**. Then try on the real remote/touchscreen: arrows, OK, Back, Menu, Play/Pause, Stop (■ should pause inside Netflix etc.), Record, colored buttons, and select/turn off the room. Note anything that does nothing — the hardware-check list is in section 4.

**Rollback (if ever needed):**
```
sudo cp /home/mythtv/braun/mainmenu.sh.stock.bak /opt/System/bin/mainmenu.sh
```
(and remove `~/.config/autostart/braun-home.desktop`)

---

## 1b. AFTER THE INVESTIGATION RUN

The at-home order is in [`CHEW-BOX-HOME-RUNBOOK.md`](CHEW-BOX-HOME-RUNBOOK.md): investigate first (read-only), **then revise the code from the results, then install** one stage at a time. The current bundle and driver are a first draft written without the real box; expect edits before anything is installed.

**Found during investigation** (fill in from the result files; decide per item: fix now / add now / later):
- [ ] *(nothing yet)*

---

## 2. RECORDING — the headline feature (highest priority)

*"The entire reason Modulus is $8,000 is because you can record streaming services."*

- [ ] **One/two-click record from the Control4 UI** (and on-screen UI): press Record → popup **"From now" / "From the beginning" / "Cancel"** → records seamlessly. **Design written:** [`CHEW-BOX-RECORD-DESIGN.md`](CHEW-BOX-RECORD-DESIGN.md) — the box's `srecord.sh` already takes title / episode / length / no-prompt as arguments, so Record → OK is possible; needs a few checks on the box first.
  - Note: the box's Stream Record key is `ctrl+r`. Braun now swallows ctrl/⌘ shortcuts (no more reload/print from Record/Play on the home screen). In the C4 driver the Record key is a property (`Playing: Record key` / `Menus: Record key`, default *Stream Record*) — point it at the new one-button flow when it exists.
- [ ] **Auto-record (after manual recording is proven):** overnight queue, background recording, later two at once. Sketch: [`CHEW-BOX-AUTORECORD-DESIGN.md`](CHEW-BOX-AUTORECORD-DESIGN.md). Faster-than-real-time is not feasible; unattended + parallel is.
- [ ] **New recordings file correctly** into the Recordings section **with correct cover art** (we proved the TMDB art pipeline works via `fixart.sh` / `fixart-batch.sh`).
- [x] **Recording detail flow:** OK on a poster → sheet with **Continue from 1:02:05** / **Continue S01E03** (focused), **Start over**, **Episodes**, **Add to playlist**. Resume points come from the box's own bookmarks. *Verify on the box: resume times match, and play resumes there.*
- [ ] Make the whole record→file→watch loop simple and repeatable.

**Leftover cleanups from last session:**
- [ ] Give *How High* (1280) and *Close Enough* (1275, 1279) real posters — inetref is set but coverfile is empty; need to pull + populate art from TMDB.
- [ ] Clean garbled disc-ISO titles (e.g. "Breakig Bad 1 . 7").

---

## 3. USER INTERFACE — sunset redesign

Design direction (approved from mockup): **dark cinematic theme, true-sunset hero (blue→red→orange), single orange accent, "CHEW." wordmark.** Responsive full-viewport layout so the same UI fits the TV and the Control4 touchscreen.

**✅ Home redesign — built, pending deploy (`chew-box/braun/`):**
- [x] **Collapsible left sidebar** (Home · Movies · Recordings · Search · Web · Settings); ☰ collapses to an icon rail; state saved.
- [x] **Live TV tab removed.**
- [x] **Blank true-sunset hero** (no featured title).
- [x] **Apps as real brand-logo tiles** in a **wrapping grid** (new row when full — no horizontal scroll) + **"＋ Add app"** tile.
- [x] **Arrange mode** — reorder apps with the d-pad (OK to grab, arrows to move, OK to drop); order saved to the box's browser profile.
- [x] **Continue Watching** row (landscape cards; real landscape art when available, tasteful abstract art otherwise).
- [ ] Deploy to the box and confirm on the TV.

**Still to build:**
- [x] **Recordings** — details sheet (Continue / Start over / Episodes / Add) and **Playlists**: Add to playlist from any poster or episode (presets Christmas, Halloween, Thanksgiving, Favorites, Movie Night, Kids, or type a name), Playlists chip, reorder ▲▼, remove ✕, rename, delete (press twice), Play all with a 10-second **Up next** between items. Saved in the kiosk profile.
- [x] **Search tab** — on-screen keyboard (remote number keys type digits); finds apps, titles and episode names; empty = recently added.
- [ ] **Settings tab** — background/wallpaper picker, app management (the "＋ Add app" flow), display (currently a stub).
- [x] **Movies tab** — the wall filtered to movies.
- [ ] **Add-app flow** — pick/install a streaming app and have it appear as a tile. Design in [`CHEW-BOX-RECORD-DESIGN.md`](CHEW-BOX-RECORD-DESIGN.md) §4 (on this box a missing app is a *hidden* row in `streamapps`, so "install" = unhide + rebuild menu).
- [x] **Continue Watching** uses real resume points: in-progress titles first, progress bar, OK resumes straight away (series → the episode you were on).

---

## 4. CONTROL4 DRIVER — new Chew Box driver

Built **from scratch**, with the **Kaleidescape driver as the only reference** (its design, not its code — its Lua is encrypted anyway). The `roku_bridge` / `shield_bridge` drivers are **not** used, even as references.

**✅ v1.3.0 built — `control4/chewbox/` → `dist/chewbox.c4z` (55 tests in `control4/test/chewbox/`, run in CI):**
- [x] One `media_player` proxy ("Chew Box"), HDMI video/audio outputs, IP property (port 6555).
- [x] **D-pad from the remote and the touchscreen** → box keystrokes (works in Braun, streaming apps and MythTV). Touchscreen hold = repeat, capped, never piles up.
- [x] Transport: Play/Pause (won't toggle MythTV the wrong way), Stop, Skip, Scan, Page, digits.
- [x] **Kaleidescape-style key bindings**: Record, Guide, Info, *, #, Red/Green/Yellow/Blue, Ch ±, DVR each have a "while playing" and an "in menus" property. **Record = Stream Record for now — change the property when one-button record lands.**
- [x] Room select → shows Chew Box home (unless something's playing). Room off → closes the app / stops MythTV, **never during a recording**.
- [x] Programming: Launch App (list read from the box), Play Library Item, Run Action, Go Home, Stop Playback, Stream Record, Restart MythTV Frontend.
- [x] Events + variables for lighting/automation: Power, Playback Started/Paused/Stopped, App Opened/Closed, Recording Started/Stopped, Online/Offline.
- [x] Safety: the `:6555` API runs its arguments through a shell, so the driver only sends a fixed whitelist of requests with checked arguments (tests try injection strings).

**v1.3.0 audit fixes (compared with the Kaleidescape driver XML and traced through the box's own scripts):**
- [x] Disney+, Paramount+, ESPN+, Discovery+ and apps with a space in the name now launch (the box finds apps by launcher file name, not the listed name).
- [x] Launching an app no longer freezes the remote for 6 s (the box only answers a launch when the app closes).
- [x] Room select asks the box what is playing *before* deciding to show Home (Home closes whatever is playing).
- [x] Pause/Play/app launch from Control4 now update the variables and fire the events; app names lose the box's `:0` suffix.
- [x] DVR button accepted under its real name (PVR); a tap sent as both START_x and x counts once; "Previous Channel" removed (broken on the box side).
- [x] Upscaler state stays in step between Control4 and the on-screen Settings.
- [x] Start over also clears MythTV's own resume mark; playlist items play alone (no auto next episode); resume points refresh within a minute.
- [x] The Recordings filter field can't trap the remote; Page Up/Down work on screen.

**To check on real hardware (couldn't be tested off-box):**
- [ ] Which proxy command names the remote's colored, channel and DVR buttons actually send (driver logs ignored ones with Debug = Print).
- [ ] That the touchscreen shows the d-pad remote for this proxy; whether holding arrows on the SR-260/Halo sends START_/STOP_.
- [ ] Stop (■) inside a streaming app **pauses** — implemented, confirm on the box. (In apps Pause is a toggle, so a second Stop resumes.)
- [ ] After a library video ends, the Chew Box home screen comes back in front (driver + UI send `chewbox-ctl.sh front`).
- [ ] `chewbox-ctl.sh status` says `homehook=yes` (the hand-made Braun hook in `/opt/System/bin/mainmenu.sh`; stock, Home would close the home screen). The installer warns when it is missing. **To do: put the hook itself in the repo/installer.**
- [ ] During a library movie, what `state.playback` prints (the box can print an empty state; the driver now keeps the last known state).
- [ ] C4:urlPost callback vs ReceivedAsync on this controller's OS (both are handled).

**Architecture lesson from the Kaleidescape driver (reviewed):** its `driver.xml` uses Control4's built-in **`media_player` proxy** (declares `has_search`/`has_menu`/`has_scan`/`has_skip`/`has_pause`) over a **persistent TCP socket (port 10000)**. Crucially, **Kaleidescape does NOT re-render its cover-art UI inside the Control4 app** — the remote's d-pad/OK/transport/"Filter List" drive the device's **own on-TV OSD**. That's *why* it's reliable where Roku/Shield (which tried to rebuild the media UI inside C4 and fought the d-pad limit) were buggy.
→ **Chew Box blueprint:** expose a `media_player`-style proxy; map the C4 remote's d-pad/OK/menu/search to the `:6555` API so the remote drives **Braun on the TV** (the rich UI). That's the rock-solid baseline. In-app touchscreen browsing (search results / episode lists on a touchscreen) is the *enhancement* layer — exactly where the web-view-with-local-d-pad idea fits.

Goals:

- [ ] **Search** shows/movies/anything and **launch** it — from the Control4 UI *or* the on-screen UI.
- [ ] **Live thumbnail** of what's currently playing, shown in Control4 (shield-bridge has `NowPlaying.kt` / `ArtCache.kt` as reference for this pattern).
- [ ] **Room experience:** walk into a room, select **Chew Box** → room turns on + device opens in Control4.
- [ ] Inside the driver: **Recently played**, **launch streaming apps**, **search + launch into the right app**.
- [ ] **Auto-download missing apps:** if the app isn't installed, pop a **confirmation** → on "Yes", auto-install the app and stream the content.
- [x] **Episode selection** from search results (on-screen Search lists matching episodes; Control4-side search still to do).
- [ ] **Favorite shows** to the app.
- [ ] **D-Pad navigation inside the driver** — the big one.
  - Known limitation hit with Shield/Roku. **Fallback idea (user's):** Control4 web-view / URL viewer driver → point the "remote" tab at a **local URL running our own custom D-pad navigation** (i.e. serve the Braun UI, which already does spatial arrow-key nav). This would be **touchscreen-only**; transport commands still go over the physical remote. **→ Investigate feasibility; open to other approaches.**

---

## 5. QUALITY — responsiveness & fidelity

**UI snappiness — ✅ first pass done (in `chew-box/braun/app.js`):**
- [x] Lazy-load + async-decode posters (off-screen art no longer blocks).
- [x] Bounded-concurrency episode fetch + progress ("Loading episodes… 7/41") + per-session cache.
- [x] Debounced search (120 ms) so typing doesn't rebuild the wall every keystroke.
- [ ] Deploy to the box and confirm the feel.
**✅ Second pass — built (UI 1.1.0 + `chewbox-ctl.sh`), pending install:**
- [x] **Instant home screen**: library saved in the browser; paints immediately (41 ms in a test with a 2.5 s box), then a cheap hash check refetches only if something changed. Also re-checks when you come back to Home.
- [x] **One-call library with season/episode** (`chewbox-ctl.sh library`) → episode browser opens instantly, no per-episode requests. Falls back to the old per-episode fetch (now saved + prefetched when a show is highlighted).
- [x] **Poster thumbnails** (360 px copies, built in the background at boot) → Recordings wall loads small images first, full art as fallback.
- [x] Posters stay in the browser cache until the library changes (previously re-downloaded on every reload).
- [x] Remote feel: focus repaint touches 2 elements instead of all of them; held arrows coalesced to one move per frame; off-screen posters skip layout/paint; rows built in one DOM insert.
- [x] Opening a tab lands on its first item (was the ☰ button — an extra press every time).
- [x] Chrome kiosk flags: home screen stays warm behind apps (instant Home), GPU rasterization.
- [x] **Performance mode** toggle (CPU governor, reversible) and **Reduce motion** toggle in Settings.
- [x] **Upscaler** toggle (MythTV bicubic) in Settings, Control4 command/action/variable, re-applied at boot.

- [x] ~~Get season/episode into one list call~~ — done via `chewbox-ctl.sh library`. *(Correction: I earlier wrote the `:6555` server was single-threaded. It isn't — it runs 20 listener threads on one socket, so requests already run in parallel. The cost per request is the shell script it starts, which is why fewer calls is still the win.)*

**Recording fidelity — findings are in; honest verdict: this box is a 1080p H.264 machine.**
Evidence from the box's own code: recording = **SimpleScreenRecorder** OpenGL-capturing the Chrome window, preset *"Modulus HQ H.264 MKV 1080p30 **Surround**"*, audio via PulseAudio; and a code comment: *"Mx1 GPU lacks support for: HEVC VP9 AV1; only a problem for 4K/UHD."*
- **True 4K streaming recording: not achievable on this hardware.** Three independent ceilings converge: (a) the Mx1 GPU can't hardware-decode the codecs 4K uses (HEVC/VP9/AV1); (b) Linux Chrome gets Widevine **L3** → services cap streams at ~1080p; (c) capture = the 1080p Chrome window. Not a setting we can flip.
- **Multichannel:** streaming audio arrives as **stereo** from the app → the capture is stereo. (Disc rips are different — they already do surround passthrough, so physical discs *can* be multichannel.)
- [ ] **What we CAN do — verify it's actually hitting the ceiling, not below it:** confirm SSR is recording at full **1080p30 HQ** (not a 720/480 fallback), full bitrate, best audio the sink offers. If it's currently downscaling, that's a real, recoverable quality win. (`scripts/diagnostics.sh` probes a real recording to find out.)

**Upscaling (realistic fallback) — ✅ modest:**
- [ ] Output clean 1080p and let the **TV** upscale (the Mx1 GPU can't HW-decode 4K codecs or do heavy GPU upscaling well; don't force a 4K desktop just to add a scale step). For recorded-file playback the box plays through MythTV, whose only better scaler is **bicubic** (its profiles ship as bilinear) — that's the Upscaler toggle now in Settings. (Earlier I'd suggested mpv lanczos; the box's own scripts show recordings play in MythTV, not mpv.)
- [ ] Audio: pass clean stereo to the AVR and let **Dolby Surround / DTS Neural:X** upmix (usually better than a software upmix on the box).

---

## Reference — box facts (so we don't re-derive)

- x86 Linux, XFCE desktop (sddm). Stock home = **MythTV Frontend** (Qt). Our UI = **Braun** (Chrome kiosk, window title "Modulus").
- **HTTP API on `:6555`** — POST `cmd=api://<request>`: `get.movies?limit=N`, `get.movies?<intid>` (full detail), `get.movies?<intid>:coverfile`, `play.app:<name>`, `play.movies:<intid>`, `jump.*`, `sys.svrversion`. Docroot `/.t/htsrv` is **rebuilt on server restart** → launcher re-creates the `/.t/htsrv/braun → /home/mythtv/braun` symlink on boot.
- **Braun files** live in `/home/mythtv/braun/` (index.html, app.css, app.js), served at `http://localhost:6555/braun/`.
- **DB:** `Mysql -N "select ..."` (mythconverg, `videometadata`). **TMDB:** `tmdb-search.sh` + key on the box; poster base `https://image.tmdb.org/t/p/w500`.
- **Scripts:** ~600 orchestration scripts in `/opt/System/bin` (git repo, **no remote, no auto-update** → safe to edit with backups). `mainmenu.sh` runs fresh per call (safe to edit live); `modrcsvr` is a daemon (editing needs restart — avoid).
- **Remote:** Halo Home button → `mainmenu.sh` (we hook Braun here). Record → `ctrl+r`.
- Reconnect: `plink -ssh mythtv@192.168.1.72` (prompts for the `mythtv` password).

---

## Suggested sequencing (my recommendation)

1. **Finish the home-screen boot fix** (resume point above) — small, closes out last session.
2. **Recording end-to-end** — the marquee feature; also unblocks the Recordings UI (episodes + continue-watching).
3. **UI polish pass** on Home/Search/Recordings/Settings (so the app can mirror it).
4. **Control4 driver** — v1 built (remote/d-pad/transport/events). Next: touchscreen browsing (search, recently played, favorites, cover art) and now-playing art — the web-view idea is still the candidate for touchscreen browsing.
5. **Quality** — responsiveness tuning throughout; 4K/audio as a research spike in parallel.
