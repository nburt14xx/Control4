# Chew Box: install 1.4.0 (paste sheet)

This installs the revised 1.4.0: the home screen and helper on the box, then
the Control4 driver. The details and what to do if something fails are in
the runbook ([CHEW-BOX-HOME-RUNBOOK.md](CHEW-BOX-HOME-RUNBOOK.md)), stage 2
onward. This sheet is the short path.

You need two files from the chat: `chewbox-bundle.tgz` and `chewbox.c4z`.
Save both in one folder on the PC and open a Command Prompt there.

**PC** = that Command Prompt. **Box** = the session that `plink` opens.

The Home-button hook waits for now. Your box's Home script is a newer version
than the hook knows (`chrome -k live`), so step D only checks it and
collects two files for me. Everything works without the hook; after Home, the
home screen just takes about half a minute to come back.

---

## A. Copy the bundle and log in

**PC:**
```
pscp chewbox-bundle.tgz mythtv@192.168.1.72:
```

**PC:**
```
plink -ssh mythtv@192.168.1.72
```

## B. Unpack, and check that it is the new bundle

Nothing playing, nothing recording. This must print nothing:

**Box:**
```bash
pgrep -af /tmp/gsr-record
```

**Box:**
```bash
rm -rf ~/chewbox-pkg && mkdir -p ~/chewbox-pkg && tar xzf ~/chewbox-bundle.tgz -C ~/chewbox-pkg && grep -c front_now ~/chewbox-pkg/bin/chewbox-ctl.sh
```
It should print `3`. If it prints `0`, the old bundle is still on the box:
redo A with the new file.

## C. Install

**Box:**
```bash
bash ~/chewbox-pkg/install.sh
```
Expect something like this (no line starts with `STOP:`):
```
previous files kept in: /home/mythtv/braun.prev-<date>     <- write this down (Undo)
moved out of /home/mythtv/bin (the box's own folder): braun-launch.sh
--- Chew Box settings helper:
version=1.4.0
...
homehook=no
recording=
poster thumbnails: building in the background
WARNING: /opt/System/bin/mainmenu.sh is the stock one. ...
Installed (version 1.4.0).
```
- `homehook=no` and the WARNING are expected tonight (see the top).
- A `note: could not move ...` line is fine (the old copy stays, unused).
- The TV reloads to the home screen. Settings > About shows Chew Box UI 1.4.0
  and Settings helper 1.4.0.

## D. Home hook: check only, and send me two files

**Box** (changes nothing):
```bash
bash ~/chewbox/bin/apply-braun-hook.sh --check
```
Expected: `hook: ... is not the stock script we know (...)`. Do **not** run it
without `--check` tonight.

Then, on the **PC** (a second Command Prompt in the same folder, or after `exit`):
```
pscp mythtv@192.168.1.72:/opt/System/bin/mainmenu.sh .
```
```
pscp mythtv@192.168.1.72:/opt/System/bin/chrome .
```
Drop `mainmenu.sh` and `chrome` into the chat, along with the line `--check`
printed. I'll teach the hook this version while you go on testing.

## E. Restart

**Box:**
```bash
/opt/System/bin/boot r
```
The box settles on the Chew Box home screen by itself. If the MythTV menu
comes up over it late in the start, the home screen comes back within about
1.5 minutes. Log in again (`plink`, as in A), then:

**Box:**
```bash
grep Exec ~/.config/autostart/braun-home.desktop; pgrep -af 'chewbox-ctl.sh watch'
```
The first line ends `/home/mythtv/chewbox/bin/braun-launch.sh`; the second
shows the keep-alive loop running.

Then the runbook's stage 3 keep-alive checks, and stages 4 to 7 (app tiles,
Continue / Start over, playlists and search, settings).

## F. Control4 driver

Composer Pro: **Driver > Add or Update Driver or Agent**, pick `chewbox.c4z`
(the one from Dec 5, 67,205 bytes). The Chew Box already in the project was
built as its own proxy ("combo"), so Composer gave it no media player and no
HDMI connections: remove it (System Design, right-click, Remove), then add
Chew Box to the Media Room fresh. It shows with a **+** and a Chew Box media
player under it. Type the IP (192.168.1.72), set **Debug = Print**, and in
Connections > Control/AV select the media player under it and bind
**Video - HDMI Out** and **Audio - HDMI Out** to what the box plugs into.
- Actions: **Test Connection** (prints `[Chew Box] test connection: OK`),
  **Refresh App List**.
- Status reads Online; Driver Version 1.4.0. Installed Apps most likely reads
  `(the box listed none; standard list) Amazon, AppleTV, ...`: your box's
  app list came back empty in the investigation, so the driver uses the
  standard names. Launch App offers those.

Then the runbook's stages 9 and 10 (remote and touchscreen; room on and off).

## G. A recording, with the new driver (runbook stage 11, steps 1 to 4)

Same prompts as last night: **Edit** (never OK), a new title, "[Movie]", and
**6** for a 5-minute recording (the timer ends on the minute, so ask for one
minute more). What should happen now:
- After "Stream Recording Started", MythTV comes to the front at its list of
  apps. Composer: RECORDING = 1, CURRENT_APP empty.
- The Control4 remote works MythTV during the recording (arrows, OK, Back,
  Left/Right). Launch App, Play Library Item, Stop Playback and Web Browser
  are refused (event Refused While Recording).
- At the timer the box closes the app and the sound comes back. RECORDING = 0.
- The recording plays from the library in MythTV's own player.

If MythTV restarts right as the recording starts, paste section E of
[CHEW-BOX-INVESTIGATE-TONIGHT.md](CHEW-BOX-INVESTIGATE-TONIGHT.md) right away.

## Send back

- The installer's output (C) and the `--check` line (D).
- `mainmenu.sh` and `chrome` (D).
- For any step that failed: which step, and what the runbook says to send
  for it.
