# Chew Box

Custom experience for the Modulus M2 media server ("Chew Box"). See
[`../docs/CHEW-BOX-ROADMAP.md`](../docs/CHEW-BOX-ROADMAP.md) for the plan.

## Layout

- `braun/` — the on-screen UI (Braun / Dieter Rams style). Plain HTML/CSS/JS,
  served by the box's `:6555` server and shown full-screen in a Chrome kiosk.
  Talks to the Modulus HTTP API (`POST cmd=api://...`). This is the single UI
  intended to run on both the TV and (later) the Control4 touchscreen.
- `scripts/`
  - `braun-launch.sh` — boot launcher; starts the kiosk and keeps it in front
    of the stock MythFrontend. Installed on the box at
    `/home/mythtv/bin/braun-launch.sh`.
  - `diagnostics.sh` — read-only; gathers display/GPU/codec/recording/audio/
    server facts. Run on the box, paste output back.

## Deploy the UI to the box

From a machine that can reach the box (adjust for plink/pscp on Windows):

```bash
tar czf braun-ui.tgz -C braun .
scp braun-ui.tgz mythtv@192.168.1.72:/home/mythtv/
ssh mythtv@192.168.1.72 'mkdir -p /home/mythtv/braun && tar xzf /home/mythtv/braun-ui.tgz -C /home/mythtv/braun && ln -sf /home/mythtv/braun /.t/htsrv/braun'
```

Then reload the kiosk (or `wmctrl -a "Modulus"`). The UI is served at
`http://localhost:6555/braun/` on the box.

## Key box facts

- Recording = **SimpleScreenRecorder** OpenGL-capturing the Chrome app window,
  encoded H.264 (preset *"Modulus HQ H.264 MKV 1080p30 Surround"*), audio via
  PulseAudio.
- GPU ("Mx1") has **no hardware HEVC/VP9/AV1 decode** — the box is a 1080p
  H.264 machine; true 4K is out of scope for this hardware.
- `:6555` server (`SimpleHTTPServerMMS.py`) runs **20 worker threads** on one
  socket, so requests run in parallel; most cost is the shell script each
  request starts, so still keep client request counts low.
