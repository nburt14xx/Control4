# Chew Box: at-home runbook (1.4.0, with the 1.4.x and 1.5.0 additions)

One step at a time. Each step has a **pass check**, **what to send back if it
fails**, and **how to undo it**. Don't start a step until the one before it
passes. Stages 0-1 change nothing on the box.

Files needed on your PC: `chewbox-bundle.tgz` and `chewbox.c4z` (latest build).
Connect with `plink -ssh mythtv@192.168.1.72` (it asks for the password).

Where 1.4.0 puts things on the box (`~` is `/home/mythtv`):

| What | Where |
|---|---|
| Our scripts: helper `chewbox-ctl.sh`, launcher `braun-launch.sh`, `apply-braun-hook.sh`, `chewbox-investigate.sh`, `diagnostics.sh`, `chewbox-backup.sh` | `~/chewbox/bin` (not `~/bin`: that is the box's own `/opt/System/bin`) |
| Home screen page | `~/braun` |
| Saved settings and switches | `~/.chewbox` |
| What was there before each install | `~/braun.prev-<date>` (`old-bin/` inside it: old copies moved out of `~/bin`) |
| Starts the home screen at login | `~/.config/autostart/braun-home.desktop` |
| The box's own Home script, saved before the hook goes in | `~/chewbox/backup/mainmenu.sh.stock-<md5>` |

**Before anything else, make a backup:** `docs/CHEW-BOX-BACKUP.md` (one script, `chewbox-backup.sh`,
no install; the settings backup takes a few minutes and changes nothing).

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
   Let the 5 minutes finish (seen Dec 4: MythTV came to the front when the
   recording started; at the timer the box closed the app and the sound came
   back). Wait one more minute, then:
   ```bash
   bash ~/chewbox-pkg/bin/chewbox-investigate.sh after
   ```
   (a new label, so the first idle file is kept for comparison.)
6. If the app is still open, close it (Home). Play the recording you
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
| Which player plays a recording that ended on its timer (Dec 4: MythTV's own, mythavtest; Mpv only takes files without an index), the status line then | 1, 7, `mpv` run |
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

**What the investigation found (Dec 4 2026), assumption by assumption**

| Assumption in the code | On the box | Changed in the code |
|---|---|---|
| Status lines "Video Playback is active (App open: Netflix:0)" and "... is stopped (App open: Netflix:0, App Recording: Netflix:0)" | Same wording. The second one is a recording **behind MythTV**: when a recording starts the box brings MythTV to the front, at its list of apps, and keeps the app recording behind it | Yes: the driver no longer treats that app as in front, so the remote works MythTV during a recording; the helper's `rec` says what is in front (`front=`) |
| A recording runs as `timeout 5m /tmp/gsr-record.Netflix0 ... -o <file>` | Same (`-q very_high -k hevc -ac aac -f 30`), helper answered `recording=Netflix:0` | No |
| An open app runs as `/tmp/chrome.<App><n>` | Same (`/tmp/chrome.Netflix0`, run as the box's `web` user) | No |
| A recording that ended on its timer stays unindexed and plays in Mpv | No: the box closed the app, brought the sound back, indexed the file within 5 minutes, and it played in mythavtest. It comes out short by the seconds past the minute it started (ask one minute more) | Docs only; the helper's Mpv handling stays for files without an index |
| Room off turns off what the box sees | With Just Add Power the box sees no change when the TVs go off: recording with the TVs off works | Docs |
| MythTV answers `mainmenu` when nothing is open | Same | No |
| App tiles launch by file-name stem | All eight tiles (and YouTubeTV) find their launcher | No |
| The box's app list (`get.apps:video`) names the apps | It answered with no apps | Yes: the driver's Launch App falls back to the standard list |
| Resume points: `bookmarkdb` + `filemarkup`, frames at 30.00 | Same columns; file names both relative and full paths, which Start over already handles | No |
| `~/bin` is a link to `/opt/System/bin` | Same | No |
| The box's Home script is a stock copy the hook knows | **No**: a newer stock version (mms-scripts 5.0.257) whose line reads `chrome -k live`: it closes only apps that are not recording and the box's own browser, so the home screen survives Home, but MythTV is left in front | Yes: the hook knows both versions now (on the newer one it keeps the box's own close and adds the home screen to the front) |
| Home screen window titled "Modulus" | Same | No |
| Recorder: gpu-screen-recorder, HEVC + AAC, 30 fps, up to 3 at once | Same (`maxrecnum=3`), Intel UHD 710, Pentium Gold G7400TE, 8 GB | No |
| Performance mode can be switched | Passwordless sudo for mythtv: yes | No |
| The old profile in `/tmp` is wiped at boot | `/tmp` is tmpfs | No |

Not answered: why MythTV restarted 9 s after the first test recording started (and killed it). It has happened
before on this box. The paste sheet's section E captures the logs if it happens again.

Manual recording working in stage 11 step 1 is also the gate for all recording work later.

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
Playback. The older stock version closes every Chrome window, the home
screen included; the newer one (your box, `chrome -k live`) closes only the
apps and leaves MythTV's menu in front of the home screen.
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
     line, and copy the box's `/opt/System/bin/mainmenu.sh` and
     `/opt/System/bin/chrome` to the PC (`pscp mythtv@192.168.1.72:/opt/System/bin/mainmenu.sh .`,
     the same for `chrome`) and send them.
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
- Repeat with an episode from a show outside the Series folder (Twin Peaks)
  and with a film (bundle 1.4.2: Twin Peaks has no episode in progress, so
  its sheet offers Episodes; the list must show on top of the sheet). From
  bundle 1.5.0 both play in the Chew Box player: test them in stage 5b. With
  that player switched off they play in the box's other player, `mythavtest`,
  as before. **Pass:** the picture comes up and the home screen goes
  away within a few seconds, and the remote's Pause works on the video.
  **Fail, send:** while it is stuck, `export DISPLAY=:0; wmctrl -lp; xdotool
  getactivewindow getwindowname; tail -n 25 /.t/movie-play.log; tail -n 40
  ~/.chewbox/front.log; tail -n 30 /.t/mythavtest.log` (bundle 1.4.3 writes
  front.log). For "audio not configured" add `/opt/System/bin/audio-setup.sh ad;
  /opt/System/bin/Mysql -N "select data from settings where value='AudioOutputDevice'"`.
- 1.4.4's sound fix (`audioshare on`) is withdrawn: it hung the sound server.
  Stage 5b takes it out.

## Stage 5b. The Chew Box player (bundle 1.5.0)

From bundle 1.5.0, films and shows started from the home screen or from
Control4 play in Chew Box's own player (mpv), not in MythTV's. MythTV still
records, plays live TV and runs its own menus. Nothing of MythTV or the box
is changed or removed: `player off` (or the switch in Settings) gives every
film and show back to the box's player at once.

**First:** nothing playing, nothing recording. If you tried 1.4.4's sound fix
or the sound wizard's "PCM (Forced)", put both back (the installer also takes
out 1.4.4's block):
```bash
bash ~/chewbox/bin/chewbox-ctl.sh audioshare off
/opt/System/bin/audio-setup.sh pcm
```
Install 1.5.0 as in stage 2 (unpack fresh, `bash ~/chewbox-pkg/install.sh`),
then restart once: `/opt/System/bin/boot r`. Load driver 1.5.0 in Composer as
in stage 8 (Update Driver), so Control4's plays go the same way.

1. Check: `bash ~/chewbox/bin/chewbox-ctl.sh player check`.
   - **Pass:** `cbplayer=on`; `mpv=` a version number; `python3=yes`;
     `ffprobe=yes`; `sound=` the name of an HDMI output; `screen=1920x1080 60.00`;
     `playing=no`. The installer's last lines also said "Films and shows from
     the home screen and Control4 play in the Chew Box player (mpv)".
   - **Fail, send:** the whole output. `cbplayer=n/a` or `mpv=missing` means
     the box has no mpv; then nothing changed, the box's player plays as before.
     `sound=no answer from PipeWire`: restart the box first and check again.
2. A film from Movies (one you have not started). Start it from its poster.
   - **Pass, within a few seconds:** the picture full screen with the film's
     name for a moment, **sound**, the home screen gone. The screen changes to
     the film's own rate (most films: 23.98; the TV may blank a second as it
     does), so motion is smooth.
   - Keys: OK or Play/Pause pauses and shows the time bar; Right and Fast
     forward +30 s; Left and Rewind -10 s; Up/Down +/-5 min; Skip forward/back
     +/-10 min; 1-9 jump to 10%-90%, 0 to the start; Info or Menu show the
     name and time; Page Up/Down go to the previous/next episode of a show;
     Subtitles turns subtitles on and off; Back or Stop end it. Volume and
     mute stay with the box, as before.
   - Then Stop (or Back). **Pass:** the home screen is back in a few seconds
     and the screen is at 60 again (`bash ~/chewbox/bin/chewbox-ctl.sh health`
     shows `screen=1920x1080@60.00`); the film shows in Continue Watching.
   - **Fail, send:** `bash ~/chewbox/bin/chewbox-ctl.sh player check; cat
     ~/.chewbox/player.log | tail -n 30; cat ~/.chewbox/player/list 2>/dev/null`
     and say what you saw and heard (no picture, no sound, stutter, keys dead).
3. Continue it: Continue Watching > the film > Continue. **Pass:** it starts
   a few seconds before where you stopped. Stop again after a minute.
   Start over: it starts at 0:00. Then let it run to its end (press 9, then
   Up until it ends): it leaves Continue Watching.
4. A show episode (Series, and one outside Series such as Twin Peaks). **Pass:**
   it plays from the bookmark; at its end the next episode starts on its own
   (Next skips there at once); Stop saves the episode you were on.
   - Page Down two minutes into an episode, watch the next one for a minute,
     Stop. **Pass:** both are in Continue Watching, each near where you left it.
   - A show recorded by MythTV (one that MythTV's Recordings also lists): play
     it from the home screen, Stop after a few minutes, then play the same
     recording from MythTV's own Recordings screen. **Pass:** MythTV offers to
     continue at about the same place (the two share the recording's own mark).
5. The remote's Home in the middle of a film. **Pass:** the film ends, the home screen shows, and Continue
   Watching has it at about where you were.
6. Hand-over: while a film plays, start another film from Control4. **Pass:** the first stops (its place
   saved), the second starts; only one player runs (`pgrep -a mpv` lists one).
7. MythTV's own side is unchanged: live TV and a recording from MythTV's own
   menus play in MythTV, with sound, as before.
8. Control4 (driver 1.5.0), with the room on. In Composer watch the driver's
   variables while a film plays from the home screen. **Pass:** PLAYBACK_STATE
   reads `playing` within a few seconds, `paused` after Pause, `stopped` after
   Stop (programming on Playback Started/Paused/Stopped fires the same way);
   Channel Up/Down and Guide do what their "Playing:" properties say, not the
   "Menus:" ones; Play on the touchscreen while it plays does not pause it.
   Pause it with OK on the remote, then press Play on the touchscreen at once:
   **Pass:** it plays again (and Pause twice leaves it paused).
9. While a film plays, open Netflix from Control4 (Launch App). **Pass:** the
   film stops first (Continue Watching has its place), Netflix opens, and no
   film sound plays behind it. The same for MythTV Recordings from Control4:
   **Pass:** MythTV's Recordings list stays in front, the home screen does
   not come back over it a few seconds later.
- If a video can't be played (a damaged file, say), a message "Could not play
  this video" shows for a few seconds and the home screen comes back;
  `player.log` says why.
- A DVD or Blu-ray folder or disc image still plays in the box's player:
  that is expected (`the box's player plays it` in `player.log`).
- **Undo:** `bash ~/chewbox/bin/chewbox-ctl.sh player off` (or Settings >
  Playback > Chew Box player off on the TV). Every film and show goes back to
  MythTV's player at once; `player on` brings ours back. Nothing else needs
  putting back: the player only reads the box's files and writes the same
  bookmarks MythTV keeps.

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
- A Chew Box driver added before Dec 5 2026 has no media player device and no
  HDMI connections (it was marked as its own proxy, "combo"), and updating it
  doesn't add them: remove it from the project first, then add this one fresh.
  In the tree it then shows with a **+** and a **Chew Box** media player under
  it; the HDMI outputs are on that one (Connections, Control/AV).
- Actions: **Test Connection** (prints `[Chew Box] test connection: OK` and
  the box's server version), **Refresh App List**.
- **Pass:** Status property reads Online; Driver Version reads 1.4.0;
  Installed Apps fills in with app names only. On this box (Dec 4) the box's
  list came back empty, so expect `(the box listed none; standard list)
  Amazon, AppleTV, ...`; Launch App then offers those names.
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
5. Mouse Mode (driver 1.4.1; the glide needs driver 1.4.2 and helper 1.4.1):
   in Netflix, on a page whose buttons the arrows can't reach, press **#**
   (or the button you set to Mouse Mode in **Playing: … key**). The pointer
   jumps to the middle of the screen; a tap moves it a little, a held arrow
   glides it (slowly at first, then faster) until you let go; OK clicks,
   Back ends Mouse Mode.
- **Pass (Mouse Mode):** Lua shows `-> mouse.setxy?960,540`, then a
  `mouse.<arrow>2x` per tap; the pointer shows on the TV and the click lands
  where it points. If the pointer does not jump to the middle, say so: it
  then starts where it last was (the box may not let its API place it).
- **Pass (glide):** Lua shows `-> /home/mythtv/chewbox/bin/chewbox-ctl.sh glide
  right` about 0.3 s into a hold and `... glide stop` on release; the pointer
  moves smoothly and stops within a hand's width of where you let go.
6. Arrow-key highlight in apps (bundle 1.4.1, optional). On the box:
   `bash ~/chewbox/bin/apply-appnav.sh --check`, then without `--check`.
   It adds one Chrome flag to the box's app launcher (backup saved;
   `--undo` puts it back). Close the app and open it again (an app that
   was already open keeps its old flags).
- **Pass (highlight):** on a Netflix or Hulu page the arrows now move a
  visible outline between its buttons and rows, and OK presses the one
  outlined; inside the playing video the arrows do what they did before.
  If `--check` says `not the stock script we know`, send me
  `/opt/System/bin/modbrowser` (pscp, as with mainmenu.sh).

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
own Record key). Answer the prompts as in stage 1 step 5: **Edit**, not OK;
a title; "[Movie]"; duration **5** ("1" would be 1 hour). If OK is pressed by
mistake, every Chrome closes; the keep-alive loop starts the home screen
again once nothing plays.
- What happens (seen Dec 4): "Stream Recording Started", then the box brings
  MythTV to the front at its list of apps; the app keeps playing and
  recording **behind** it, and the room goes quiet.
- **Pass:** `bash ~/chewbox/bin/chewbox-ctl.sh rec` prints a
  `rec=Netflix:0|...` line, `recording=Netflix:0`, `appopen=1` and
  `front=mythtv`. In Composer: RECORDING = 1, RECORDING_APP = Netflix, events
  Recording Started and App Closed (CURRENT_APP is empty: the app is no
  longer in front).
- If MythTV restarts within seconds of the start (it has happened on this
  box, and kills the recording): paste section E of the investigation sheet
  right away, then send me its file.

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
- Remote: MythTV is in front, so arrows, OK, Back, Menu, Guide, Left/Right
  and Stop work MythTV as usual (Lua shows them sent). Only if the recording
  app itself is brought to the front (`rec` prints `front=app`) are Left,
  Right, Scan, Page Up/Down, Play, Pause, Stop and Skip held back from it,
  and Ch ± and Yellow/Blue (Lua: `not sent while the app is recording:
  LEFT`); Up, Down, OK, Back and digits still go.
- Exit App (Red) is still sent. The box's key watcher ends once the
  recording starts, so expect nothing to happen. If it does ask "Warning:
  This app is recording - stop and exit?", choose **Cancel**. Note which
  happened.
- Room off: the recording is left alone (Lua: `room off: recording in
  progress, leaving playback alone`). Room on again.
- Don't press Home during a recording: the box's Home still clicks near the
  top-left corner of the screen, which may land on the recorded app.
- A recording can't be ended early from the remote: it runs to its timer.

**3. Timer end** (at the minute: ask for one minute more than you want)
- What happens (seen Dec 4): the box closes the app, the sound comes back,
  and the file is indexed in the background.
- **Pass:** `bash ~/chewbox/bin/chewbox-ctl.sh rec` prints `recording=`
  (empty) and `appopen=0`; Composer: RECORDING = 0, event Recording Stopped.
  About a minute later `ls /tmp/.xrandrlock.* 2>/dev/null` prints nothing
  (the keep-alive loop removed the screen-mode lock the recording set; the
  box leaves it).
- If the app is still open afterwards (`appopen=1`, the room silent): turn
  the room off; the driver closes it. Note that it happened.

**4. The file**
- It shows in the library once MythTV's scan has run (its video list may say
  "scanning" for a minute or two), plays, right title, picture and sound
  good, art.
- It plays in MythTV's own player: status `Video Playback is active (MAV)`
  (`(MFE)` for a recording filed under a season, which MythTV plays itself);
  Stop works the usual way.
- Mpv check, only if it plays in the box's other player instead (a file
  without an index: played before the indexing finished, or a recording
  that was cut off). On the box:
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

- Backup (`docs/CHEW-BOX-BACKUP.md`): `bash ~/chewbox/bin/chewbox-backup.sh check` (writes nothing),
  `settings` (database and settings to `~/storage/ChewBoxBackups`; copy the folder to the PC),
  `media` (films and recordings to a USB drive), `system` (the whole system disk), `verify <folder>`.
- State of everything, any time: `bash ~/chewbox/bin/chewbox-investigate.sh <label>` (read-only).
- Which recordings run now: `bash ~/chewbox/bin/chewbox-ctl.sh rec` (read-only).
- The Chew Box player (1.5.0): `bash ~/chewbox/bin/chewbox-ctl.sh player check` (read-only);
  `player off` gives films and shows back to MythTV's player, `player on` brings ours back;
  `tail -n 30 ~/.chewbox/player.log` says what it did with each play.
- Keep the home screen closed on purpose: `touch ~/.chewbox/kiosk-off`; `rm ~/.chewbox/kiosk-off` to resume.
- Reload the home screen: `DISPLAY=:0 wmctrl -F -a Modulus && DISPLAY=:0 xdotool key F5`.
- Home hook: `bash ~/chewbox/bin/apply-braun-hook.sh --check` / `--undo`.
- Restart the box: `/opt/System/bin/boot r`, or `sudo reboot` when the box is
  overloaded (`systemctl reboot` asks for root's password).
- Is the box healthy? `bash ~/chewbox/bin/chewbox-ctl.sh health` (safe even
  when it is overloaded). Healthy: a load of a few, `dbwaiting=` 0-2,
  `dbkilled=0`, `screen=1920x1080@60.00` at the menus. `dbkilled=` above 0
  with a high load and many `dbwaiting` is the database pile-up (reference,
  section 9): only a reboot clears it.
- The :6555 server answering? `curl -s -m 5 -d 'cmd=api://sys.svrversion'
  http://localhost:6555/` prints its version. (`ss -ltn` may not list it.)
  Restart it: `/opt/System/bin/httpsrv.sh r`.
- Screen at 60 Hz now: `DISPLAY=:0 xrandr --output HDMI-1 --primary --mode
  1920x1080 --rate 60`. No picture at all: first check which Just Add Power
  input the box is plugged into.
- Display settings for the Just Add Power chain (reference, section 10).
  Read them: `grep -E '^(switch4k|mpswitch4k|stswitch4k|stickyfps|fixedresfps|mfegui4k|srecqual)=' ~/.scripts.cfg; cat ~/.xresrc`.
  Set them (copy first; `switch4k` must come before `mpswitch4k` and
  `stswitch4k`, because setting it wipes their lines):
  ```bash
  mkdir -p ~/chewbox/backup && cp ~/.scripts.cfg ~/chewbox/backup/scripts.cfg.before-display-plan && cp ~/.xresrc ~/chewbox/backup/xresrc.before-display-plan
  S=/opt/System/bin/settings; $S -set fixedresfps= ; $S -set stickyfps=n; $S -set switch4k=n; $S -set mpswitch4k=y; $S -set stswitch4k=n; $S -set mfegui4k=n
  sed -i 's/^fps=.*/fps=60.00/' ~/.xresrc; DISPLAY=:0 xrandr --output HDMI-1 --primary --mode 1920x1080 --rate 60
  ```
  Undo: `cp ~/chewbox/backup/scripts.cfg.before-display-plan ~/.scripts.cfg; cp ~/chewbox/backup/xresrc.before-display-plan ~/.xresrc`.
- A USB keyboard on the box: Alt+6 restarts it, Alt+F6 powers it off, Alt+8
  restarts its services. No page can block these.
