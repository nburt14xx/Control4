# Chew Box: auto-record (design sketch)

Status: **design only, nothing built.** It comes **after manual recording is
proven on the box** (runbook stages 1 and 11) and after the helper's own
one-press Start and Stop work (`CHEW-BOX-RECORD-DESIGN.md`, section 5).
Auto-record is those same two helper commands plus a queue and a runner; it
adds no new way of talking to the box's recorder.

Facts come from the box's own scripts (read-only copy) and a simulation of
its recording scripts on a stand-in box. Nothing here has run on the real
box. "Check" = must be tested there.

## Short answer

- **Background recording: yes, with limits.** Once a recording starts, the
  box brings MythTV to the front with the keyboard focus and keeps the app
  recording behind it (seen on the box), and moves its sound to a private
  sink, so the room is silent. But the box's own "open an app" and
  "play a video" first close the open app,
  the recorded one included. So for now, while something records, our home
  screen and Control4 open no other app or library video (1.4.0 refuses
  them). **Overnight, with nobody watching, is the realistic first goal.**
- **Faster than real time: no.** The box records what the app plays, as it
  plays. Playing at 2x and slowing the file back down would give juddery
  motion (a 30 fps capture of a 2x stream keeps roughly 15 of every 24
  frames), degraded sound and broken sync. Not worth doing.
- **The real speed-up is unattended, later parallel:** a queue that runs
  overnight (your time: zero), and later 2 recordings at once, if the
  checks below allow it.

## What the scripts and the simulation show

1. **Recorder:** on this M2 the apps run through `modbrowser`, which records
   one window with `gpu-screen-recorder` in a single pass. `srecord.sh` /
   SimpleScreenRecorder is the older models' path and is not used.
2. **No-dialog start exists:**
   `modbrowser -n <App>:<n> rec "<title>" <season> <episode> <minutes>`.
   It needs the app open and playing. Seen: it returns in about 2 s (read:
   about 20 s the first time an app records), moves the sound, starts the
   recorder with a `timeout` of the given minutes. Its
   gaps (all handled by the helper's Start in the record design):
   - the file is always `Stream Recordings/<title>.mkv`, and **the same title
     overwrites the earlier file**;
   - season/episode reach the library only if the title holds `S01E02`;
   - it presses Left 4 times first. Only in Netflix, Amazon, NFL Sunday
     Ticket and Plex is that harmless; in other apps the box turns them into
     "Back" clicks or browser-history steps that can leave the video, and in
     the simulation some landed on another app that was recording.
3. **Window and sound:** the window is flagged "below" and MythTV is raised
   with the keyboard focus (seen on the box, Dec 4 2026: MythTV at its list
   of apps, the app recording behind it; in the simulation the app had kept
   the focus). The sound goes to its own sink; the box's `mon`/`unmon`
   can play it into the room.
4. **Up to 3 app windows at once**, each under its own Linux user on the
   box. The count includes apps merely open, so 2 background recordings is
   the practical ceiling if you still want to watch a third app.
5. **How the box finishes a recording.** On the real box (Dec 4 2026) its
   `at` job ran at the end minute: the recorder stopped, the app closed, the
   sound came back and the file was indexed, then played in MythTV's own
   player. The `at` job is set to the minute, so the end comes early by the
   seconds past the start minute. (In the simulation the `at` job and the
   "page changed" watcher quit at once and only the recorder's `timeout`
   ended it, leaving the app open and the room silent.) The box's own stop
   command closes every Chrome window, so nothing ends a recording early
   safely. **The helper should still own the end** for queued jobs (exact
   length, margin, its own Stop sequence), with the box's timer as a
   backstop.
6. **A display must be connected** (an HDMI output reporting "connected") or
   the box refuses to record.
7. **The box's status line can't say what records** (it keeps old
   recordings, names one app, misses closed windows). The helper's
   `chewbox-ctl.sh rec` reads the process list instead (1.4.0).
8. The box also has a "deep link, then record" form (a link ending in
   ` as`): it records a fixed 60 minutes under a date title. Not used, and
   every link we build must never end in ` as`.

## Framework

```
 UI / Control4            box helper (chewbox-ctl.sh)          box's own tools
 "Record later"    ->     recq add  -> ~/.chewbox/recq/pending
 Queue list        <-     recq list
                          runner (started by the keep-alive loop)
                            1 preflight: display connected, disk space,
                              nothing recording or open (or job marked "now")
                            2 open the app at the episode        -> app <Name> -goto <link>
                            3 wait until sound is playing
                            4 helper Start (same checks as one-press)
                                                                 -> modbrowser ... rec ...
                            5 watchdog: recorder alive, file growing
                            6 helper end timer -> helper Stop    (never modbrowser stop)
                            7 check length, fix the library row -> done/ or failed/<reason>
```

- **Job** = app, episode link, title, season/episode, minutes (+ margin for
  ads), and "now" or "tonight". One small file per job in
  `/home/mythtv/.chewbox/recq`; no database.
- **Start and Stop are the one-press ones.** The runner calls the helper's
  record and stop commands, so every check, the file naming, the library fix
  and the "never close every Chrome" rule are the same code. Nothing in the
  runner talks to `modbrowser` directly.
- **The runner is its own watchdog.** The box's start gives no useful yes/no,
  so the runner confirms the recorder process (process list) and a growing
  file itself.
- **No `at`, no new cron entry.** The box removes all `at` jobs whenever an
  app's wrapper exits while no recorder runs, and whether `at` runs on the
  box at all is unknown. The keep-alive loop (`chewbox-ctl.sh watch`, already
  started at login) looks at the queue and the running jobs every minute and
  starts the runner or a due stop.
- **Opening the app:** never through `play.app` while anything records: it
  closes the open app first (`app -k`). Open with `app <Name> -goto <link>`
  (no `-k`; the simulation opened a second app with plain `app <Name>`), or
  only when no app is open. *Check on the box* that `-goto` works this way.
- **Safety:** same rule as today. Fixed command words, checked arguments,
  titles reduced to letters/digits/spaces by the helper, links never taken
  from the caller as free text (only known hosts, no spaces, quotes, `&`,
  `;`, and never a trailing ` as`).
- **Control4:** queue count variable, "Recording Failed" event, stop-queue
  command. Room off already leaves a recording alone and asks the helper
  first (1.4.0).

## The hard parts (honest list)

| Problem | Why | Plan |
|---|---|---|
| Opening the exact episode | No catalogue; each app's links behave differently (Netflix links go straight to the episode; others may need a click) | "Record this later" saves the link of the episode you're on (read from the app's debugging port, taken from Chrome's command line, not the box's state file). A season = start episode 1 and let the app's own auto-play run, split by timer. Per app, tested one at a time |
| The 4 Left presses | The box's start sends them; in most apps they become Back actions | First version: Netflix, Amazon, NFL Sunday Ticket, Plex only. Others only after a tested way around |
| Wrong thing recorded | The box can't tell a show from a login page, profile picker, ad break or "still watching?" prompt | After each job compare length, take a frame or two for the Queue screen, check the page link; flag doubtful ones rather than file them silently |
| Someone uses the box mid-recording | Opening another app or a library video, Stop Playback, `app -k` close the recorded window (the recorder then runs on a dead window); opening the same app again can kill the recorder; Exit App's "stop and exit?" may act on an old recorder number | 1.4.0 already refuses these from our home screen and Control4. The box's own remote and menus are not covered: re-queue an interrupted job once |
| Ends on the clock | Ads/buffering shift the ending | Our own timer with a margin; the box gets a longer length, so its `timeout` is only a backstop; trim later |
| Ending on time | The box's `at` job ends on the minute (seen: closes the app, sound back, file indexed) | The helper's own timer for the exact length; its Stop puts the sound back and closes only that app |
| File naming | The scripted start has no Season folder and overwrites a same-named file | The helper's Start picks a free name (`Title S01E03`) and fixes the library row |
| TV/AVR off overnight | Recording needs an output that reports "connected" | With Just Add Power the box sees no change when the TVs go off (seen). A TV wired straight to the box: check; otherwise an HDMI dummy plug |
| Two at once | The second start's Left presses go to whatever window has focus, and through the first app's wrapper | Only after one-at-a-time works, only with "harmless" apps, and only with the target window focused; measure load first |

## Order of work

1. Manual recording works on the box (runbook stages 1 and 11).
2. One scripted recording from SSH with Netflix: app open and playing, run
   the `rec` command, confirm file, length, sound, picture. Then the helper's
   Stop steps by hand: sound back, home screen and other apps still there.
3. Gating tests: window covered by a movie or our home screen for an hour
   (full frame rate?); TV off; how the real recorder ends on SIGINT, on
   SIGTERM and when its window is closed.
4. One-press Record and Stop in the helper (record design, section 5).
5. Queue + runner + "Record later tonight" in the UI. One job at a time.
6. Per-app episode links and season recording.
7. Two at once, after measuring load with one and two recordings
   (run `diagnostics.sh` during each: it shows the load and the recorders).

## Out of scope

Downloading or decrypting streams. This design only captures what the app
plays on the box, as the box's own recorder does.
