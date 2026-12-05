# Chew Box: one-press Record and "add app" (design note)

Status, version 1.4.0:

- **One-press Record is not built.** The driver's Record key still sends the
  box's own Record key (`key.streamrecord`, ctrl+r), which opens the box's
  record dialogs on the TV.
- **The safety part is built** (section 4): our helper reads which recordings
  run from the process list, and the driver and home screen no longer do the
  things that break a running recording.
- Manual recording must be proven on the real box first (runbook stages 1
  and 11). Everything in section 5 waits for that.

Where the facts come from: the box's own scripts (a read-only copy of
`/opt/System/bin`) and a simulation that ran those scripts on a stand-in box,
with Chrome, a sound server and a fake recorder. "Seen" = seen in that
simulation. "Read" = read in the scripts, not run. *Check on the box* = only
the real box can settle it. The simulation cannot show what the real
gpu-screen-recorder or the real streaming sites do.

## 1. How this box records

**The recorder is `gpu-screen-recorder`, started by `modbrowser`** (the
wrapper that runs every streaming app). The older `srecord.sh` /
SimpleScreenRecorder path belongs to older models: on this M2 it cannot even
find the apps (it looks in `/tmp/apps`, which nothing writes). Nothing in
this design uses `srecord.sh`.

A running recording is one process pair (seen):

```
timeout <minutes>m /tmp/gsr-record.<App><n> -w <window> -c matroska -q very_high -k hevc
  -ac aac -f 30 -cursor no -cr full -v no -o "<file>" -a SRecord<App><n>.monitor
```

`<App><n>` is the app's name plus a number, e.g. `Netflix0`. Quality is set
by `srecqual` (see the roadmap, quality section).

When a recording starts, the box, in this order (seen, unless marked):

1. presses Left 4 times on whatever window has focus (the box's own note
   says "rewind to beginning"; how far it really goes: *check on the box*);
2. moves the app's sound into a private sink `SRecord<App><n>`, so **the room
   goes silent** for the whole recording;
3. marks the app window "below" and raises MythTV. **The app keeps the
   keyboard focus**, so remote keys still go to it. Whether the box's window
   manager really hides it: *check on the box*;
4. starts the recorder with `timeout <minutes>m`, locks the screen mode, and
   queues an `at` job meant to finish the recording;
5. puts a REC mark on the app's tile in the box's own menu;
6. adds the library row (the file is still empty).

The box refuses to start (read): when the app makes no sound, when no HDMI
output reports "connected", or when 3 recorders already run. It only listens
for the Record key from about 8-10 s after an app opens.

### Two ways to start

| | Box dialogs (Record key, ctrl+r) | Scripted, no dialogs |
|---|---|---|
| How | press Record in a playing app | `modbrowser -n <App>:<n> rec "<title>" <season> <episode> <minutes>` with the app open and playing |
| Questions | 5-6 dialogs on the TV | none; a "Stream Recording Started" notice still shows |
| File | `Stream Recordings/<Title>/Season 01/<Title> S01E02.mkv` for a series, `<Title>.mkv` for a movie | always `Stream Recordings/<title>.mkv`, no Season folder |
| Same title again | new file with a number in front; nothing is lost | **overwrites the earlier file** (seen) |
| Library row | right season, episode, type and category | season/episode only if the title itself holds `S01E02`; otherwise season 0, episode 0, "movie"; category copied from that app's previous recording, or the box's default (8) if it never recorded |
| The app's wrapper afterwards | exits | stays running and keeps reacting to keys (see the Left presses below) |

**Box dialogs, step by step** (seen, Netflix):

1. "Click OK to start recording Netflix" with **OK** and **Edit**. **Press
   Edit, never OK.** For Netflix, Hulu and Tubi the box first tries to read
   the title from the app's page, and it can't (it loses the app's debugging
   port, a box bug; *check on the box*). OK then starts the recorder with no
   file name, the start fails, and the box closes **every Chrome window, our
   home screen included** (seen for Netflix, read for Hulu and Tubi). Other
   apps ask the questions below first and show this dialog last (read);
   Edit is the safe answer everywhere.
2. Title: a list of earlier titles for this app, or "[Enter New Title]". The
   list lives in a small database `/.t/.srec.titlelist.db.<App>` (table
   `tlist`). The box also adds the window name (`Netflix0 - Google Chrome`)
   to it every time. The typed title passes through a `titlecase` tool that
   is not in our copy; if it is missing on the box the typed title is lost
   (*check on the box*: `which titlecase`).
3. Category: [Movie], [Misc.], Season 1-9, More...
4. Episode: 1-25, More...
5. Duration: **"1" means 1 hour**, 2-55 are minutes, then 1:00-4:00, or
   "Input H:MM" for an exact time (`0:05` = 5 minutes).

**Scripted start, details** (seen):

- Returns in about 2 s when that app (same number) has recorded before.
  Otherwise it first waits about 20 s for a category this path never sets
  (read). It needs the app already open and refuses an app that already
  records.
- It does not check for sound first. With no sound it presses Left 4 times
  and then gives up ("No audio stream from Chrome", read).
- The 4 Left presses reach the app's wrapper, which is still running and
  turns Left into the box's own "Back" for that app:
  - Netflix, Amazon, NFL Sunday Ticket, Plex: just Left (the pointer also
    jumps to a corner). Most likely harmless.
  - Hulu, Disney+, Paramount+, Apple TV+, CBS, Discovery+, Spectrum, AT&T:
    4 clicks on the player's back (seek) button, each followed by a
    double-click where the pointer was (seen on Hulu). This can take the app
    off the video, and in the simulation some of these clicks and Left
    presses landed on another app that was recording.
  - YouTube, Max, Peacock, Tubi and most others: most likely 4 steps back in
    the browser history, i.e. away from the video (read, and seen for single
    Left presses; *check on the box*).

### How a recording ends

- **Timer** (seen on the real box, Dec 4 2026): the box's `at` job runs
  `gsr-monitor.<App><n> appexit` at the minute the recording is due to end:
  the recorder stops, the box closes the app, the sound comes back to the
  room, and the file is indexed in the background ("Indexing ... (in bg)").
  Within 5 minutes it had its length stored, seeking worked, the library
  listed it (MythTV's video list said "scanning" for a while) and it played
  in mythavtest, not Mpv. MythTV stays at its list of apps. The `at` job is
  set to the minute, so a recording comes out short by the seconds past the
  minute it started (asked 5 minutes, got 4 min 8 s): ask for one more
  minute. The screen-mode lock the recording set stays behind; 1.4.0's
  helper removes it. (In the simulation the `at` job and the "page changed"
  watcher quit at once because they needed the app's debugging port, and the
  app stayed open and silent with an unindexed file: that was the fake box.
  1.4.0's room off, room on, Stop and `altplay` handling still cover such a
  leftover, should one happen.)
- **While it records**, the box keeps MythTV in front (at its list of apps)
  and the app behind it; the box's launcher, which would ask "stop and exit?"
  on Exit App, has exited (seen). There is no way to end a recording early
  from the remote: it runs to its timer.
- **The box's own stop, `modbrowser -n <App>:<n> stop`:** stops the recorder
  and puts the sound back, but it also **closes every Chrome window**: our home
  screen, every other app, even another app that is recording (seen). It
  stops nothing when the box has already lost the recorder's process number
  (happens on the scripted path once the app window was closed), and it does
  not update the library row. **We never call it.**
- **Closing the app window** while it records (Stop Playback, opening another
  app or a library video, the box's `app -k`): the recorder goes on with a
  dead window until its timer. What the real recorder writes then: *check on
  the box*.

## 2. Every way a recording is lost, cut or mis-filed

From the simulation unless marked "read". The last column says what 1.4.0
does about it.

| # | Cause | Result | 1.4.0 |
|---|---|---|---|
| 1 | Box dialogs: OK on the first dialog (Netflix, Hulu, Tubi) | no recording; every Chrome closes, home screen too | runbook says Edit; the keep-alive loop restarts the home screen once nothing plays |
| 2 | Box dialogs: duration "1" | records 1 hour, not 1 minute | runbook warns |
| 3 | Scripted start, same title as before | earlier file overwritten | nothing scripted yet; the helper must pick a new name (5.2) |
| 4 | Opening the same app again | through the box's API the request first closes the recorded window; then the box asks "Open Active Recording(s), or Start New Instance of this App?", and the "Open New Instance" button kills the recorder. The file stays, half done | Launch App and app tiles refused while recording |
| 5 | Stop Playback, opening another app, a library video, `app -k`, the box's stop for another app | app window closed; recorder runs on a dead window until its timer; room silent; status line forgets it | Stop Playback, Launch App, library play, Continue, Start over, playlists refused while recording |
| 6 | Exit App answered "Yes" to "stop and exit?" | in the simulation (a scripted recording) the box signalled an old recorder number left from an earlier session, closed the app, and the real recorder kept running (then as row 5) | Exit App still allowed. After a start with the box's dialogs the launcher that asks has exited and MythTV is in front (seen on the box): the key reaches MythTV, nothing is asked, the recording runs to its timer |
| 7 | The box's `modbrowser stop` after it lost the recorder's number | recorder not stopped; every Chrome closed | we never call it |
| 8 | Scripted start in a "click-back" or "history-back" app | the 4 Left presses navigate away from the video, and can hit another recording app | nothing scripted yet; 5.2 limits it |
| 9 | Scripted start, filing | no Season folder; season/episode 0 and "movie" unless the title holds `S01E02`; stale category; no clean-up afterwards | nothing scripted yet; 5.5 |
| 10 | Timer end | on the real box nothing is lost: the app is closed, the sound comes back, the file is indexed (seen). It ends on the minute, so it comes out short by the seconds past the start minute. In the simulation the app stayed open and the room silent | ask one minute more; room off still closes an app left open |
| 11 | No sound from the app (read) | Record key ignored; scripted start gives up after its Left presses | - |
| 12 | No connected HDMI output (read) | refused | - |
| 13 | MythTV restarts during a recording (seen once on the box, 9 s after the start; cause unknown) | the box's start-up script closes every Chrome window: app and recorder end, 0-byte file | nothing we can prevent; the frontend-restart capture (paste sheet, section E) collects the logs if it happens again |

Title history and the box's recording state files are in `/.t` and `/tmp`.
Whether they survive a reboot: *check on the box*.

## 3. Knowing what records

**The box's status line (`state.playback`) is not trusted for this** (seen):

- After an app has recorded once, opening it again shows "App Recording"
  although nothing records (an old state file is read back).
- It names one app only: Netflix recording plus Hulu open shows
  "App open: Hulu:0" and no recording at all.
- A recorder whose app window was closed is not shown.
- After a timer end it still says "App Recording" until the app closes.

**What 1.4.0 reads instead: the process list.** `chewbox-ctl.sh rec`
(in `/home/mythtv/chewbox/bin`) looks for the `timeout ... /tmp/gsr-record.<App><n>`
processes and prints one line per recording plus a summary:

```
rec=Netflix:0|312|5m|Sim Show S01E02      (app, seconds running, length, file name)
recording=Netflix:0                       (empty when nothing records)
altplay=0                                 (1: a library video plays in the box's Mpv)
appopen=1                                 (1: an app window is open)
```

`chewbox-ctl.sh status` also prints the `recording=` line. The driver asks
for it (`ctl:rec`) with its status poll while an app is or was open or a
recording is known, with every poll a command waits on (Play Library Item,
Stop Playback, room on), and fresh before Launch App, the web browser and at
room off. It uses it for RECORDING / RECORDING_APP and the Recording
Started/Stopped events. With an older helper (or none) it shows the status
line's recording but refuses nothing and holds back no key: that line keeps
"App Recording" after a recording ended. `appopen=` covers a status line that
calls an open app "stopped (MFE)", which it does for every app once MythTV's
music player has played. The home screen asks `rec` before opening an app or
the web browser; its library plays go through the helper, which refuses them
while a recording runs.

The box's own state file `/tmp/.srecvars.<App><n>` has the title, but its
values can be from an older recording. Use it only when its `fil` equals the
`-o` file of the live process.

## 4. What 1.4.0 already does

- **Helper** (`chewbox-ctl.sh`): `rec` and the `recording=` line above.
  `play`, `open` and `startover` answer `<verb>=recording` and do nothing
  while a recording runs (every library play starts with the box's `app -k`,
  which would close the recorded app). The keep-alive loop never brings the
  home screen forward and never restarts it while a recorder runs. It removes
  the screen-mode lock a recording set once no recorder runs (the box leaves it
  behind after a timer end, and library videos would stop switching to 4K).
  `rec` also says `altplay=1` while a library video plays in the box's other
  player, Mpv, and `stop` ends that video (see "How a recording ends",
  section 1).
- **Driver:** Launch App, Play Library Item, Stop Playback and Run Action
  "Web Browser" are refused while recording (event **Refused While
  Recording**; the web browser is a second app window opened over the
  recorded one, and what that does to a recording is not known). Exit App is still
  sent (after a start with the box's dialogs it reaches MythTV: row 6). When
  the recording starts the box brings MythTV to the front and records the app
  behind it (seen on the box), so the remote then works MythTV's menus: every
  key is sent, with the Menus bindings. Only while the helper says an app
  window has the keyboard (`front=app`: the recorded app brought back in
  front) are Left, Right, Scan, Page Up/Down, Play, Pause, Stop and Skip held
  back, nor a bound key or Run Action that sends one of them (Skip is
  End/Home, a web player's jump to the end or start; they would all act on
  the recording); Up, Down, OK, Back and digits still go, e.g. for "Are you
  still watching?". All of this needs the 1.4.0 helper. Room off (default
  setting) leaves a recording alone, and closes an app still open after its
  recording ended (the box closes it itself at the timer). Room on (default
  setting) shows the home screen only when nothing plays, is open or
  records.
- **Home screen:** app tiles, the Web button, library play, Continue, Start
  over and playlists say why and do nothing while a recording runs. About
  shows "Recording now".
- **Home hook** (`apply-braun-hook.sh`): during a recording Home closes
  nothing, as on a stock box. The box's Home still clicks near the top-left
  corner, which may land on the recorded app: don't press Home during a
  recording.
- **Installer:** does not reload the home screen while a recording runs.

## 5. Proposed one-press Record (helper-owned; not built)

Rule: the helper starts, watches and stops the recording. The box does only
the capture. We never use the box's dialogs, its stop command, or its timer
end for this.

### 5.1 What the user does

Press **Record** while an app is playing:

1. The home screen shows a small sheet over the app:
   **● Record from now** (focused) · **↺ Record from the beginning** (only for
   apps where it is known to work, 5.6) · Cancel.
   Title, episode and length are pre-filled: last title used in this app,
   episode = last episode + 1, length = last length used. OK = recording
   starts. Two presses in total.
2. **Edit** on the sheet opens the on-screen keyboard (the one Search uses)
   for title, season/episode and length. Only needed when the guess is wrong.
3. Press **Record** again while recording: "Stop recording?" (OK = the
   helper's stop, 5.4).

Our own title history goes in `/home/mythtv/.chewbox` (the box's list mixes
in window names and may not survive a reboot). Pre-filling from the app's
page (Netflix shows title and episode there) needs the app's debugging port,
read from Chrome's own command line (`--remote-debugging-port=`), not from
the box's state file, where it is lost. Later, *check on the box*.

The sheet takes the keyboard focus from the app. The helper must give it back
to the app window before the start: the box's 4 Left presses go to whatever
window has focus.

### 5.2 Start: checks, then the box's scripted start

The home screen sends one fixed command, e.g.
`chewbox-ctl.sh record <App>:<n> <season> <episode> <minutes> <title>`.
The helper checks every field (title: letters, digits and spaces only, at
most 60 characters; numbers only elsewhere). Then all of these must pass:

1. Exactly one streaming app is open, and it is `<App>:<n>`.
2. No recorder runs for it, and fewer than 3 in total (process list, as in
   section 3).
3. The app makes sound: its Chrome has a stream in the sound server, and the
   box's `audio-setup.sh ad` says `sound=y`.
4. An HDMI output reports "connected" (`xrandr`).
5. The target file `Stream Recordings/<title>.mkv` does not exist yet;
   otherwise add " (2)", " (3)", ...
6. The app is one where the 4 Left presses are harmless (Netflix, Amazon,
   NFL Sunday Ticket, Plex). For the others, the sheet says to use the box's
   own Record dialogs until a way around this is tested.

Then, in the background, as the box's user with the screen set:

```
modbrowser -n <App>:<n> rec "<Title> S01E02" 1 2 <minutes + margin>
```

For a movie: `"<Title>"` and `0 0`. The length given to the box is ours plus
a margin (say 10 minutes), so the box's own `timeout` is only a backstop.
Right after the start the helper:

- confirms the recorder process exists (the box's command gives no useful
  yes/no);
- removes the box's `at` job for this recording (the one whose `at -c` text
  names `gsr-monitor.<App><n>`; the box's own removal of it fails, because
  it never learns the job number);
- starts our own end timer (5.3);
- fixes the library row once it appears (5.5).

Not used: the box's Record key (dialogs on the TV, and OK fails, section 1).
Not used: the box's "deep link then auto-record" form (a link ending in
` as`), which records a fixed 60 minutes under a date title.

### 5.3 Our own end timer

The helper keeps one small state file per recording in
`/home/mythtv/.chewbox` (app, file, planned end) and starts a detached timer
that runs the stop (5.4) at the planned end. The keep-alive loop
(`chewbox-ctl.sh watch`) looks at those files every minute: if a planned end
has passed and the recording is still there, or the recorder ended but its
clean-up did not run (a reboot, a crash), it runs the stop. Nothing depends
on `at` (*check on the box* whether `at` even runs there).

### 5.4 Stop: the box's own steps, minus "close every Chrome"

`chewbox-ctl.sh recstop <App>:<n>` (from the end timer, Record-again, or
later Exit App during a recording):

1. Find the `timeout ... /tmp/gsr-record.<App><n>` process in the process
   list (not the box's state file). Send it SIGINT, as the box's own stop
   does (`timeout` passes it on to the recorder). Wait up to 10 s for the
   recorder to exit, then SIGTERM. Which signal leaves a clean file:
   *check on the box*.
2. Sound back: move the app's stream from `SRecord<App><n>` back to the
   normal output, remove the `SRecord<App><n>` sink and any loopback on it,
   set the default output and its volume back, as the box does.
3. `app -rec 0 "<name>"` (REC mark off), then `nice mkvfix.sh -f -i "<file>" &`
   (the box's own index fix for the file).
4. Remove the box's `at` job if it is still there.
5. Close only this app, if wanted: stop the Chrome processes of that app's
   own Linux user (the box runs each app window under its own user), or
   `app -k` when it is the only app open. **Never `chrome -k`, never
   `modbrowser stop`.**
6. Optional, owner's decision: blank `recstart` and `gsrpid` in
   `/tmp/.srecvars.<App><n>`, so the box stops showing a ghost "App
   Recording" the next time this app opens. This edits a box state file.

### 5.5 Filing and cover art

The box files the recording when it **starts**: it adds the library row
then (with the file still empty). Nothing runs after a timer end or after the
box's stop: no lookup, no art. `recorded-2-series.sh` is a tool for MythTV
TV recordings and is not involved.

So the helper does the filing:

- Title: `Show S01E02` for a series episode, so the box itself reads season
  and episode from the name. Movie: the plain title.
- Once the row exists, set what the scripted start gets wrong:
  `update videometadata set category=<1 movie | 9 series>, contenttype=<'MOVIE'|'TELEVISION'>, season=<s>, episode=<e> where filename='Stream Recordings/<file>'`
  (values checked as numbers or fixed words; the file name matched in SQL,
  never pasted from the caller). Column types: *check on the box*.
- Cover art after the stop: the art tools we already proved (`fixart.sh`),
  or the box's `manage-videos.sh -i <id>`, which the box's own "stop and
  exit" path uses. *Check on the box* which works for a new row.
- A `Season NN` folder like the dialog path makes: later, and only if the row
  is moved with the file.

### 5.6 "From the beginning"

Streaming apps have no common "restart" command. The box's 4 Left presses
most likely step back only a little (how far depends on the app; section 7). The box has a
per-app "jump to start" click (`modbrowser ... jumpbeg`, a click at fixed
screen coordinates) for some apps. Test it app by app; apps without a tested
way show only "Record from now".

### 5.7 Driver change when this lands

`ACTIONS["Stream Record"]` becomes the helper's record toggle (a new allowed
`ctl:` request), keeping the property binding so the Record button needs no
programming. Exit App during a recording then goes to `recstop` instead of
the box's ctrl+e (row 6 in section 2). The guards in section 4 stay.

## 6. "App not installed → add it?"

What the box does (read):

- Apps aren't installed. Each stock app is a launcher script
  (`modulus-<App>.sh` in `/opt/System/bin`) plus a row in the `streamapps`
  table. An app missing from the box's own menu is **hidden**
  (`streamapps.hide=1`), not absent.
- `get.apps:video` lists the stock launchers, hidden or not (the table is
  never read for it). So "not in get.apps" does **not** mean hidden. Hidden
  apps are found with `select name from streamapps where hide=1`.
- `play.app:<name>` always runs `app -k` first, which closes the open app.
  Then it opens the first launcher whose file name contains the text. **A
  name that matches nothing still closes the open app**, opens nothing, and
  gives the same `state.videoapps=<name>` answer as a real launch. So we only
  send known names: the home screen's fixed app tiles, and the driver's
  Launch App list, which is filled from `get.apps`.
- A hidden stock app can therefore still be opened from our home screen and
  from Control4: hiding only affects the box's own menu (*check on the box*:
  open a hidden app with Launch App).
- The box probably un-hides every stock app at each start: its start-up runs
  `add-stream-svc.sh -upd`, which re-adds all stock rows with `hide=0`
  (*check on the box*: hide an app, restart with `/opt/System/bin/boot r`,
  see if it is back).
- **Custom services** (name + link, added in the box's Settings) are
  written to `~/.streamaccts/custom-services`, a folder the launcher lookup
  does not search. So they are **menu-only**: they can't be listed or opened
  through the box's API (*check on the box*: `ls -la ~/.streamaccts`).

Proposed flow (small):

1. Search, or the driver's Launch App, asks for an app that isn't in the
   box's list: say it isn't available on this box. Never send the name.
2. If the box shows that stock apps stay hidden after a restart, and we want
   them back in its own menu: a helper command `app-show <name>` sets
   `hide=0` for that row and rebuilds only the menu file
   (`add-stream-svc.sh -video -fn genxml`, *check on the box* that it asks
   nothing). **Never `-upd`**: that un-hides and re-orders every stock app.
3. Custom services: only if wanted, a helper command that starts
   `~/.streamaccts/custom-services/modulus-<checked name>.sh` directly.
   Linking that folder where the box looks would change the box: owner's OK
   first.

## 7. To check on the box before building

- Manual recording (runbook stages 1 and 11): Edit path, file, sound back
  after closing the app, and what Exit App does during and after it.
- One scripted start from SSH with Netflix: no dialog, recorder line, file
  name, library row; then the stop steps of 5.4 by hand. Home screen and
  other apps must survive.
- Real gpu-screen-recorder: clean file on SIGINT and on SIGTERM; what it does
  when the recorded window is closed; whether a window covered by MythTV or
  our home screen still records at full frame rate.
- `grep rdport= /tmp/.srecvars.*` with an app open (expected empty), and
  whether Netflix or Hulu ever pre-fill the title.
- `which titlecase`; whether `at` runs; whether `/.t` survives a reboot.
- Where remote keys go during a recording, and whether the recorded window
  is really hidden.
- How far the 4 Left presses step back in Netflix, Amazon, Plex.
- `modbrowser -n <App>:<n>` names for apps with `+` or spaces (Disney+,
  Paramount+, YouTube TV).
- Whether a `modbrowser` started by our helper in the background is killed
  by the next `modbrowser` call (the box kills "stale" copies whose parent is
  gone). The scripted start ends in about 2 s (about 20 s the first time an
  app records), so this should not matter.
- Whether `mythtv` may run all of this from the `:6555` server (it runs the
  same user's scripts today), including the `sudo` steps.
