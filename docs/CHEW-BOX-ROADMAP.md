# Chew Box — Roadmap & Running List

> **"Chew Box"** = the Modulus M2 media server (the $8,000 streaming/DVR appliance).
> When the user says *Chew Box*, they mean the Modulus.
> Box: IP `192.168.1.72`, hostname `scooter`, Linux user `mythtv`. (User's own office demo unit.)

This is the living plan. Check items off as we go. Priorities: **Recording first**, then **UI polish**, then **Control4 driver**, then **Quality**.

**Current build: 1.4.0** (UI, helper, installer, Home hook script, Control4 driver). It was revised from a read-only copy of the box's own scripts and a simulation of them. It has not run on the real box yet; items marked *check on the box* are not settled.

---

## 0. Control model (applies to everything)

- **Target input = the Control4 remote only.** Design every flow to be completable with a D-pad + transport buttons.
- Wireless keyboard/mouse is an acceptable *fallback for setup*, but never required for daily use.
- The stock Modulus remote is out — we don't design for it.

---

## 1. RESUME POINT — do this first when back home

We made Braun the real home screen (autostart on boot + Home button → Braun, both reversible). The reboot test showed Braun was **running fine but launching *behind* the stock MythTV Frontend** (a window-stacking race, not a crash — Braun returned `http=200`, window present).

- [x] **1.4.0 fix:** the keep-alive loop (`chewbox-ctl.sh watch`, started by the launcher) brings the home screen back in front once when a new MythTV window covers it and nothing plays: late at boot, or when MythTV restarts. *Check on the box after the first restart.*

**What to do at home:** follow [`CHEW-BOX-HOME-RUNBOOK.md`](CHEW-BOX-HOME-RUNBOOK.md), and only that. It is the single at-home order: investigate first (read-only), then install one stage at a time.

**Rollback (if ever needed):**
- Home hook added with 1.4.0's script: `bash ~/chewbox/bin/apply-braun-hook.sh --undo` (puts back the box's copy it saved in `/home/mythtv/chewbox/backup/mainmenu.sh.stock-<md5>`).
- The hand-made hook from the earlier session: `sudo cp /home/mythtv/braun/mainmenu.sh.stock.bak /opt/System/bin/mainmenu.sh` (*check on the box* that this backup is there and is the stock file).
- Home screen at login: `rm ~/.config/autostart/braun-home.desktop` and stop the keep-alive loop with `pkill -f 'chewbox-ctl.sh watch'`. Running `install.sh` again writes the entry again. To keep the home screen closed for a while without uninstalling: `touch ~/.chewbox/kiosk-off` (`rm` it to resume).
- Full undo of 1.4.0: [`chew-box/README.md`](../chew-box/README.md), "Undo".

---

## 1b. AFTER THE INVESTIGATION RUN

The at-home order is in [`CHEW-BOX-HOME-RUNBOOK.md`](CHEW-BOX-HOME-RUNBOOK.md): investigate first (read-only), **then revise the code from the results, then install** one stage at a time. 1.4.0 already uses what the box's scripts and the simulation showed; the real run may still change things.

**Found during investigation** (Dec 4 2026, all eight steps; details in the runbook's stage 1b):
- [x] *Fixed now:* the box brings MythTV to the front when a recording starts and records the app behind it. The driver had treated that app as in front and held back Left/Right/Stop from MythTV; now the helper reports which window has the keyboard (`front=`) and the remote works MythTV during a recording.
- [x] *Fixed now:* the box's app list (`get.apps:video`) came back with no apps; Launch App falls back to the standard list.
- [x] *Fixed now (Composer):* the driver was marked `<combo>True</combo>` (its own proxy), so Composer made no media player device: no HDMI connections, the room couldn't select it, the remote did nothing. Built like the Shield Bridge driver now (no combo, primary proxy); an older instance must be removed and the driver added fresh.
- [x] *Docs now:* a timer-ended recording is closed, indexed and plays in MythTV's own player (not Mpv); the timer ends on the minute (ask one minute more); with Just Add Power the box can't see the TVs go off.
- [x] *Fixed now:* the Home hook knows the box's newer `mainmenu.sh` (mms-scripts 5.0.257, `chrome -k live`, which closes only apps and leaves MythTV in front): it keeps the box's own close and brings the home screen to the front.
- [ ] *Next:* MythTV restarted 9 s after a recording started and killed it (it has happened before). Capture paste: investigation sheet section E.
- [ ] *Later:* after a recording starts, offer to bring the Chew Box home screen to the front instead of MythTV's app list.
- [ ] *Later:* a way to end a recording early (the box offers none after a dialog start); part of one-press Record.
- [x] *Driver 1.4.1:* **Mouse Mode** for app pages built for a mouse (the arrows scroll them but never reach their buttons): bind it to a spare button (default **#**); arrows move the box's pointer (faster when held), OK clicks, Back ends it. Ends by itself on room off and when an app opens or closes; not while the recorded app is in front. *Check on the box:* the pointer jumps to the middle (the box's `mouse.setxy` may lack the screen), shows while moving, and the click lands.
- [x] *Bundle 1.4.1:* **videos in their own window come in front of the home screen.** Films and shows outside the Series folder (Twin Peaks) play in `mythavtest`, whose window the box never gives the keyboard, so they played behind the home screen (sound, no picture). The helper now gives the player's window the keyboard after every play it starts, and the keep-alive loop once per window for other plays; `front` never covers a playing video. *Check on the box:* Twin Peaks and a film show their picture and the home screen leaves.
- [x] *Bundle 1.4.2:* **the episode list opened behind the show's sheet.** Both overlays sat at the same level and the sheet comes later in the page, so Episodes opened the list hidden under the sheet, with the highlight in the hidden list: a show with no episode in progress (Twin Peaks) could not be played from its sheet. An overlay is now drawn above the one it opened from (seen on the box in a video, Dec 2026; UI test added).
- [x] *Bundle 1.4.3:* **OK on a title plays it at once** (user's choice, 6 Dec 2026: the card with Episodes / Add to playlist was in the way). A show with nothing in progress starts from its first episode. The card's code stays, unused.
- [x] *Resolved 6 Dec 2026 (capture with front.log):* the player-front watcher works (film given the keyboard in 0.5 s); shows were the card bug (1.4.2/1.4.3). **"Audio not configured"** = the film player opens the HDMI device directly while PipeWire holds it (reference, section 10): `chewbox-ctl.sh audioshare on` (1.4.4). **The lag** = a 30 fps stream recording linked from Movies played at 23.98 Hz: `switch4k=y` again for now.
- [x] *Bundle 1.5.0, driver 1.5.0:* **Chew Box's own player (mpv) for library films and shows**, taking the box's `movie-play`/`mythavtest` out of playback (user's direction, 6 Dec 2026: "get rid of MythTV as the video playback"). Home screen and Control4 plays go to mpv: sound through PipeWire (2 channels), VAAPI, the screen at the file's own rate through the box's `xres` (and back after), the box's own bookmarks read and written, a show's next episodes queued, the remote's keys, Stop/Home/hand-over/recovery handled. Disc images and the box's link files still go to the box's player; `player off` (or Settings) brings the box's player back for everything. Nothing of the box is changed. `audioshare` (1.4.4) was withdrawn in 1.4.5: it hung PipeWire. **On the box:** sound, picture, rate, keys and saves still to be confirmed (runbook stage 5b).
- [x] ~~**Rate rule for library videos**~~: done by the Chew Box player (1.5.0), which sets each file's measured rate itself; `movie-play` is not patched. With the player on, `switch4k` only matters for the box's own menus and disc images.
- [x] *Bundle 1.4.1:* **the helper's database calls skip the box wrapper's endless wait** (`-f`, 5 s limit), after two connections stuck in "Killed" piled every `Mysql` caller up (load 388, driver offline) in Dec 2026; new `chewbox-ctl.sh health`.
- [x] *Driver 1.4.2 + helper 1.4.1:* **Mouse Mode glide**: a held arrow glides the pointer (one `xdotool`, a few px every 16 ms, faster the longer it is held, `glide stop` on release) instead of 40/80-px hops. *Check on the box:* smooth, and it stops close to where the arrow is let go.
- [ ] **Mouse Mode feels laggy** (box, 6 Dec 2026): it works, but pressing and letting go respond late and the movement is not smooth. First check which driver ran (1.4.2 glides; 1.4.1 hops) and time the Lua log: key press, `glide <dir>` sent, `glide stop` sent. Then measure the path from the driver to the box (each `ctl:` command starts a new helper run) and the pointer's own frame rate on the box. Later, by the user's choice.
- [ ] *Display settings for the Just Add Power 747POE (Dec 2026):* the encoder outputs 4K only up to 30 fps; 1080p60 is its best smooth mode. Plan: `fixedresfps` off, `stickyfps=n`, `switch4k=n` (reference, section 10). *Check on the box:* the read-only display check while an app streams (`srecqual`, current rate, lock), then the plan applied; films at 23.98 Hz, menus and apps at 60.
- [x] *Bundle 1.4.1 (optional step):* **arrow-key highlight in apps**: `apply-appnav.sh` adds Chrome's `--enable-spatial-navigation` to the box's app launcher (`modbrowser`, one stock line, backup and `--undo`, re-added by the keep-alive loop after a box update). The arrows then move a highlight between a page's links and buttons, OK presses it; pages that use the arrows keep them. *Check on the box:* the live `modbrowser` has the stock line (`--check`), and the highlight shows in Netflix and Hulu.
- [ ] *Next:* picking a recorded show or a Continue Watching item starts it behind the home screen, and the menu stays in front (Dec 5: Twin Peaks played audio only; Close Enough came up). Window state asked for while it is stuck.

---

## 2. RECORDING — the headline feature (highest priority)

*"The entire reason Modulus is $8,000 is because you can record streaming services."*

**How this box records** (from its own scripts and the simulation): the box's `modbrowser` starts `gpu-screen-recorder` on the app's window (quality in section 5). Two ways to start: the box's own Record dialogs (Record key = `ctrl+r`), or a scripted start `modbrowser -n <App>:<n> rec "<title>" <season> <episode> <minutes>` with no dialogs. The older `srecord.sh` is not used on this box.

- [ ] **Manual recording proven on the box first** (runbook stages 1 and 11). With the box's Record dialogs, press **Edit** on the first dialog, **not OK**: OK fails for Netflix, Hulu and Tubi (the box knows no title) and then closes every Chrome, the home screen too. (The 1.4.0 keep-alive loop restarts the home screen once nothing plays.) Duration "1" means **1 hour**; for minutes pick 2-55, or "Input H:MM" (e.g. `0:05`).
- [ ] **One/two-click record from the Control4 UI** (and on-screen UI): press Record → popup **"From now" / "From the beginning" / "Cancel"** → records seamlessly. **Design:** [`CHEW-BOX-RECORD-DESIGN.md`](CHEW-BOX-RECORD-DESIGN.md). It will use the scripted start through our helper, and our helper must own the stop and the end timer: the box's own stop (`modbrowser stop`) closes every Chrome, the home screen included, and its timer end comes on the minute. The scripted start also sends 4 Left keys first ("rewind"); in apps with a click-back button (Hulu, Disney+, Paramount+ ...) they become 4 Back clicks.
  - Note: the box's Stream Record key is `ctrl+r`. Braun now swallows ctrl/⌘ shortcuts (no more reload/print from Record/Play on the home screen). In the C4 driver the Record key is a property (`Playing: Record key` / `Menus: Record key`, default *Stream Record*) — point it at the new one-button flow when it exists.
- [x] **1.4.0: nothing we send breaks a running recording.**
  - The helper knows what records from the process list (`chewbox-ctl.sh rec`; `recording=` in `status`). The box's status line can't be trusted for this: it keeps "App Recording" after a recording ended, names one app only, and forgets a recording whose app window closed.
  - Opening an app or playing a library item closes the open app first, even the one being recorded. So during a recording: the home screen's app tiles, Web button, library play, Continue, Start over and playlists do nothing and say why; Control4 Launch App, Play Library Item, Stop Playback and the Web Browser action are refused (event *Refused While Recording*; the web browser opens a second app window over the recorded one, and what that does to a recording is not known). Exit App is still sent: a launcher that still watches keys asks before it stops a recording, but after a start with the box's Record dialogs the launcher has exited and it does nothing (seen).
  - Once a recording starts the box puts MythTV in front and the app behind it (seen on the box): the remote then works MythTV. Only if the recording app is in front (the helper's `front=app`) does the driver hold back Left/Right/Scan/Page/Play/Pause/Stop/Skip, nor a bound key or Run Action that sends one of them (they would act on the recording; Skip is End/Home in a web player). Up/Down/OK/Back and digits still go (e.g. "Are you still watching?").
  - The driver's refusals and held-back keys need the 1.4.0 helper; without it nothing is refused (the status line's "App Recording" outlives the recording). Once MythTV's music player has played, the box's status line calls an open app "stopped (MFE)"; the helper's `appopen=` covers that.
  - When the timer ends (on the minute) the box closes the app, brings the sound back and indexes the file in the background; it then plays in MythTV's own player (seen on the box). Room off still closes an app left open after a recording. A file without an index (still being written, or cut off) plays in the box's other player (Mpv): Stop from Control4 ends it through the helper (the box's own Stop request doesn't).
- [ ] **Auto-record (after manual recording is proven):** overnight queue, background recording, later two at once. Sketch: [`CHEW-BOX-AUTORECORD-DESIGN.md`](CHEW-BOX-AUTORECORD-DESIGN.md). Faster-than-real-time is not feasible; unattended + parallel is. **Auto-record and recording optimisations come only after manual recording is proven.**
- [ ] **New recordings file correctly** into the Recordings section **with correct cover art** (we proved the TMDB art pipeline works via `fixart.sh` / `fixart-batch.sh`). What the box does: it adds the library row when the recording starts. The dialog path files series correctly (`<Title>/Season 01/<Title> S01E02.mkv`, season and episode set). The scripted path puts every file in `Stream Recordings/<title>.mkv`, overwrites an earlier file with the same title, and sets season/episode only if the title contains `S01E02`. After a timer end or the box's stop command nothing fetches art or metadata. So one-press Record must name the file and fix the row itself.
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
- [ ] **Add-app flow** — pick/install a streaming app and have it appear as a tile. Design in [`CHEW-BOX-RECORD-DESIGN.md`](CHEW-BOX-RECORD-DESIGN.md) §6. On this box every stock app already has a launcher; hidden ones are rows with `hide=1` in `streamapps`. The box seems to un-hide stock apps at every start (*check on the box*), and custom services are menu-only.
- [x] **Continue Watching** uses real resume points: in-progress titles first, progress bar, OK resumes straight away (series → the episode you were on).

**1.4.0 UI fixes:**
- [x] Trailers and the box's bookmark copies of discs no longer show in the library.
- [x] A title is a show only when its items are episodes: two films with the same name (a remake) stay two films.
- [x] Playlist items are remembered by their file (hash), so they survive the box renumbering its library.
- [x] A second OK on an app tile while it starts is ignored (a second launch would restart the app).
- [x] Recording guards (section 2); About shows the full server version and a running recording.

---

## 4. CONTROL4 DRIVER — new Chew Box driver

Built **from scratch**, with the **Kaleidescape driver as the only reference** (its design, not its code — its Lua is encrypted anyway). The `roku_bridge` / `shield_bridge` drivers are **not** used, even as references.

**✅ v1.4.0 built — `control4/chewbox/` → `dist/chewbox.c4z` (tests in `control4/test/chewbox/`, run in CI):**
- [x] One `media_player` proxy ("Chew Box"), HDMI video/audio outputs, IP property (port 6555).
- [x] **D-pad from the remote and the touchscreen** → box keystrokes, in Braun and MythTV. Touchscreen hold = repeat, capped, never piles up.
  - **Inside a streaming app the box itself also acts on some keys.** Left/Right (and Scan) also do the box's Back/Forward: history back on YouTube, Max, Peacock, STARZ, the web browser and most other apps; a click on the app's seek button plus a double click at the pointer on Hulu, Disney+, Paramount+, Apple TV, CBS, Discovery+, Spectrum and AT&T; only the arrow plus a pointer jump to the corner on Netflix, Amazon, NFL and Plex. Page Up/Down zoom the page (a box feature; the zoom may stick per app, and Control4 can't reset it).
  - So in apps those keys go **once per press** (no hold-repeat), and the next key waits 500 ms. A key sent sooner can arrive with the box's Alt still held, and Alt+6 restarts the box.
- [x] Transport: Play/Pause (won't toggle MythTV the wrong way), Stop, Skip, Scan, Page, digits. In apps Play, Pause and Stop are one toggle (see the checks below). Stop also ends a library video in the box's other player, Mpv, through the helper (`chewbox-ctl.sh stop`), and the home screen comes back after it.
- [x] **Kaleidescape-style key bindings**: Record, Guide, Info, *, #, Red/Green/Yellow/Blue, Ch ±, DVR each have a "while playing" and an "in menus" property. **Record = Stream Record for now — change the property when one-button record lands.** Guide and Favorites are not sent into apps (in Chrome they open the find bar and a second window).
- [x] Room select → shows Chew Box home (unless something's playing; the helper is asked too, because the box's status line can call a video in Mpv stopped). Room off → closes the app / stops MythTV, **never during a recording**. It asks the helper first, and closes an app whose recording ended on its timer (that app would keep the room silent).
- [x] Programming: Launch App (list read from the box), Play Library Item, Run Action, Go Home, Stop Playback, Stream Record, Set Upscaler, Set Mouse Mode, Restart MythTV Frontend. Launch App, Play Library Item, Stop Playback and Run Action "Web Browser" are refused while a stream recording runs.
- [x] Events + variables for lighting/automation: Power, Playback Started/Paused/Stopped, App Opened/Closed, Recording Started/Stopped, Refused While Recording, Online/Offline.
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

**v1.4.0 (from the box's scripts and the simulation):**
- [x] Recording state comes from the helper (process list), not the box's status line; recording guards as in section 2.
- [x] In apps: Left/Right/Scan/Page once per press with a 500 ms gap after them; Guide and Favorites not sent.
- [x] The same app asked for twice within 5 s is one launch (a second launch restarts it).
- [x] App list: no phantom "ModulusStreamApps" entry; AT&T TV NOW is listed and launched by its launcher name (ATT).
- [x] Run Action "MythTV Recordings" brings MythTV's window in front first.
- [x] Helper path is now `/home/mythtv/chewbox/bin/chewbox-ctl.sh`.

**To check on real hardware (couldn't be tested off-box):**
- [ ] Which proxy command names the remote's colored, channel and DVR buttons actually send (driver logs ignored ones with Debug = Print).
- [ ] That the touchscreen shows the d-pad remote for this proxy; whether holding arrows on the SR-260/Halo sends START_/STOP_.
- [ ] Stop (■), Play and Pause inside a streaming app all send the box's one play/pause toggle (`ctrl+p`), so a second Stop resumes. On **Disney+, Paramount+, Apple TV, Discovery+ and Plex** they probably do nothing (the box's own pause action is broken for those). Check each.
- [ ] What Left does in YouTube (does Back leave the video?); whether a Page Up zoom is still there at the next launch of the app.
- [ ] Record (`ctrl+r`) does not reload an app page (the box's Chrome setup should block it).
- [ ] Exit App right after an app opens: the box ignores it for about 8 s.
- [ ] After a library video ends, the Chew Box home screen comes back in front (the driver sends `chewbox-ctl.sh front`; the UI does too between playlist items).
- [x] The Home hook is in the repo: `chew-box/scripts/apply-braun-hook.sh` (a separate step, not run by the installer; `--check`, `--undo`). `chewbox-ctl.sh status` says `homehook=yes` when `/opt/System/bin/mainmenu.sh` has a Braun hook; the installer warns when it is missing.
- [ ] On the box: `apply-braun-hook.sh --check` recognises the live `mainmenu.sh` (both stock versions are known now), and with the hook Home keeps the home screen and brings it to the front.
- [ ] During a library movie, what `state.playback` prints (the box can print "Video Playback is " with nothing after it for a few seconds; the driver keeps the last known state).
- [x] A timer-ended recording plays in MythTV's own player once indexed (seen Dec 4), not Mpv.
- [ ] A file without an index (recording still being written, or cut off) plays in the box's Mpv player, which its status line may call "stopped": the helper's `altplay=1` sees it, room on leaves it playing, Stop and room off end it (runbook stage 11, step 4).
- [ ] C4:urlPost callback vs ReceivedAsync on this controller's OS (both are handled).
- Known limit: the web browser (Run Action "Web Browser") can't be used from Control4 (no typing, no pointer). Home, Exit App and Stop Playback close it.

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
  - Known limitation hit with Shield/Roku. **Fallback idea (user's):** Control4 web-view / URL viewer driver → point the "remote" tab at a **local URL running our own custom D-pad navigation** (i.e. serve the Braun UI, which already does spatial arrow-key nav). This would be **touchscreen-only**; transport commands still go over the physical remote. **→ Investigate feasibility; open to other approaches** (a `media_service` proxy is the other candidate, section 6).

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
- [x] **Upscaler** toggle (MythTV bicubic) in Settings, Control4 command/action/variable. The box resets it every time MythTV starts; since 1.4.0 the helper puts a saved "on" back within about 2 minutes (not only at boot).

- [x] ~~Get season/episode into one list call~~ — done via `chewbox-ctl.sh library`. *(Correction: I earlier wrote the `:6555` server was single-threaded. It isn't — it runs 20 listener threads on one socket, so requests already run in parallel. The cost per request is the shell script it starts, which is why fewer calls is still the win.)* 1.4.0: the box builds every `get.movies` answer in one shared file, so two at once can swap answers; the UI's fallback now sends them one at a time.

**Recording quality on this M2 (from the box's own scripts; check on the box):**
- Recorder: **`gpu-screen-recorder`**, started by the box's `modbrowser`, captures the app's Chrome window. Output: **HEVC video + AAC audio in an MKV file.** (Older notes said SimpleScreenRecorder with an H.264 preset; that is the older models' path, not this box's.)
- Default quality: **`very_high` at 30 fps** (`srecqual` empty in `~/.scripts.cfg` = 3). `srecqual` 0-8 picks ultra / very_high / high at 60, 30 or 23.98 fps (0 ultra 60, 1 ultra 30, 2 very_high 60, 3 very_high 30, 4 high 60, 5 high 30, 6 ultra 23.98, 7 very_high 23.98, 8 high 23.98). It is read when the app opens, not when recording starts. Codec and container never change.
- Resolution: the size of the app window, i.e. the 1080p desktop (apps stay at 1080p, `stswitch4k=n`). The services also cap Linux Chrome (software Widevine, L3) at about 720p-1080p, no 4K/HDR; Netflix needs the box's "Netflix 1080p" extension, which the box puts back itself. **1080p is the ceiling for stream recordings.** Not a setting we can flip.
- Audio: the app's sound moves into a private recording sink, so **the room is silent while recording**, and the box sets the HDMI volume to 100 % at the start. **2 or 6 channels, depending on what Chrome outputs**: 6 (5.1) when Chrome's stream has 6 channels, which needs the HDMI output set to 5.1; a stereo setting records stereo, and so, most likely, does 7.1. Whether Chrome sends 6 channels for any service: *check on the box*.
- Graphics: M2 boards have Intel Iris Xe or UHD 7xx graphics, which decode HEVC/VP9/AV1 and encode HEVC in hardware (*check on the box* with `vainfo`). The "Mx1 GPU lacks HEVC/VP9/AV1" comment in the box's scripts is about the older Mx1 model.
- [ ] **Check a real recording** (investigation `recording` and `after` runs; `scripts/diagnostics.sh` probes the file): 1080p, 30 fps, HEVC/AAC, full length and seekable; the channel count; the load of one recording (the box allows 3 at once).

**4K and upscaling for library movies:**
- This M2 **switches library movies to 4K itself** when the TV offers 3840x2160 (`switch4k=y`), at the film's frame rate. Stream recordings, series, trailers and DVDs stay 1080p. So for movies MythTV does the 1080p→4K step, with the scaler our Upscaler toggle sets (bicubic). For DVDs and lower-resolution files it scales up to 1080p.
- After a movie, `stickyfps=y` keeps the film's frame rate (e.g. 24 Hz) for the menus and the home screen. If the home screen feels slow after a movie, *check on the box*; options are `stickyfps=n` (owner's choice) or a switch back to 60 Hz when the home screen returns.
- Apps stay at 1080p (`stswitch4k=n`). Leave it: apps gain nothing at 4K under L3.
- A screen-mode lock left behind stops these switches. The box sets it when a stream recording starts, and a recording that ends on its timer leaves it; the box only clears an old one when no Chrome runs, and the home screen always is one. Since 1.4.0 the helper removes it once no recorder runs.
- Audio: library playback and MythTV already pass the original bitstream to the AVR. For apps on a stereo output, letting the AVR upmix (Dolby Surround / DTS Neural:X) is still the simple option.

---

## 6. LATER — owner's choice (opportunities found in the box's scripts)

Not planned yet; pick what is worth it once the box is running 1.4.0.
- [ ] Driver: more bindable buttons the vendor driver handles: HOME, RECALL, COMM_SKIP, DASH, CUSTOM_1..3, MUTE_TOGGLE (optionally long-press bindings).
- [ ] Touchscreen library browsing through a Control4 `media_service` proxy (the main thing the vendor's 2025 driver has that ours lacks).
- [ ] Surround (5.1) recordings: set the HDMI output to 5.1 (not 7.1, which most likely records stereo). Only after the channel check above.
- [ ] Recording quality setting (`srecqual`: 60 fps or film rate), and a note in the UI that the room is silent while a recording runs.
- [ ] "Spoken prompts" on/off in Settings (the box talks at every app launch and library play: `speech=y`).
- [ ] "Movies in 4K" setting (= `switch4k`); apps stay at 1080p.
- [ ] Disc awareness: a read-only "Disc: <title>" tile with Play, and a setting for what the box does when a disc goes in.
- [ ] Left/Right and a real pause in apps through each app's Chrome debugging port (no box Back/Forward side effect). It worked in the simulation; test on the real box first.

**Rules that stay:**
- Never use port 6550 (`modrcsvr`): it runs any shell command for a key that is published in the vendor's driver code.
- If volume keys are ever mapped, add a ceiling: the box's own volume up has none (`disablevoladjust` exists for that).
- Auto-record and recording optimisations come only after manual recording is proven on the box.

---

## Reference — box facts (so we don't re-derive)

- x86 Linux, XFCE desktop (sddm). Stock home = **MythTV Frontend** (Qt). Our UI = **Braun** (Chrome kiosk, window title "Modulus").
- **HTTP API on `:6555`** — POST `cmd=api://<request>`: `get.movies?limit=N`, `get.movies?<intid>` (full detail), `get.movies?<intid>:coverfile`, `play.app:<name>`, `play.movies:<intid>`, `jump.*`, `sys.svrversion`. No login; a request that is not `api://` (or `mfe:`, MythTV's control port) runs as a shell command, so we only send fixed strings. `play.app` closes the open app first and answers only when the new app closes. Every `get.movies` answer is built in one shared file. The docroot `/.t/htsrv` is **wiped every time the server restarts** (boot, and service restarts such as Alt+8), not only at boot → the keep-alive loop re-creates the `/.t/htsrv/braun → /home/mythtv/braun` link within 10 s.
- **Our files:** UI in `/home/mythtv/braun/` (index.html, app.css, app.js), served at `http://localhost:6555/braun/`. Helper, launcher and hook script in `/home/mythtv/chewbox/bin`; saved settings in `/home/mythtv/.chewbox`; kiosk profile `~/.config/braun-kiosk`; autostart `~/.config/autostart/braun-home.desktop`; hook backup `/home/mythtv/chewbox/backup/mainmenu.sh.stock-<md5>`; previous files in `/home/mythtv/braun.prev-<date>`.
- **DB:** `Mysql -N "select ..."` (mythconverg, `videometadata`). `hash` is the stable id of a file; `intid` changes when the box rebuilds its library. The `Mysql` wrapper rewrites ` v ` to ` videometadata ` (never use `v` as an alias). **TMDB:** `tmdb-search.sh` + key on the box; poster base `https://image.tmdb.org/t/p/w500`.
- **Scripts:** ~600 orchestration scripts in `/opt/System/bin`. `~/bin` is a link to it (the box puts the link back at every start). The folder belongs to the box's package `mms-scripts`, and a **vendor updater exists**: `mod-auto-update.sh` (root cron, pacman) can replace files there unless `swupdisable=y`. (Earlier notes called it "a git repo with no remote, no auto-update": updates come through pacman, not git, so that was wrong.) Whether the updater is active on this unit: *check on the box*. So edits to box files may be overwritten; our Home hook is re-added by the keep-alive loop. `mainmenu.sh` runs fresh per call; `modrcsvr` is a daemon (editing needs restart — avoid).
- **Remote:** Halo Home button → `mainmenu.sh` (we hook Braun here). Stop Playback and most menu jumps run it too; stock, it closes every Chrome window. Record → `ctrl+r`.
- **Restart:** `/opt/System/bin/boot r`, the box's own restart (it shuts the database down cleanly). Not `sudo reboot`.
- Reconnect: `plink -ssh mythtv@192.168.1.72` (prompts for the `mythtv` password).

---

## Suggested sequencing (my recommendation)

1. **Run the at-home runbook with 1.4.0**: investigate (read-only), install, add the Home hook (`apply-braun-hook.sh --check`, then without `--check`), restart with `/opt/System/bin/boot r`, confirm the home screen stays in front.
2. **Recording end to end** — the marquee feature: manual recording proven first (Edit path), then one-press Record through our helper; also unblocks the Recordings UI (episodes + continue-watching).
3. **UI polish pass** on Home/Search/Recordings/Settings (so the app can mirror it).
4. **Control4 driver** — v1.4.0 built (remote/d-pad/transport/events, recording-safe). Next: touchscreen browsing (search, recently played, favorites, cover art) and now-playing art — the web-view idea and a `media_service` proxy are the candidates.
5. **Quality** — confirm recording quality and 4K behaviour on the box; then the owner's-choice items in section 6.
