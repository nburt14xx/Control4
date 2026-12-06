# Chew Box

Custom experience for the Modulus M2 media server ("Chew Box"). See
[`../docs/CHEW-BOX-ROADMAP.md`](../docs/CHEW-BOX-ROADMAP.md) for the plan and
[`../docs/CHEW-BOX-HOME-RUNBOOK.md`](../docs/CHEW-BOX-HOME-RUNBOOK.md) for the
at-home steps. Version 1.5.0.

## Layout

- `braun/` — the on-screen UI (Braun / Dieter Rams style). Plain HTML/CSS/JS,
  served by the box's `:6555` server and shown full-screen in a Chrome kiosk.
  Talks to the Modulus HTTP API (`POST cmd=api://...`) and to our helper. This
  is the single UI intended to run on both the TV and (later) the Control4
  touchscreen.
- `scripts/`
  - `braun-launch.sh` — boot launcher, run at login from
    `~/.config/autostart/braun-home.desktop`. Starts the kiosk (with speed
    flags that keep the home screen warm behind apps), keeps it in front of
    the stock MythFrontend at boot, runs `chewbox-ctl.sh boot` and starts the
    keep-alive loop (`chewbox-ctl.sh watch`).
  - `chewbox-ctl.sh` — settings helper used by the UI and the Control4 driver
    (see "What the helper does").
  - `apply-braun-hook.sh` — adds the Home-button hook to the box's
    `/opt/System/bin/mainmenu.sh`; `--check` only says what it would do,
    `--undo` puts the box's own copy back. A separate, optional step: the
    installer does not run it.
  - `apply-appnav.sh` — arrow keys that highlight and press links and buttons
    inside the streaming apps: adds Chrome's `--enable-spatial-navigation` to
    the one stock flags line of the box's app launcher
    (`/opt/System/bin/modbrowser`); `--check`, `--undo` and the backup work as
    for the hook. Optional; the installer does not run it. Pages that use the
    arrows themselves (video players, TV-style pages) keep them. The Control4
    driver's Mouse Mode covers pages where that is not enough.
  - `install.sh` — installs or updates the UI and the scripts (see "Install /
    update").
  - `chewbox-backup.sh` — backup of the box (`docs/CHEW-BOX-BACKUP.md`): `check`
    (writes nothing), `settings` (the database through the box's own dump tool,
    the home folder without media and caches, `/opt/System`, `/etc`, a list of
    every media file), `system` (adds every file of the system disk and its
    partition layout, via sudo), `media` (rsync of the storage folder to a USB
    drive it opens and closes itself; only what is new), `verify`. Runs without
    install; writes only its own new folder, deletes nothing.
  - `chewbox-investigate.sh` — read-only investigation for the runbook. Writes
    one file per run: `~/chewbox-investigation-<label>.txt`.
  - `diagnostics.sh` — read-only; display/GPU/codec/recording/audio/server
    facts. The investigation script runs it too.
- `build-bundle.sh` — builds `dist/chewbox-bundle.tgz` (UI, the seven scripts
  above in `bin/`, and `install.sh`).
- `test/`
  - `test_ctl.sh` — tests `chewbox-ctl.sh` against a fake database, process
    list, CPU folder and cover-art folder.
  - `test_hook.sh` — tests `apply-braun-hook.sh` (add, second run, undo,
    refusals) and what the hooked script does, with fake `ps`, `wmctrl`,
    `xdotool`, `chrome` and `sudo`.
  - `test_appnav.sh` — tests `apply-appnav.sh` (add, second run, undo, a link,
    refusals) on a stand-in for the box's `modbrowser`.
  - `test_install.sh` — tests `install.sh` in a fake home folder: an update
    over a 1.3.0 layout, a second run, and a bundle with a missing file.
  - `test_backup.sh` — tests `chewbox-backup.sh` on a fake box (home folder,
    storage folder with links and the database's live files, stand-ins for the
    box's dump tool, sudo, the disks and USB drives): each part, what is left
    out, failures, no room, the system disk, media copies and the USB cases.
  - `fixtures/mainmenu-standin.sh` — a stand-in for the box's `mainmenu.sh`,
    written for the hook tests: only the three stock lines the hook attaches
    to. The box's own file is not part of this project.
  - `ui/` — `mock.js` (fake box API, answers shaped like the real server's)
    and `run.js` (Playwright: drives the UI with arrow keys / OK / Back like
    the remote).

Run the tests from the repo root:

```bash
bash chew-box/test/test_ctl.sh
bash chew-box/test/test_hook.sh
bash chew-box/test/test_install.sh
bash chew-box/test/test_appnav.sh
bash chew-box/test/test_backup.sh
node chew-box/test/ui/mock.js "$PWD/chew-box/braun" 8765 &   # then, once it is up:
node chew-box/test/ui/run.js                                   # needs Playwright
```

CI runs the script tests, the driver tests and the UI tests.

## What the helper does (`chewbox-ctl.sh` 1.5.0)

It lives in `/home/mythtv/chewbox/bin`, our own folder. (`~/bin` on the box
is a link to the box's `/opt/System/bin`, which belongs to the box's
updater.) The UI and the driver only ever send one of these fixed commands.
Saved choices are kept in `/home/mythtv/.chewbox`. Every setting change can
be switched back with the same command.

| Command | What it does |
|---|---|
| `status` | `key=value` lines: `version`, `upscale`, `perf`, `thumbs`, `homehook` (is `mainmenu.sh` hooked), `appnav` (has the box's `modbrowser` the app highlight), `cbplayer` (the Chew Box player: `on`, `off`, or `n/a` without mpv), `recording`. It also puts a saved upscaler back and clears a stale screen-mode lock, unless `CHEWBOX_READONLY=1` is set (the investigation script sets it). |
| `upscale on\|off\|toggle` | MythTV upscaler: bicubic (on) or the box's own values (off). |
| `perf on\|off\|toggle` | CPU governor: `performance` (on) or what it was before (off). |
| `thumbs` | Builds 360-px poster copies in the background. |
| `library` | The whole library as JSON in one call: season/episode, running time, resume point, category, content type and file hash. Trailers and the box's bookmark copies of discs are left out. The resume point is where the box really resumes (it starts 240 frames, about 10 s, before the saved mark). |
| `startover <id>` | Forgets the item's saved position, then plays it (in the Chew Box player: from the start, the show's following episodes after it). It removes the box's record of the place and MythTV's own mark of the file; for a show that is a MythTV TV recording, that recording's own mark too (its cut list and commercial marks stay). It does not use the box's `bookmark-manage.sh -c`, which gives up outside the folders it knows and removes every mark of a recording it matches by title. |
| `play <id>` | Plays one item alone (no next episode). Used by playlists. |
| `open <id>` | Plays an item; a show's following episodes come after it. From 1.5.0 all three use the **Chew Box player** (below); with `player off`, or without mpv on the box, the box's own player as before. Each answers at once (`<verb>=<id>`); `<verb>=recording` and nothing played while a stream recording runs. |
| `player on\|off\|toggle\|status` | The Chew Box player for library plays (`on`, the default) or the box's own player (`off`). Answers `cbplayer=on\|off\|n/a`. Also on the TV: Settings > Chew Box player. |
| `player stop` | Ends the Chew Box player only, keeping its place (`stop=chewbox`), or does nothing (`stop=none`). The driver sends it before it opens an app, the web browser or a MythTV screen, which would not end it; the screen rate comes back, but the home screen is left behind what Control4 opens. |
| `player play\|pause` | Sets the Chew Box player playing or paused outright (`play=chewbox`, `pause=chewbox`; `=none` when it is not running). Control4's Play and Pause use these: the box's own key is one toggle. |
| `player check` | For a look over SSH: `cbplayer=`, `mpv=` (its version), `python3=`, `ffprobe=`, `sound=` (PipeWire's default output), `screen=`, `playing=`, and the player's last log lines. |
| (log) | `~/.chewbox/player.log`: what each play did (the queue, the frame rate and the screen change, how it ended, what was saved or cleared). mpv's own messages: `~/.chewbox/player/mpv.log` (the last play). |
| `front` | Brings the Chew Box home screen in front of the MythTV menu. While a library video plays in a window of its own (below) it answers `front=player` and raises nothing. |
| (log) | `~/.chewbox/front.log` (1.4.3): a line each time a window fix looks or acts: which player window, which window had the keyboard, what was raised. The last 300 lines are kept. |
| `mythtv` | Brings MythTV's own window to the front (for MythTV screens opened from Control4). |
| `rec` | Stream recordings running now, read from the process list: `recording=<App>:<n>,...` plus one `rec=` line each (app, seconds running, length, file name). Also `altplay=1` while a library video plays in the Chew Box player or in the box's other player, Mpv (see `stop`), `cbplay=` the Chew Box player's state (`playing`, `paused`, `busy` while it gets ready or saves, empty when not running: the box's status line calls it stopped, so the driver takes this), `appopen=1` while an app window is open (the box's status line calls an open app "stopped" once MythTV's music player has played), and `front=` for the window that has the keyboard: `app`, `mythtv`, `home`, `player` or `other` (empty without an answer from X). While a recording runs the box keeps MythTV in front and the app behind it, so remote keys belong to MythTV. |
| `stop` | Ends the Chew Box player, keeping the position (`stop=chewbox`; the screen rate and the home screen come back), or a library video playing in the box's Mpv player with the box's own `movie-play -k`, then brings the home screen back in front once the box has finished (as after any other video); does nothing otherwise (`stop=alt` / `stop=none`). The box's Stop request only ends MythTV and its main player; Mpv plays .mkv files that have no index yet: a stream recording while it is being written or before the box has indexed it after its timer, or one that was cut off. The driver sends this with every Stop. |
| `boot` | Re-applies saved settings, re-links `/braun`, clears a stale lock, saves positions a Chew Box player that died with the box left behind and places the database did not take earlier (`~/.chewbox/player/keep`), builds thumbnails. The launcher runs it at login. |
| `watch` | The keep-alive loop (below). Started by the launcher and the installer; only one copy runs. |
| `health` | `load=`, `dbwaiting=` (the box's `Mysql` wrapper calls waiting), `dbkilled=` (database connections stuck in "Killed"), `screen=` (mode and rate). Safe to run while the box is overloaded: each check gives up after a few seconds (`?`). Healthy: a load of a few, `dbwaiting` 0-2, `dbkilled=0`, `screen=1920x1080@60.00` at the menus. |
| `audioshare off\|status` | **Withdrawn in 1.4.5.** 1.4.4's `audioshare on` redefined the `hdmi` ALSA device in `~/.asoundrc` as the PipeWire plugin so the film player could share it. PipeWire opens its own HDMI sink by that same name and reads the same file, so it was sent back to itself and the sound server hung (`pactl` and every player with sound stalled). `on` now refuses; `off` removes the block; the installer removes it too. |
| `glide up\|down\|left\|right\|stop` | Mouse Mode (driver 1.4.2): while an arrow is held, one `xdotool` glides the pointer a few pixels every 16 ms, slowly at first, up to about 1,400 px a second; `stop` (the arrow let go) ends it at once. It ends by itself after 6 s. |
| `player-front` | Started by `play`, `open` and `startover` (below); not for callers. |
| `player-run` | The Chew Box player's background run (below); started by `play`, `open` and `startover`; not for callers. |

**The Chew Box player (1.5.0).** Library films and shows started from the home
screen or from Control4 play in mpv, run by the helper, instead of the box's
player (`movie-play`, then `mythavtest`, MythTV's video player). On this box
that player played films mute ("audio not configured": it opens the HDMI sound
device directly while PipeWire holds it) and picked the screen rate from the
folder a file sits in rather than from the file (a 30 fps recording kept under
Movies played at 23.98 Hz, dropping frames). The Chew Box player:

- sends its sound through PipeWire, like the apps and MythTV's own player
  (mpv's pulse output, else ALSA's default, which is PipeWire too), mixed down
  to 2 channels (the Just Add Power link takes stereo PCM);
- decodes on the graphics chip (VAAPI), full screen, kept above the home screen;
- sets the screen to the file's own rate with the box's own tool (`xres`):
  23.976 fps at 23.98 Hz, 24 at 24, 25 at 25, 29.97 at 59.94, 30 at 60, and
  puts the box's own setting back after (`xres` with no size), also after one
  film has handed over to another at the same rate; TV recorded interlaced is
  de-interlaced;
- starts where the box's own bookmark says (the same rule as the box: 240
  frames before the mark) and saves to it when stopped (bookmarkdb, written
  the way `bookmark-manage.sh` writes it, keeping MythTV's own fields), so
  "Continue from" stays right here and in the box's menus. A video watched to
  its end (or stopped in its last 5 %, at least the last minute, at most the
  last quarter) has its mark cleared; one stopped in its first 30 s keeps the
  mark it had. The new record is written before the old one goes, so a failed
  write never loses the place; when the database does not answer, the place
  is kept until it does: the item's next play starts there, and it is saved
  at the end of a later play or at boot (no play waits on it), unless another
  player saved a newer mark of the item meanwhile. A show that is a MythTV TV
  recording (its library file is a link to the recording's file) keeps its
  place with the recording, as the box does: it starts from the recording's
  own mark and saves there too (and in bookmarkdb, for Continue Watching). It
  is found by its file, not by title and episode as the box does, so two
  unnumbered recordings, or a film and a recording of one name, never share a
  mark;
- queues a show's following episodes (`open`, `startover`; each episode once,
  from its own mark; two shows of one name kept apart by their online id; a
  special only with the later specials); `play` plays one item alone
  (playlists); Page Down/Up moves between them, each keeping its own place;
- stops anything else first: the box's player (`movie-play -k`), an open app
  (`app -k`, never during a recording: refused before), MythTV's playback,
  and waits for them to finish putting the screen back before it sets its own;
- tells Control4 what it does (driver 1.5.0): the helper's `rec` says playing
  or paused, so PLAYBACK_STATE, the Playback Started/Paused/Stopped events and
  the "Playing:" key bindings follow it, Play and Pause set it playing or
  paused outright (never a toggle), and an app or MythTV screen opened from
  Control4 ends it first and stays in front;
- shows a short message on the TV, the box's way, when a video can't be played
  (mpv can't read the file, the item is gone, the database does not answer),
  then puts the screen and the home screen back.

Keys (the box's server types each remote key into the window in front):
OK/Select and Play/Pause pause and resume, Right/FF +30 s, Left/Rew -10 s,
Up +5 min, Down -5 min, Skip forward/back ±10 min, Page Up/Down the previous
/ next episode, 1-9 jump to 10-90 % (0: the start), Menu and Info show the
title and time, Subtitles cycles subtitles, Tab cycles the audio track, Exit
ends it (keeping the place). Volume and mute stay with the box. Stop and
Home end it too: from Control4 (driver 1.5.0) the helper ends it first, so
it saves and puts the screen back itself, and a play still starting is called
off; the box's own Home ends every mpv in any case. A
watcher on mpv's control socket keeps the last position all along, so a
killed mpv is saved as well, and a player that died with the box is saved at
the next play or boot.

Not taken (the box's player plays them, as before): disc images and folders
(they need the box's disc support), the box's small link files, and anything
when mpv is missing or the player is switched off (`player off`, or Settings
on the TV). Nothing of the box is changed: MythTV still records and plays live
TV, and the box's own menus use its own player.

**Library videos in their own window.** The box plays a library video in
MythTV's own player only when it is a TV recording (`.ts`) or an episode in the
Series or Stream Recordings folders. Everything else (films, and shows kept
elsewhere, such as Twin Peaks) plays in `mythavtest` or in Mpv, in a window of
its own that the box shows but never gives the keyboard. The home screen is a
full-screen window, and the window manager keeps the full-screen window that
has the keyboard on top: the video played behind the home screen (sound, no
picture) and the remote's keys went to the home screen. So for two minutes
after `play`, `open` or `startover` the helper watches for the player's window
and gives it the keyboard (`wmctrl -i -a`), which brings it in front; only from
the home screen, MythTV's menu or the bare desktop, never from one of the box's
dialogs, and at most 10 times. It stops once the player has kept the keyboard
for 10 s or the video ends.

**Database calls.** Every database question goes through the box's `Mysql`
wrapper with `-f` and a time limit (5 s; the library list 9 s, then 3 s for
the plain list). Without `-f` the wrapper waits, with no limit, until no other
query runs; a connection stuck in "Killed" made that wait endless, and on the
box in Dec 2026 every caller piled up behind it (a load of 388, the box's
command server and the Control4 driver no longer answering) until a reboot.

`play`, `open` and `startover` answer `<verb>=recording` and do nothing while a
stream recording runs. Both players close the open app before they start, and
during a recording that is the app being recorded.

The keep-alive loop checks every 10 seconds:
- the `/.t/htsrv/braun` link: the box's web server empties its folder every
  time it restarts, not only at boot;
- a new MythTV window (late at boot, or MythTV restarted) that covers the home
  screen while nothing plays and MythTV is at its main menu: the home screen
  comes back in front, once;
- the home screen closed by something (Home on a box without the hook, a box
  tool that closes every Chrome, a crash) while nothing plays and MythTV is at
  its main menu (where Home leaves it): it is started again, at most once in
  5 minutes. To keep it closed on purpose:
  `touch ~/.chewbox/kiosk-off` (`rm` that file to resume);
- every minute: a screen-mode lock (`/tmp/.xrandrlock.*`) is removed once it
  is older than a minute and no recorder runs. The box sets it when a stream
  recording starts, and a recording that ends on its timer leaves it behind.
  It would stop library movies switching to 4K or to the film's frame rate;
- a library video playing in a window of its own with the home screen over it
  (a play the helper didn't start, such as the driver's): the video gets the
  keyboard back, once per window, so a home screen brought up on purpose stays;
- every 2 minutes: a saved upscaler "on" is put back after the box reset it;
- every 10 minutes: if the Home hook was added with `apply-braun-hook.sh` and a
  box update brought back a stock `mainmenu.sh`, the hook is added again; the
  same for the app highlight (`apply-appnav.sh`, the box's `modbrowser`).

## What the UI does (1.5.0)

- **Home**: apps (arrange with the D-pad), Continue Watching with progress
  bars, in-progress titles first; OK resumes where you left off.
- **Movies / Recordings**: poster wall with All / Movies / Shows / Playlists.
  OK plays at once (1.4.3): a film from where it was left, a show from its
  episode in progress, or else from its first episode. (The card with
  Continue / Start over / Episodes / Add to playlist is no longer shown; its
  code stays for a later setting.) A title counts as a show only when its
  items are episodes, so two films with the same name (a remake) stay two films.
- **Playlists**: Recordings → Playlists chip. Presets (Christmas, Halloween…)
  or a typed name; reorder, remove, rename, delete; Play all with "Up next".
  Items are remembered by their file, so they still find the right file after
  the box renumbers its library. Saved in the kiosk's browser profile
  (`~/.config/braun-kiosk`).
- **Search**: on-screen keyboard; apps, titles, episode names.
- **Settings**: Chew Box player (on: films and shows play in Chew Box's own
  player; off: the box's own player again), upscaler, performance mode, reduce motion, refresh library,
  build poster thumbnails. About shows the versions (the box's server version
  in full), a missing Home hook, and a recording that is running.
- **During a stream recording** app tiles, library play, Continue, Start over
  and playlists do nothing and say why: opening anything would close the app
  being recorded.
- A second OK on an app tile while that app is starting is ignored (a second
  launch would restart it).
- Library items play through the helper. Without the helper the UI falls back
  to the box's own requests: titles and art only, no resume points, trailers
  and same-name films are not sorted out, and Start over does not work.

The UI is served at `http://localhost:6555/braun/` on the box.

## Install / update on the box

Build (or download from CI) `dist/chewbox-bundle.tgz`, copy it to the box
(`pscp` on Windows). Best with nothing playing and nothing recording
(`pgrep -af gsr-record` prints nothing). Then on the box, as `mythtv`:

```bash
mkdir -p ~/chewbox-pkg && tar xzf ~/chewbox-bundle.tgz -C ~/chewbox-pkg && bash ~/chewbox-pkg/install.sh
```

What it does:
- checks first that the bundle is complete and the folders are writable;
  otherwise it stops with "Nothing changed";
- keeps the previous files in a new dated folder,
  `/home/mythtv/braun.prev-<date>` (UI files, scripts, older autostart
  entries). Copies of our scripts that 1.3.0 and older put in `~/bin` (the
  box's `/opt/System/bin`) are moved into `braun.prev-<date>/old-bin/`;
- installs the UI in `/home/mythtv/braun`, the scripts in
  `/home/mythtv/chewbox/bin`, and the `/.t/htsrv/braun` link;
- writes `~/.config/autostart/braun-home.desktop` (starts the home screen at
  login). An older autostart entry for `braun-launch.sh` is taken out of
  autostart; its copy stays in the dated folder;
- prints the helper status, starts the thumbnails and the keep-alive loop,
  and reloads the home screen (not while a recording runs);
- warns if the Home hook is missing.

It never edits the box's own scripts. Restart the box once when convenient,
with the box's own restart (it shuts the database down cleanly):
`/opt/System/bin/boot r`. Don't use `sudo reboot`.

### Home button hook (optional, separate step)

Stock, the box's `mainmenu.sh` (Home on the remote, Control4 Go Home and room
on, Stop Playback) closes every Chrome window, the home screen included. The
hook keeps the home screen running and brings it to the front after a plain
Home. Other apps and the box's browser still close as before. When one of the
box's own menus calls `mainmenu.sh` and then types into MythTV, MythTV comes to
the front instead. During a recording Home changes nothing, as on a stock box.

```bash
bash ~/chewbox/bin/apply-braun-hook.sh --check   # says what it would do; changes nothing
bash ~/chewbox/bin/apply-braun-hook.sh           # adds the hook
bash ~/chewbox/bin/apply-braun-hook.sh --undo    # puts the box's own copy back
```

It only edits a stock copy it recognises. Before editing it saves the box's
file as `/home/mythtv/chewbox/backup/mainmenu.sh.stock-<md5>`. It refuses a
file that already has a hand-made Chew Box / Braun change: put the box's own
copy back first (the backup made for that change), then run it again. Check on
the box that the live file is a copy it recognises (`--check`).

### Undo

Use the `braun.prev-<date>` folder from the first 1.4.0 install (the one with
`old-bin/` in it); the installer printed its name.

```bash
P=/home/mythtv/braun.prev-<date>
bash ~/chewbox/bin/apply-braun-hook.sh --undo    # only if the hook was added with it
bash ~/chewbox/bin/apply-appnav.sh --undo        # only if the app highlight was added with it
pkill -f 'chewbox-ctl.sh watch'                  # stop the keep-alive loop
rm ~/.config/autostart/braun-home.desktop        # no home screen at login
cp "$P"/index.html "$P"/app.css "$P"/app.js ~/braun/
```

To go fully back to 1.3.0, also put its scripts and autostart entry back:
copy the files in `$P/old-bin/` to `~/bin/`, and the `.desktop` file(s) in
`$P` to `~/.config/autostart/` (drop a `.was-in-autostart` ending). The 1.3.0
UI looks for its helper in `~/bin`. Then restart: `/opt/System/bin/boot r`.

`--undo` puts back the stock copy it saved. A hand-made hook from before 1.4.0
is not restored by it.

### Upscaler

MythTV picks its scaler from its playback profiles (`displayprofiles`,
`pref_upscale`); the box ships them all as `bilinear`. The toggle switches
them to `bicubic` (MythTV's sharper GPU upscaler) and back to the exact
original values. It acts when the box enlarges a video: DVDs, lower-resolution
files, and movies shown at 4K (the box switches library movies to 4K by itself
when the TV offers it). Stream recordings and series stay at 1080p, so it
changes nothing for a 1080p file there. Streaming apps play in Chrome and
aren't affected. It is read when a video starts.

The box re-creates these profiles (all `bilinear`) every time the MythTV
frontend starts. The helper puts a saved "on" back within about 2 minutes.

### Performance mode

Sets the CPU governor to `performance` (and back to whatever it was). Writing
the governor needs root: it works if the `:6555` server runs as root or
`mythtv` has passwordless sudo; otherwise Settings says it needs permission.

## Key box facts (M2)

From a copy of the box's own scripts and a simulation of them; items marked
"check on the box" are not settled yet.

- **Recording**: the box's `modbrowser` runs `gpu-screen-recorder` on the
  app's Chrome window. HEVC video and AAC audio in an MKV file, quality
  `very_high` at 30 fps by default (`srecqual` 0-8 in `~/.scripts.cfg`: ultra,
  very_high or high at 60, 30 or 23.98 fps; read when the app opens). The
  older SimpleScreenRecorder / `srecord.sh` path is not used on this box.
- The recording is the 1080p app window, and Linux Chrome gets about 720p-1080p
  from the services (software Widevine, L3). 1080p is the ceiling for stream
  recordings.
- Audio: the app's sound moves into a private recording sink, so **the room is
  silent while recording**. 2 or 6 channels, depending on what Chrome outputs
  (6 needs the HDMI output set to 5.1; check on the box).
- With the box's Record dialogs, press **Edit** on the first dialog, not OK (OK
  fails for Netflix, Hulu, Tubi and closes every Chrome). Duration "1" means
  1 hour. Once it records, the box brings MythTV to the front (its list of
  apps) and the app records behind it; remote keys then work MythTV. The
  timer ends on the minute (a recording started at 7:31:52 for 5 minutes
  stops at 7:36:00), so ask for a minute more. At the timer the box closes
  the app, the sound comes back, and the file is indexed in the background;
  it then plays in MythTV's own player (seen on the box). Before that, or if
  a recording was cut off, it plays in the box's other player (Mpv); Stop
  from Control4 ends that through the helper's `stop`.
- **Graphics**: M2 boards have Intel Iris Xe or UHD 7xx graphics, which decode
  HEVC, VP9 and AV1 (check on the box with `vainfo`). The "no HEVC" limit in
  older notes belongs to the older Mx1 model.
- **4K**: library movies switch to 4K at the film's frame rate when the TV
  offers it (`switch4k=y`). Stream recordings, series, trailers and DVDs stay
  1080p; apps stay 1080p (`stswitch4k=n`). With `stickyfps=y` the menus keep the
  film's frame rate afterwards.
- `:6555` server (`SimpleHTTPServerMMS.py`) runs **20 worker threads** on one
  socket, so requests run in parallel; most cost is the shell script each
  request starts, so still keep client request counts low. Every
  `get.movies` answer is built in one shared file, so the UI sends those one at
  a time. The server has no login and passes arguments to a shell: we only send
  fixed commands.
- `play.app:<name>` and every library play close the open app first, even one
  that is recording. Our UI, helper and driver refuse them during a recording,
  and the web browser too (driver and the UI's Web button). The driver's
  refusals need the 1.4.0 helper.
- The server's folder `/.t/htsrv` is emptied every time the server restarts
  (boot, service restarts such as Alt+8); the keep-alive loop re-creates
  `/braun`.
- `~/bin` is a link to `/opt/System/bin` (the box puts it back at every
  start). That folder belongs to the box's package `mms-scripts`, which the
  vendor updater (`mod-auto-update.sh`) can replace. Whether that updater is
  active on this unit: check on the box.
- Never use port 6550: it runs any shell command for a key that is published
  in the vendor's driver code.
