#!/bin/bash
## Launch the Braun kiosk on boot, keep it in front of MythFrontend.
## Installed on the box at /home/mythtv/bin/braun-launch.sh and run from
## ~/.config/autostart/braun-home.desktop. Reversible (see roadmap).
export DISPLAY=:0
URL="http://localhost:6555/braun/"
# Chrome profile for the home screen. It holds app order, playlists and
# screen settings, so it lives in the home folder: /tmp is emptied at boot.
PROFILE=/home/mythtv/.config/braun-kiosk
if [ ! -d "$PROFILE" ] && [ -d /tmp/braun-kiosk ]; then
  mkdir -p "$(dirname "$PROFILE")" && cp -a /tmp/braun-kiosk "$PROFILE" 2>/dev/null
fi
mkdir -p "$PROFILE"

# already running? just make sure it's on top.
if pgrep -f "user-data-dir=.*braun-kiosk" >/dev/null; then
  for i in $(seq 1 20); do wmctrl -a "Modulus" 2>/dev/null; sleep 1; done
  exit 0
fi

# 1) wait for the API server
for i in $(seq 1 90); do curl -s -o /dev/null --max-time 2 "http://localhost:6555/" && break; sleep 1; done
# 2) re-create our served path (htsrv docroot is rebuilt on server restart)
mkdir -p /.t/htsrv 2>/dev/null; ln -sfn /home/mythtv/braun /.t/htsrv/braun 2>/dev/null
# 3) wait for the page
for i in $(seq 1 30); do curl -s -o /dev/null --max-time 2 "$URL" && break; sleep 1; done
# 4) launch kiosk in the background
# Re-apply saved Chew Box settings (upscaler, performance mode) and refresh
# poster thumbnails in the background.
[ -x /home/mythtv/bin/chewbox-ctl.sh ] && /home/mythtv/bin/chewbox-ctl.sh boot >/tmp/chewbox-boot.log 2>&1 &

# Speed flags: keep the home screen awake while an app covers it (so Home is
# instant instead of a cold repaint) and rasterize on the GPU.
/usr/bin/google-chrome-stable --new-window --kiosk --app="$URL" \
  --user-data-dir="$PROFILE" --no-first-run --disable-translate \
  --password-store=basic --overscroll-history-navigation=0 \
  --disable-background-timer-throttling --disable-renderer-backgrounding \
  --disable-backgrounding-occluded-windows --enable-gpu-rasterization \
  >/tmp/braun-kiosk.log 2>&1 &
# 5) once the window appears, keep it on top ~30s to win the boot race
for i in $(seq 1 60); do wmctrl -l | grep -q " Modulus$" && break; sleep 1; done
for i in $(seq 1 30); do wmctrl -a "Modulus" 2>/dev/null; sleep 1; done
