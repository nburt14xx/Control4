# Chew Box: at-home runbook

One step at a time. Each step has a **pass check**, **what to send back if it
fails**, and **how to undo it**. Don't start a step until the one before it
passes. Stages 0-1 change nothing on the box.

Files needed on your PC: `chewbox-bundle.tgz` and `chewbox.c4z` (latest build).
Connect with `plink -ssh mythtv@192.168.1.72` (it asks for the password).

---

## Stage 0. Unpack (nothing is installed yet)

Copy the bundle to the box (`pscp chewbox-bundle.tgz mythtv@192.168.1.72:`), then on the box:

```bash
mkdir -p ~/chewbox-pkg && tar xzf ~/chewbox-bundle.tgz -C ~/chewbox-pkg
```

## Stage 1. Investigate (read-only)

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
3. Stop it. Open Netflix, play something for 30 s:
   ```bash
   bash ~/chewbox-pkg/bin/chewbox-investigate.sh app
   ```
4. With that still playing, press Record on the remote and go through the
   box's own prompts (title, 5 minutes). Once it says it is recording:
   ```bash
   bash ~/chewbox-pkg/bin/chewbox-investigate.sh recording
   ```
   Let the 5 minutes finish, wait one more minute, then:
   ```bash
   bash ~/chewbox-pkg/bin/chewbox-investigate.sh after
   ```
   (a new label, so the first idle file is kept for comparison.)
5. Close the app. Turn the TV and receiver off with their own remotes, wait
   1 minute, then:
   ```bash
   bash ~/chewbox-pkg/bin/chewbox-investigate.sh tvoff
   ```
   Turn them back on.

Send back the six `~/chewbox-investigation-*.txt` files (from the PC:
`pscp mythtv@192.168.1.72:chewbox-investigation-*.txt .`).

**What these answer**

| Question | Where |
|---|---|
| Real hardware: processor, memory, disks, graphics chip, what it can encode/decode | section 9 |
| Which recorder the box uses, its quality setting, what a finished recording contains | 5 |
| What one recording costs in load (sets how many can run at once) | 1, `recording` run |
| Exact status lines while idle / movie / app / recording (the driver reads these) | 1 |
| Is the Home-button hook in place, and what exactly it changed | 2 |
| Do the app tile names find their launchers (Disney+, Paramount+ ...) | 4 |
| Where resume points live and whether file names match (Continue / Start over) | 7 |
| Can performance mode work (permissions) | 8 |
| Display/sleep behaviour for overnight recording; is `/tmp` wiped at boot | 3, 6, `tvoff` run |
| Does the timer-ended recording close properly (seekable, full frame count) | 5, `after` run |

**Stop here. Nothing gets installed on the box yet.**

## Stage 1b. Revise the code from what we learned (expected, not optional)

Everything built so far was written without seeing the real box. Treat the
current bundle and driver as a first draft: the investigation results will
almost certainly mean edits, and the build installed in stage 2 is the
revised one, not today's.

1. I go through the six files against the list below and say what matched
   and what didn't.
2. Code is corrected, tests updated, a new bundle and driver are built.
3. Anything new the results turn up (things worth adding, not just fixing)
   goes on the "Found during investigation" list in the roadmap, and we
   decide together which of those go in now and which later.
4. Only then stage 2, with the new files.

**Assumptions most likely to need changing**

| Assumption in the code today | Result that would change it |
|---|---|
| Status lines look like "Video Playback is active (MFE)", "(App open: Netflix:0)" | Different wording in the movie / app / recording runs |
| App tiles launch by file-name stem (Disney, Paramount ...) | Section 4 shows a name finding no launcher, or the wrong one |
| Resume points: `bookmarkdb` + `filemarkup`, frame count / frame rate | Section 7 shows other columns, units or file-name forms |
| The Home-button edit is in place and keeps the home screen alive | Section 2 shows stock, or an edit that does something else |
| Home screen window is titled "Modulus" | Window list in section 1 |
| Recorder is the newer one, HEVC, 30 fps, up to 3 windows | Section 5 and the recording run |
| The box is limited to 1080p and has no heavy upscaling headroom | Section 9 (graphics chip, encode/decode list, load) |
| Performance mode can be switched (permissions) | Section 8 |
| The old profile in `/tmp` is wiped at boot | Section 3 |

Manual recording working in step 4 is also the gate for all recording work later.

---

## Stage 2. Install the home screen and helper

**First:** nothing playing, nothing recording (`pgrep -af gsr-record` prints
nothing; no TV recording running or due in the next few minutes).

Copy the **revised** bundle from stage 1b and unpack it fresh, then install:

```bash
rm -rf ~/chewbox-pkg && mkdir -p ~/chewbox-pkg && tar xzf ~/chewbox-bundle.tgz -C ~/chewbox-pkg
bash ~/chewbox-pkg/install.sh
```

- **Pass:** prints the version I give you with the revised build, `upscale=off` (or `on`), `homehook=yes`, no
  WARNING. TV reloads to the home screen; apps and Continue Watching show.
- **Fail, send:** the installer's full output; a photo of the TV.
- **Undo:** the installer prints `previous files kept in: <folder>`. Copy
  `index.html`, `app.css`, `app.js` from that folder to `~/braun/`, then press F5.

Try with the keyboard/remote before going on: arrows move, OK opens, Back
returns, Menu jumps to the sidebar. Open each tab once.

## Stage 3. Reboot (new launcher, persistent settings)

**First:** nothing playing, nothing recording (same check as stage 2).

`sudo reboot`.
- **Pass:** the box settles on the Chew Box home screen by itself; app order
  is as before (if it reset, arrange once, reboot again, confirm it sticks).
- **Fail, send:** `bash ~/bin/chewbox-investigate.sh` output (sections 1-3).
- **Undo:** old launcher back: `cp <kept folder>/braun-launch.sh ~/bin/` and reboot.
  To stop the home screen starting at boot (rename, don't delete):
  `mv ~/.config/autostart/braun-home.desktop ~/braun-home.desktop.off`.

## Stage 4. App tiles

Open each tile, Back/Home out of each. Disney+ and Paramount+ especially.
- **Pass:** every tile opens its app; Home returns to the home screen with
  the screen still alive.
- **Fail, send:** which tile; the `app` investigation file taken while it should be open.

## Stage 5. Continue / Start over

Play a movie 2 minutes, stop, go Home. Wait a minute.
- **Pass:** it shows in Continue Watching with a bar; the poster sheet says
  "Continue from 0:02:.."; Continue resumes there; Start over starts at 0:00
  and the bar clears.
- **Fail, send:** `bash ~/bin/chewbox-investigate.sh resume` (section 7) taken right after.
- Repeat once with a TV episode.

## Stage 6. Playlists, Search, Movies

Add two movies and an episode to "Christmas"; Play all; let the first end (or
skip near its end).
- **Pass:** "Up next" appears on the home screen in front, the next item
  starts, and the episode does not roll into the series' following episode.
- Search: type three letters with the D-pad; results open. OK then OK again on
  the Recordings filter box leaves it.

## Stage 7. Settings

- Upscaler on, play a DVD rip or 720p file, compare with off.
- Performance mode on/off. If it says it needs permission, tell me (one-line fix).
- **Undo:** both switches turn back off; nothing else is changed.

## Stage 8. Control4 driver: load and connect

Composer Pro: add `chewbox.c4z`, add Chew Box to the room, bind HDMI video and
audio ("Video - HDMI Out", "Audio - HDMI Out"), type the IP, set **Debug = Print**.
- Actions: **Test Connection** (prints OK + version), **Refresh App List**.
- **Pass:** Status property reads Online; Installed Apps fills in.
- **Fail, send:** the Lua output window text.
- **Undo:** remove the driver from the project.

## Stage 9. Remote and touchscreen, one group at a time

Set **Debug = Print** again first: it turns itself off after 2 hours (check:
Actions > Print Status prints a line). Same before stage 10.

Watch the Lua output while pressing. Any line `ignored proxy command X` is a
button I need to map: send me the list.
1. Arrows, OK, Back, Menu on the home screen (tap, then hold an arrow).
2. Same inside Netflix.
3. Play, Pause, Stop (■ pauses in apps), skip, scan in an app and in a movie.
4. Colored buttons, channel up/down, DVR, Guide, Info, *, #.
- **Pass:** each press moves once (no double moves), holds repeat and stop.

## Stage 10. Room on / room off

- Room on with nothing playing: home screen shows.
- Room on while a movie plays: it keeps playing.
- Room off while an app plays: app closes. While a recording runs: it is left alone.
- Launch App from Composer programming: opens, remote stays responsive.
- Pause/Play from the remote: the PLAYBACK_STATE variable follows.

## Stage 11. Recording (only after stages 1 and 4 pass)

In order, each proven before the next:
1. Manual recording end to end (done in stage 1): file plays, right title,
   picture and sound good, appears in Recordings with art.
2. One scripted recording from the PC session while an app plays (I'll give
   the exact command once stage 1 shows which recorder this box uses).
3. One-press Record in the UI/driver.
4. The three background tests (covered window, TV off, other app launched).
5. Queue / auto-record.

---

## Always available

- State of everything, any time: `bash ~/bin/chewbox-investigate.sh` (read-only).
- Previous UI: copy the three files from the oldest `~/braun.prev-*` folder to `~/braun/`.
- Stock Home button: `sudo cp /home/mythtv/braun/mainmenu.sh.stock.bak /opt/System/bin/mainmenu.sh`
  and `mv ~/.config/autostart/braun-home.desktop ~/braun-home.desktop.off`.
