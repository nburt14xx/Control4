# Chew Box: auto-record (design sketch)

Status: **investigation only, nothing built.** To be picked up after manual
recording is proven on the box. Facts come from reading a copy of the box's
own scripts; nothing here has run on the box. "Check" = must be tested there.

## Short answer

- **Background recording: yes, and most of it already exists.** Once a
  recording starts, the box hides the app's window behind everything else and
  moves its sound to a private channel, so the room is silent and the TV is
  free. What's missing is only the part where nobody presses the buttons:
  opening the right episode, starting it, and queuing the next one.
- **Faster than real time: no.** The box records what the app plays, as it
  plays. Playing at 2x and slowing the file back down would give juddery
  motion (a 30 fps capture of a 2x stream keeps roughly 15 of every 24
  frames), degraded sound and broken sync. Not worth doing.
- **The real speed-up is parallel and unattended:** a queue that runs
  overnight (your time: zero), and later 2 recordings at once (2x through-put).

## What the scripts show

1. **This box uses a newer recorder than the one I described before.**
   On an M2 the apps run through `modbrowser`, which records one window with
   `gpu-screen-recorder` in a single pass (no second compression step). The
   older `srecord.sh` / SimpleScreenRecorder path is for other models.
   (`CHEW-BOX-RECORD-DESIGN.md` has been corrected to match.)
2. **No-dialog start exists:** `modbrowser -n <App>:<n> rec "<title>" <season> <episode> <minutes>`.
   It needs the app already open and playing, hides the window, isolates the
   audio and starts the recorder with a timer for the given minutes.
3. **Hidden + silent by design:** window flagged "below", audio moved to its
   own sink; the room only hears it if you ask to monitor it.
4. **Up to 3 app windows at once**, each under its own user account on the
   box. That count includes apps merely open, so 2 background recordings is
   the practical ceiling if you still want to watch a third app.
5. **The recording ends on a timer.** There is also code to stop when the
   page changes at the end of the show, but it may not survive in the
   scripted path (check).
6. **A display must be connected** (HDMI active) or the box refuses to record.

## Framework

```
 UI / Control4            box helper (chewbox-ctl.sh)          box's own tools
 "Record later"    ->     recq add  -> ~/.chewbox/recq/pending
 Queue list        <-     recq list
                          recq-run (one runner, started at boot / on add)
                            1 preflight: display on, disk space, <2 recordings,
                              nobody watching an app (or job marked "now")
                            2 open the app at the episode        -> modulus-<App>.sh -goto <url>
                            3 wait until sound is playing
                            4 start, no dialogs                  -> modbrowser ... rec ...
                            5 watchdog: recorder alive, file growing
                            6 on timer end: check length, file it -> done/ or failed/<reason>
```

- **Job** = app, episode link, title, season/episode, minutes (+ margin for
  ads), and "now" or "tonight". One small file per job; no database.
- **The runner is its own watchdog.** The box's launcher exits once recording
  starts and gives no usable success/fail answer, so the runner confirms a
  recorder process and a growing file itself, and cleans up afterwards.
- **Scheduling uses cron or a service, not `at`:** the box deletes all `at`
  jobs whenever an app closes.
- **Safety:** same rule as today. Fixed command words, validated arguments,
  titles reduced to letters/digits/spaces by the helper, links never taken
  from the caller as free text.
- **Control4:** queue count variable, "Recording Failed" event, stop-queue
  command. Room-off already never interrupts a recording.

## The hard parts (honest list)

| Problem | Why | Plan |
|---|---|---|
| Opening the exact episode | No catalogue; each app's links behave differently (Netflix links go straight to the episode; Amazon needs a click) | "Record this later" saves the link of the episode you're on. A season = start episode 1 and let the app's own auto-play run, one long file or split by timer. Per-app, tested one at a time |
| Wrong thing recorded | The box can't tell a show from a login page, profile picker, ad break or "still watching?" prompt | After each job compare length and take a frame or two for the Queue screen; flag doubtful ones rather than file them silently |
| Someone uses the box mid-recording | Launching another app, Home, or Stop can close a hidden recording (the box's guards don't cover the new recorder) | Teach the driver/UI to avoid those commands while a recording is active, or route them through the helper; re-queue an interrupted job once |
| Ends on the clock | Ads/buffering shift the ending | Margin (the box itself pads 25% when it knows the length), then trim |
| File naming | The scripted start skips the box's "Season NN" folder and duplicate-name protection | Runner builds the name (`Title S01E03`) and moves the file |
| TV/AVR off overnight | Recording needs an active display output | Check whether "TV off" still counts as connected; otherwise an HDMI dummy plug |

## Order of work

1. Manual recording works (the current to-do).
2. One scripted recording from SSH: app open and playing, run the `rec`
   command, confirm file, length, sound, picture.
3. Three gating tests: window covered by a movie for an hour (full frame
   rate?); TV off; another app launched meanwhile (does the recording die?).
4. Queue + runner + "Record later tonight" in the UI. One job at a time.
5. Per-app episode links and season recording.
6. Two at once, after measuring load with one and two recordings
   (`diagnostics.sh` gets a recorder section for this).

## Out of scope

Downloading or decrypting streams. This design only captures what the app
plays on the box, as the box's own recorder does.
