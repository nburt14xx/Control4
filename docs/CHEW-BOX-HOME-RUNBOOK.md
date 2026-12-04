# Chew Box: at-home runbook (1.4.0)

One step at a time. Each step has a **pass check**, **what to send back if it
fails**, and **how to undo it**. Don't start a step until the one before it
passes. Stages 0-1 change nothing on the box.

Files needed on your PC: `chewbox-bundle.tgz` and `chewbox.c4z` (latest build).
Connect with `plink -ssh mythtv@192.168.1.72` (it asks for the password).

Where 1.4.0 puts things on the box (`~` is `/home/mythtv`):

| What | Where |
|---|---|
| Our scripts: helper `chewbox-ctl.sh`, launcher `braun-launch.sh`, `apply-braun-hook.sh`, `chewbox-investigate.sh`, `diagnostics.sh` | `~/chewbox/bin` (not `~/bin`: that is the box's own `/opt/System/bin`) |
| Home screen page | `~/braun` |
| Saved settings and switches | `~/.chewbox` |
| What was there before each install | `~/braun.prev-<date>` (`old-bin/` inside it: old copies moved out of `~/bin`) |
| Starts the home screen at login | `~/.config/autostart/braun-home.desktop` |
| The box's own Home script, saved before the hook goes in | `~/chewbox/backup/mainmenu.sh.stock-<md5>` |

Restart the box with `/opt/System/bin/boot r`, the box's own restart. Not
`sudo reboot`: that may count as an unsafe shutdown and start a database
check at the next boot (investigation section 6 shows whether it happened before).

---

## Stage 0. Unpack (nothing is installed yet)

Copy the bundle to the box (`pscp chewbox-bundle.tgz mythtv@192.168.1.72:`), then on the box:

```bash
mkdir -p ~/chewbox-pkg && tar xzf ~/chewbox-bundle.tgz -C ~/chewbox-pkg
```

## Stage 1. Investigate (read-only)

The same steps as a paste sheet, PC and box commands in order:
[`CHEW-BOX-INVESTIGATE-TONIGHT.md`](CHEW-BOX-INVESTIGATE-TONIGHT.md).

The script only reads (files, process and window lists, database look-ups,
the status request). It writes one text file per run in the home folder.

1. Box idle, home screen showing:
   ```bash
   bash ~/chewbox-pkg/bin/chewbox-investigate.sh
   ```
2. Start a recorded movie from the library, let it play 30 s, then from the PC session:
   ```bash
   bash ~/chewbox-pkg/bin/chewbox-investigate.sh movie
   ```
3. Stop it. Open the box's web browser (the home screen's Web button, or
   the box's own menu), wait 10 s:
   ```bash
   bash ~/chewbox-pkg/bin/chewbox-investigate.sh browser
   ```
   Press Home to close it.
4. Open Netflix, play something for 30 s:
   ```bash
   bash ~/chewbox-pkg/bin/chewbox-investigate.sh app
   ```
5. With that still playing (with sound, TV on), press Record on the box's
   remote. The box starts listening for Record only 8-10 s after an app
   opens, and ignores it while the app makes no sound. Then answer the box's prompts:
   - "Click OK to start recording Netflix": press **Edit**, never OK. OK
     fails at least on Netflix, Hulu and Tubi (the box has no file name for
     them): it gives up and closes every Chrome window, the home screen
     included. If that happens, restart the box and do this step again.
   - Title: "[Enter New Title]" and type a short one, or keep the suggested one.
   - Category: "[Movie]".
   - Duration: **5** (minutes). "1" in that list means **1 hour**; 2 to 55
     are minutes; "Input H:MM" takes an exact time (0:05).
   - A notice "Stream Recording Started" shows the title and duration. The
     room should go quiet: the box moves the app's sound into the recording.
     Note if it doesn't.

   Once it says it is recording:
   ```bash
   bash ~/chewbox-pkg/bin/chewbox-investigate.sh recording
   ```
   Let the 5 minutes finish. Expected: only the recorder stops; the app stays
   open and the room stays quiet. Leave it like that, wait one more minute, then:
   ```bash
   bash ~/chewbox-pkg/bin/chewbox-investigate.sh after
   ```
   (a new label, so the first idle file is kept for comparison.)
6. Close the app (Home): the room's sound comes back. Play the recording you
   just made (home screen library, or the box's own video list) and let it
   play 30 s:
   ```bash
   bash ~/chewbox-pkg/bin/chewbox-investigate.sh mpv
   ```
   Then stop it with the box's own remote and note whether it stops.
7. Turn the TV and receiver off with their own remotes, wait 1 minute, then:
   ```bash
   bash ~/chewbox-pkg/bin/chewbox-investigate.sh tvoff
   ```
   Turn them back on.

Send back the eight `~/chewbox-investigation-*.txt` files (from the PC:
`pscp mythtv@192.168.1.72:chewbox-investigation-*.txt .`).

**What these answer**

| Question | Where |
|---|---|
| Real hardware: processor, memory, disks, graphics chip, what it can encode/decode | section 9 |
| Which recorder the box uses, its quality setting, what a finished recording contains | 5 |
| What one recording costs in load (sets how many can run at once) | 1, `recording` run |
| Exact status lines while idle / movie / app / recording, and the recorder's process line (the driver and helper read these) | 1 |
| App windows by process name, and what the 1.4.0 helper sees (`rec`: `recording=`, `altplay=`, `appopen=`) | 1, every run |
| The web browser: its window, status line and process name | 1, `browser` run |
| Which player plays a recording that ended on its timer, the status line then, the box's Mpv wrapper | 1, 7, `mpv` run |
| Where MythTV is (`mainmenu` when idle?) and whether its music player has changed the status lines | 1 |
| Is the Home-button hook in place, what it changed, can a box update bring the stock file back | 2 |
| Old copies of our scripts in `~/bin`, keep-alive loop, home screen profile | 3 |
| Do the app tile names find their launchers (Disney+, Paramount+ ...) | 4 |
| Where resume points live and whether file names match (Continue / Start over) | 7 |
| Can performance mode work (permissions) | 8 |
| Display/sleep behaviour for overnight recording; is `/tmp` wiped at boot | 3, 6, `tvoff` run |
| Did earlier plain reboots count as unsafe shutdowns; a stuck screen-mode lock | 6 |
| What a timer-ended recording leaves behind (app open, sound held, file closed properly) | 1, 5, 6, `after` run |

**Stop here. Nothing gets installed on the box yet.**

## Stage 1b. Revise the code from what we learned (expected, not optional)

1.4.0 was built from a copy of the box's scripts, run in a fake box, not on
the real box. Treat the current bundle and driver as a first draft: the
investigation results will almost certainly mean edits, and the build
installed in stage 2 is the revised one, not today's.

1. I go through the eight files against the list below and say what matched
   and what didn't.
2. Code is corrected, tests updated, a new bundle and driver are built.
3. Anything new the results turn up (things worth adding, not just fixing)
   goes on the "Found during investigation" list in the roadmap, and we
   decide together which of those go in now and which later.
4. Only then stage 2, with the new files.

**Assumptions most likely to need changing**

| Assumption in the code today | Result that would change it |
|---|---|
| Status lines look like "Video Playback is active (App open: Netflix:0)" and "Video Playback is stopped (App open: Netflix:0, App Recording: Netflix:0)" | Different wording in the movie / app / recording runs |
| A running recording shows as a process `timeout 5m /tmp/gsr-record.Netflix0 ... -o <file>` | Section 1 "players and recorders running" in the `recording` run |
| An open app (and the web browser) runs as `/tmp/chrome.<App><n>` processes | Section 1 "app windows by process name" in the `browser` and `app` runs |
| A recording that ended on its timer plays in Mpv (`/usr/bin/mpv`, started by `movie-play`), the box may call that stopped, and the helper answers `altplay=1` | Section 1 in the `mpv` run (status line, process lines, the helper's answer) |
| MythTV answers `mainmenu` when nothing is open (the keep-alive loop waits for it) | Section 1 "location" in the idle run |
| App tiles launch by file-name stem (Disney, Paramount ...) | Section 4 shows a name finding no launcher, or the wrong one |
| Resume points: `bookmarkdb` + `filemarkup`, frame count / frame rate, the box resumes 240 frames early | Section 7 shows other columns, units or file-name forms |
| `~/bin` is a link to the box's `/opt/System/bin` | Section 3 |
| The box's Home script is a stock copy the hook knows, or a hand edit we can see | Section 2 (diff and md5) |
| Home screen window is titled exactly "Modulus" | Window list in section 1 |
| Recorder: gpu-screen-recorder, HEVC + AAC, 30 fps, up to 3 at once | Section 5 and the recording run |
| Intel graphics that decode HEVC/VP9/AV1; library movies switch to 4K themselves | Section 9, section 5 "config" line |
| Performance mode can be switched (permissions) | Section 8 |
| The old profile in `/tmp` is wiped at boot | Section 3 |

Manual recording working in step 4 is also the gate for all recording work later.

---

## Stage 2. Install the home screen and helper

**First:** nothing playing, nothing recording (`pgrep -af /tmp/gsr-record`
prints nothing; no TV recording running or due in the next few minutes).

Copy the **revised** bundle from stage 1b and unpack it fresh, then install:

```bash
rm -rf ~/chewbox-pkg && mkdir -p ~/chewbox-pkg && tar xzf ~/chewbox-bundle.tgz -C ~/chewbox-pkg
bash ~/chewbox-pkg/install.sh
```

The installer writes only to `~/braun`, `~/chewbox/bin`, the dated backup
folder `~/braun.prev-<date>`, `~/.config/autostart` (its own
`braun-home.desktop`; an older entry that starts `braun-launch.sh` is moved
into the backup folder) and the `/.t/htsrv/braun` link. It never edits the
box's own scripts. Copies of our scripts that 1.3.0 and older put in `~/bin`
(the box's folder) are moved into the backup folder too.

- **Pass:** no line starting with `STOP:`, and the output reads like this
  (lines in brackets only show when they apply):
  ```
  previous files kept in: /home/mythtv/braun.prev-<date>     <- write this down (Undo)
  [moved out of /home/mythtv/bin (the box's own folder): chewbox-ctl.sh braun-launch.sh ...]
  [older autostart entry <name>.desktop replaced by braun-home.desktop]
  --- Chew Box settings helper:
  version=1.4.0
  upscale=off            (or on)
  perf=off               (or on)
  thumbs=<number>
  homehook=yes           (or no: then a WARNING below; stage 2b deals with it)
  recording=             (empty: nothing records)
  poster thumbnails: building in the background
  [home screen settings copied to /home/mythtv/.config/braun-kiosk]
  [WARNING: /opt/System/bin/mainmenu.sh is the stock one. ...]
  Installed (version 1.4.0).
  Restart the box once when convenient so the home screen starts from its new place.
  Use the box's own restart, which shuts its database down cleanly:  /opt/System/bin/boot r
  ```
  The TV reloads to the home screen; apps and Continue Watching show;
  Settings > About shows Chew Box UI 1.4.0 and Settings helper 1.4.0.
  `pgrep -af 'chewbox-ctl.sh watch'` shows the keep-alive loop running.
- A `note: could not ...` line is not a failure, but send it to me.
- **Fail, send:** the installer's full output; a photo of the TV.
- **Undo:** "Undo 1.4.0" at the end.

Try with the keyboard/remote before going on: arrows move, OK opens, Back
returns, Menu jumps to the sidebar. Open each tab once.

## Stage 2b. Home-button hook (optional, strongly advised)

The box's Home script (`/opt/System/bin/mainmenu.sh`) runs on Home from the
remote or Control4, on room on, on room off with an app open, and on Stop
Playback. Stock, it closes every Chrome window, the home screen included.
The hook keeps the home screen running and brings it to the front; apps and
the web browser close as before. Without it the keep-alive loop starts the home screen again about
half a minute after each Home (at most once in 5 minutes, and only while MythTV is at its main menu,
where Home leaves it).

1. Ask first (changes nothing):
   ```bash
   bash ~/chewbox/bin/apply-braun-hook.sh --check
   ```
   - `hook: ... is a stock copy: the hook can be added`: go on to 2.
   - `hook: already present in ...`: nothing to do; go on to 3.
   - `hook: ... already has a hand-made Chew Box/Braun change: not touched`:
     your own earlier edit is still in. First keep a copy of it (`--undo`
     later puts back the box's stock file, not your edit):
     `mkdir -p ~/chewbox/backup && cp /opt/System/bin/mainmenu.sh ~/chewbox/backup/mainmenu.sh.handmade`.
     Check that your saved copy is the
     box's own: `diff /home/mythtv/braun/mainmenu.sh.stock.bak /opt/System/bin/mainmenu.sh`
     must show only your edit (if it shows more, stop and send me the
     diff). Then put it back
     (`sudo cp /home/mythtv/braun/mainmenu.sh.stock.bak /opt/System/bin/mainmenu.sh`)
     and run `--check` again.
   - `hook: ... is not the stock script we know (...)`: stop here. Send the
     line and investigation section 2.
2. Add it:
   ```bash
   bash ~/chewbox/bin/apply-braun-hook.sh
   ```
   - **Pass:** `hook: added to /opt/System/bin/mainmenu.sh (box's own copy saved as /home/mythtv/chewbox/backup/mainmenu.sh.stock-<md5>)`,
     and `grep -o 'BRAUN-HOOK v[0-9]*' /opt/System/bin/mainmenu.sh | head -1`
     prints `BRAUN-HOOK v2`.
   - **Fail, send:** the line it printed (`cannot write ...` means it needs
     write access to that file, or sudo).
3. Test, nothing playing:
   - Open an app, wait 10 s, press Home: the app closes and the home screen is in front.
   - On the home screen press Home: nothing changes (the side menu does not open or close).
   - If you use the box's own MythTV menus or voice commands: they still come up in MythTV as before.
- **Undo:** `bash ~/chewbox/bin/apply-braun-hook.sh --undo` (prints
  `hook: box's own copy put back from ...`).

If a box update brings back a stock `mainmenu.sh`, the keep-alive loop adds
the hook again within 10 minutes, as long as it is a stock copy the hook
recognises (else it leaves the file alone: run `--check`). It does that only
after the hook was added here once; `--undo` turns it off.

## Stage 3. Restart (new launcher, keep-alive loop, persistent settings)

**First:** nothing playing, nothing recording (same check as stage 2).

```bash
/opt/System/bin/boot r
```
- **Pass:** the box settles on the Chew Box home screen by itself. If the
  MythTV menu comes up over it late in the start, the home screen comes back
  in front by itself within about 1.5 minutes. App order is as before (if it
  reset, arrange once, restart again, confirm it sticks).
  `grep Exec ~/.config/autostart/braun-home.desktop` shows
  `Exec=/home/mythtv/chewbox/bin/braun-launch.sh`, and
  `pgrep -af 'chewbox-ctl.sh watch'` shows the keep-alive loop.
- **Fail, send:** `bash ~/chewbox/bin/chewbox-investigate.sh restart`
  (sections 1-3 of `~/chewbox-investigation-restart.txt`).
- **Undo:** "Undo 1.4.0" at the end.

**Keep-alive checks** (nothing playing; each touches only our own pieces):
1. Web link: `rm /.t/htsrv/braun; sleep 15; ls -la /.t/htsrv/braun`. The
   link is back (the box's web server empties that folder whenever it
   restarts; the loop puts the link back every 10 s). If `rm` is refused,
   skip this one.
2. Home screen restart: `pkill -f 'user-data-dir=.*braun-kiosk'`. The TV
   shows the MythTV menu; within about half a minute the home screen starts
   again by itself. (It waits while MythTV is in one of its own screens, not
   its main menu: leave MythTV at the main menu for this check.)
3. Keep it closed on purpose: `touch ~/.chewbox/kiosk-off`. Wait 5 minutes
   (the loop restarts the home screen at most once in 5 minutes), run the
   `pkill` line again and wait 1 minute: it stays closed. Then
   `rm ~/.chewbox/kiosk-off`: it starts again within about half a minute.
- **Fail, send:** which check; `bash ~/chewbox/bin/chewbox-investigate.sh keepalive`.

## Stage 4. App tiles

Open each tile, then Home out of each. Disney+ and Paramount+ especially.
- **Pass:** every tile opens its app; Home returns to the home screen with
  the screen still alive. A second OK on a tile while it is still opening
  opens it once, not twice. `ls /tmp/.xrandrlock.* 2>/dev/null` prints
  nothing (the box sets that screen-mode lock only while a stream recording
  runs; one left behind stops library movies switching to 4K).
- **Fail, send:** which tile; `bash ~/chewbox/bin/chewbox-investigate.sh app`
  taken while it should be open.

## Stage 5. Continue / Start over

Play a movie 2 minutes, stop, go Home. Wait a minute.
- **Pass:** it shows in Continue Watching with a bar; the poster sheet says
  "Continue from 1:5x" (a few seconds before where you stopped: the box
  resumes a little early, and the sheet shows that point); Continue resumes
  there; Start over starts at 0:00 and the bar clears.
- **Fail, send:** `bash ~/chewbox/bin/chewbox-investigate.sh resume` (section 7) taken right after.
- Repeat once with a TV episode. Start over on an episode plays on into the
  next episodes, as the box's own Play does.

## Stage 6. Playlists, Search, Movies

Add two movies and an episode to "Christmas"; Play all; let the first end (or
skip near its end).
- **Pass:** "Up next" appears on the home screen in front, the next item
  starts, and the episode does not roll into the series' following episode.
- Search: type three letters with the D-pad; results open. OK then OK again on
  the Recordings filter box leaves it.

## Stage 7. Settings

- Upscaler on, play a DVD rip or 720p file, compare with off. It only acts
  when the box enlarges a video: DVDs, lower-resolution files, and movies
  shown at 4K. Streaming apps and their recordings are not affected.
- The box resets its player settings every time MythTV starts. With
  Upscaler on, the helper puts it back within 2 minutes: after the next
  restart, or Restart MythTV Frontend (stage 8), it still shows on.
- Performance mode on/off. If it says it needs permission, tell me (one-line fix).
- **Undo:** both switches turn back off; nothing else is changed.

## Stage 8. Control4 driver: load and connect

Composer Pro: add `chewbox.c4z`, add Chew Box to the room, bind HDMI video and
audio ("Video - HDMI Out", "Audio - HDMI Out"), type the IP, set **Debug = Print**.
- Actions: **Test Connection** (prints `[Chew Box] test connection: OK` and
  the box's server version), **Refresh App List**.
- **Pass:** Status property reads Online; Driver Version reads 1.4.0;
  Installed Apps fills in with app names only.
- **Restart MythTV Frontend** (from Composer programming), nothing playing:
  the MythTV menu comes up; within about 1.5 minutes the home screen is back
  in front by itself.
- **Fail, send:** the Lua output window text.
- **Undo:** remove the driver from the project.

## Stage 9. Remote and touchscreen, one group at a time

Set **Debug = Print** again first: it turns itself off after 2 hours (check:
a key press prints a `[Chew Box] proxy ...` line; Actions > Print Status
prints its line even with Debug off, so it is no check). Same before stages
10 and 11.

Watch the Lua output while pressing. Any line `ignored proxy command X` is a
button I need to map: send me the list.
1. Arrows, OK, Back, Menu on the home screen (tap, then hold an arrow).
2. Same inside Netflix.
3. Play, Pause, Stop, skip, scan in an app and in a movie. In apps Play,
   Pause and Stop all send the box's one play/pause toggle (a second Stop
   resumes); in a movie Stop stops.
4. Colored buttons, channel up/down, DVR, Guide, Info, *, #. By default Red
   is Exit App and Green is Home. Guide does nothing inside an app (Lua:
   `not sent inside an app: key.guide`): in Chrome it would open the find bar.
   The same for Favorites, if a key is set to it (in Chrome it would open a
   second window).
- **Pass:** each press moves once (no double moves). On the home screen and
  in MythTV, held arrows repeat and stop on release. In apps, Left/Right,
  Scan and Page Up/Down act once per press even when held, and the next key
  waits half a second after them. That is on purpose: the box answers those
  keys with keys of its own a moment later (Alt+arrow for Left/Right/Scan in
  most apps, Ctrl+plus/minus for Page). A key sent in that moment could
  arrive with Alt held, and Alt+6 restarts the box.

**Inside apps, check and tell me what each does.** The box adds its own
action to some keys while an app is open:
- Left/Right (and Scan) also do the box's Back/Forward, by app:
  - YouTube, Max, Peacock, STARZ, the web browser (and any app not named
    below): browser history back / forward. Check: Left in YouTube while a
    video plays: does it leave the video?
  - Hulu, Disney+, Paramount+, Apple TV, CBS, Discovery+, Spectrum, AT&T: a
    click on the app's own seek button plus a double click where the pointer
    is. Check: does the video pause, or change full screen?
  - Netflix, Amazon, NFL, Plex: only the arrow (the pointer jumps to the
    top-left corner).
- Page Up/Down zoom the page in and out (a box feature; there is no zoom
  reset from Control4). Check: close and reopen the app: is it still zoomed?
  Page the other way to undo it.
- Pause, Play and Stop on Disney+, Paramount+, Apple TV, Discovery+ and Plex
  probably do nothing (the box's pause click for those apps is broken).
  Check each.
- Exit App (Red): pressed in the first 8-10 s after an app opens, the box
  ignores it (it isn't listening yet). Pressed later, the app closes and the
  home screen is in front without pressing Home.
- Record must not reload the app's page. Press it once in the first few
  seconds after the app opens and once while it plays with sound. The page
  must not reload; the second time the box asks "Click OK to start
  recording ...": choose **Cancel** (never OK, see stage 11).

## Stage 10. Room on / room off

- Room on with nothing playing: home screen shows.
- Room on while a movie plays: it keeps playing.
- Room off while an app plays: app closes, home screen stays (with the hook
  from stage 2b). While a recording runs: it is left alone (stage 11).
- Launch App from Composer programming: opens, remote stays responsive.
  The same app asked for twice within 5 s opens once.
- Run Action "Web Browser" from Composer programming: the box's web browser
  opens (a normal Chrome window). From Control4 you cannot type an address
  or move a pointer. Home, Exit App, Stop Playback or room off close it.
  (Not while a stream recording runs: stage 11.)
- Pause/Play from the remote during a library movie or MythTV playback: the
  PLAYBACK_STATE variable follows (playing / paused). In apps it reads `app`:
  apps don't report pause.

## Stage 11. Recording (only after stages 1 and 4 pass)

In order, each proven before the next. **Debug = Print**.

**1. Manual recording with the box's own Record key**

Open Netflix (or Hulu), play something with sound, TV on, wait 10 s. Press
Record (the box's remote, or the Control4 Record button: both send the box's
own Record key). Answer the prompts as in stage 1 step 4: **Edit**, not OK;
a title; "[Movie]"; duration **5** ("1" would be 1 hour). If OK is pressed by
mistake, every Chrome closes; the keep-alive loop starts the home screen
again once nothing plays.
- **Pass:** `bash ~/chewbox/bin/chewbox-ctl.sh rec` prints a
  `rec=Netflix:0|...` line and `recording=Netflix:0`. In Composer: RECORDING
  = 1, RECORDING_APP = Netflix, event Recording Started.

**2. While it records** (do these within the 5 minutes)
- Launch App (any app) from Composer: refused. Lua:
  `not opening Hulu - recording Netflix`; event **Refused While Recording**
  fires; nothing opens; the recording goes on.
- Play Library Item: refused the same way (`not playing item ...`).
- Stop Playback: refused the same way (`Stop Playback refused: recording Netflix`).
- Run Action "Web Browser": refused the same way
  (`not opening the web browser - recording Netflix`).
- If the home screen is in front: an app tile shows "A stream recording is
  running (Netflix). Apps open again once it has finished."; the Web button
  says "... The web browser opens again once it has finished."; Continue or
  Play shows "A stream recording is running. This can start once it has
  finished."
- Remote: Left, Right, Scan, Page Up/Down, Play, Pause, Stop and Skip are not
  sent to the recording app, nor Ch ± and Yellow/Blue (bound to Skip or Page
  by default) (Lua: `not sent while the app is recording: LEFT`, or
  `...: key.comskip` for a bound key). Up, Down, OK, Back and digits still go,
  so an app's "Are you still watching?" can be answered.
- Exit App (Red) is still sent. After the box's own Record key the box most
  likely no longer listens for it (its key watcher ends once the recording
  starts), so expect nothing to happen. If it does ask "Warning: This app is
  recording - stop and exit?", choose **Cancel**. Note which happened.
- Room off: the recording is left alone (Lua: `room off: recording in
  progress, leaving playback alone`). Room on again.
- Don't press Home during a recording: the box's Home still clicks near the
  top-left corner of the screen, which may land on the recorded app.

**3. Timer end**
- Only the recorder stops. The app stays open, its sound stays in the
  recording (room silent), the box's REC mark stays, and its status line
  still says "App Recording" until the app is closed.
- **Pass:** `bash ~/chewbox/bin/chewbox-ctl.sh rec` prints `recording=`
  (empty); Composer: RECORDING = 0, event Recording Stopped. About a minute
  later `ls /tmp/.xrandrlock.* 2>/dev/null` prints nothing (the keep-alive
  loop removed the screen-mode lock the recording set; the box leaves it).
- Sound back: close the app with Home, or turn the room off (the driver asks
  the helper first and then closes the app). Exit App (Red) may do nothing
  here, as in step 2: note whether it closes the app.

**4. The file**
- It shows in Recordings (the box adds it when recording starts), plays,
  right title, picture and sound good, art.
- Mpv check: the box most likely plays a timer-ended recording with its
  other player, Mpv (it doesn't index a file whose recording ended on its
  timer), and its status line may call that "stopped". The box's own Stop
  request doesn't end Mpv; 1.4.0's helper does. Play the recording from the
  home screen, then on the box:
  ```bash
  curl -s --data-urlencode "cmd=api://state.playback" http://localhost:6555/; echo
  pgrep -af /usr/bin/mpv
  bash ~/chewbox/bin/chewbox-ctl.sh rec | grep altplay
  ```
  - **Pass:** while mpv lists the recording's file, `altplay=1`. Select
    Chew Box in the room again: the video keeps playing (the driver asks the
    helper before it sends Home). Press Stop on the Control4 remote: the
    video stops, then a few seconds later the home screen is in front.
  - Also try room off while it plays: the video stops.
  - If it played in the box's main player instead (no mpv line, `(MAV)` in
    the status; `(MFE)` for a recording filed under a season, which MythTV
    plays itself), Stop works the usual way; note that.
- **Fail, send:** `bash ~/chewbox/bin/chewbox-investigate.sh after`.

**Later steps**
5. One scripted recording from the PC session while an app plays (I'll give
   the exact command; it uses the box's own `modbrowser ... rec`). Never stop
   a recording with `modbrowser ... stop`: it closes every Chrome window, the
   home screen and other apps included, and may leave the recorder running.
6. One-press Record in the UI/driver.
7. The background tests (covered window, TV off).
8. Queue / auto-record.

---

## Undo 1.4.0

Use the folder the first 1.4.0 install printed
(`previous files kept in: /home/mythtv/braun.prev-<date>`). In this order:
1. If you turned Upscaler or Performance mode on, turn them off in Settings.
2. If stage 2b added the hook: `bash ~/chewbox/bin/apply-braun-hook.sh --undo`.
   If you had your own hand-made edit before (stage 2b, step 1), put it back
   after that: `sudo cp ~/chewbox/backup/mainmenu.sh.handmade /opt/System/bin/mainmenu.sh`.
3. Stop the keep-alive loop: `pkill -f 'chewbox-ctl.sh watch'`.
4. Start at login: `mv ~/.config/autostart/braun-home.desktop ~/braun-home.desktop.off`
   (rename, don't delete). To go back to the previous version's entry, copy
   `braun-home.desktop` from the folder into `~/.config/autostart/`; a file
   there ending `.was-in-autostart` goes back without that ending.
5. Previous home screen: copy `index.html`, `app.css`, `app.js` from the folder to `~/braun/`.
6. Previous scripts, if the installer moved them: `cp -p ~/braun.prev-<date>/old-bin/* ~/bin/`
   (`~/bin` is the box's `/opt/System/bin`; use sudo if refused).
7. `/opt/System/bin/boot r`.

`~/chewbox` can stay: nothing uses it after this. Keep `~/chewbox/backup`:
it holds the box's own Home script. Keep `~/.chewbox` too: the previous
helper keeps its saved settings there.

## Always available

- State of everything, any time: `bash ~/chewbox/bin/chewbox-investigate.sh <label>` (read-only).
- Which recordings run now: `bash ~/chewbox/bin/chewbox-ctl.sh rec` (read-only).
- Keep the home screen closed on purpose: `touch ~/.chewbox/kiosk-off`; `rm ~/.chewbox/kiosk-off` to resume.
- Reload the home screen: `DISPLAY=:0 wmctrl -F -a Modulus && DISPLAY=:0 xdotool key F5`.
- Home hook: `bash ~/chewbox/bin/apply-braun-hook.sh --check` / `--undo`.
- Restart the box: `/opt/System/bin/boot r`.
- A USB keyboard on the box: Alt+6 restarts it, Alt+F6 powers it off, Alt+8
  restarts its services. No page can block these.
