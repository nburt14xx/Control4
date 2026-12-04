# Chew Box

Custom experience for the Modulus M2 media server ("Chew Box"). See
[`../docs/CHEW-BOX-ROADMAP.md`](../docs/CHEW-BOX-ROADMAP.md) for the plan.

## Layout

- `braun/` — the on-screen UI (Braun / Dieter Rams style). Plain HTML/CSS/JS,
  served by the box's `:6555` server and shown full-screen in a Chrome kiosk.
  Talks to the Modulus HTTP API (`POST cmd=api://...`). This is the single UI
  intended to run on both the TV and (later) the Control4 touchscreen.
- `scripts/`
  - `braun-launch.sh` — boot launcher; starts the kiosk (with speed flags that
    keep the home screen warm behind apps), keeps it in front of the stock
    MythFrontend, and runs `chewbox-ctl.sh boot`.
  - `chewbox-ctl.sh` — settings helper used by the UI's Settings tab and the
    Control4 driver: upscaler on/off, performance mode on/off, poster
    thumbnails, one-call library export (with resume points from the box's
    bookmarks), and "start over" (clears an item's bookmark, then plays it).
    Also `play <id>` (one item, no auto next episode), `front` (home screen
    back on top) and a `homehook=` status line (is `mainmenu.sh` hooked).
    Every setting change is reversible.
  - `install.sh` — installs the UI and scripts (touches only `~/braun`,
    `~/bin` and the `/.t/htsrv/braun` link; keeps the previous files in a dated `~/braun.prev-*` folder).
  - `diagnostics.sh` — read-only; gathers display/GPU/codec/recording/audio/
    server facts. Run on the box, paste output back.
- `build-bundle.sh` — builds `dist/chewbox-bundle.tgz` (UI + scripts + installer).
- `test/test_ctl.sh` — tests `chewbox-ctl.sh` against a fake database.
- `test/ui/` — `mock.js` (fake box API) and `run.js` (Playwright: drives the UI
  with arrow keys / OK / Back like the remote).

## What the UI does (1.3.0)

- **Home**: apps (arrange with the D-pad), Continue Watching with progress
  bars, in-progress titles first; OK resumes where you left off.
- **Movies / Recordings**: poster wall. OK opens a sheet: Continue (from the
  saved time, or the next episode), Start over, Episodes, Add to playlist.
- **Playlists**: Recordings → Playlists chip. Presets (Christmas, Halloween…)
  or a typed name; reorder, remove, rename, delete; Play all with "Up next".
  Saved in the kiosk's browser profile (`~/.config/braun-kiosk`).
- **Search**: on-screen keyboard; apps, titles, episode names.
- **Settings**: upscaler, performance mode, reduce motion, library reload.

## Install / update on the box

Build (or download from CI) `dist/chewbox-bundle.tgz`, copy it to the box
(`pscp` on Windows), then on the box:

```bash
mkdir -p ~/chewbox-pkg && tar xzf ~/chewbox-bundle.tgz -C ~/chewbox-pkg && bash ~/chewbox-pkg/install.sh
```

Reboot once afterwards so the launcher's Chrome flags take effect. To put the
previous UI back: copy `index.html`, `app.css`, `app.js` from the `~/braun.prev-*` folder the installer printed into `~/braun/`.

### Upscaler

MythTV picks its scaler from its playback profiles (`displayprofiles`,
`pref_upscale`); the box ships them all as `bilinear`. The toggle switches
them to `bicubic` (MythTV's sharper GPU upscaler) and back to the exact
original values. It acts when the video is smaller than the screen (DVDs,
720p, 1080p on a 4K output) and is read when a video starts. Streaming apps
play in Chrome and aren't affected — the TV upscales those.

### Performance mode

Sets the CPU governor to `performance` (and back to whatever it was). Writing
the governor needs root: it works if the `:6555` server runs as root or
`mythtv` has passwordless sudo; otherwise Settings says it needs permission.

The UI is served at `http://localhost:6555/braun/` on the box.

## Key box facts

- Recording = **SimpleScreenRecorder** OpenGL-capturing the Chrome app window,
  encoded H.264 (preset *"Modulus HQ H.264 MKV 1080p30 Surround"*), audio via
  PulseAudio.
- GPU ("Mx1") has **no hardware HEVC/VP9/AV1 decode** — the box is a 1080p
  H.264 machine; true 4K is out of scope for this hardware.
- `:6555` server (`SimpleHTTPServerMMS.py`) runs **20 worker threads** on one
  socket, so requests run in parallel; most cost is the shell script each
  request starts, so still keep client request counts low.
