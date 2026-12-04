#!/bin/bash
# Install or update Chew Box on the Modulus. Run as mythtv from the unpacked bundle:
#   mkdir -p ~/chewbox-pkg && tar xzf ~/chewbox-bundle.tgz -C ~/chewbox-pkg && bash ~/chewbox-pkg/install.sh
# Touches only /home/mythtv/braun, /home/mythtv/bin and the /.t/htsrv/braun link.
set -e
SRC=$(cd "$(dirname "$0")" && pwd)
UI=${CHEWBOX_UI:-/home/mythtv/braun}
BIN=${CHEWBOX_BIN:-/home/mythtv/bin}
HTSRV=${CHEWBOX_HTSRV:-/.t/htsrv}
mkdir -p "$UI" "$BIN"

# Keep what was there before, every time, in a dated folder (never overwritten):
#   UI back:        cp <folder>/index.html <folder>/app.css <folder>/app.js ~/braun/
#   launcher back:  cp <folder>/braun-launch.sh ~/bin/
if [ -f "$UI/index.html" ] || [ -f "$BIN/braun-launch.sh" ]; then
  PREV="$UI.prev-$(date +%Y%m%d-%H%M%S)"
  mkdir -p "$PREV"
  cp -p "$UI"/index.html "$UI"/app.css "$UI"/app.js "$BIN"/braun-launch.sh "$BIN"/chewbox-ctl.sh "$PREV"/ 2>/dev/null || true
  echo "previous files kept in: $PREV"
fi
cp "$SRC"/braun/index.html "$SRC"/braun/app.css "$SRC"/braun/app.js "$UI"/
for f in chewbox-ctl.sh braun-launch.sh diagnostics.sh chewbox-investigate.sh; do
  cp "$SRC/bin/$f" "$BIN/$f" && chmod +x "$BIN/$f"
done
ln -sfn "$UI" "$HTSRV/braun" 2>/dev/null || true

echo "--- Chew Box settings helper:"
"$BIN/chewbox-ctl.sh" status
"$BIN/chewbox-ctl.sh" thumbs >/dev/null && echo "poster thumbnails: building in the background"

# reload the home screen if it's running
# (not while a stream recording runs: raising the home screen would cover the recorded window)
if pgrep -f "/tmp/gsr-record" >/dev/null; then
  echo "A recording is running: home screen NOT reloaded. Press F5 on it later."
elif pgrep -f "user-data-dir=.*braun-kiosk" >/dev/null; then
  DISPLAY=:0 wmctrl -a "Modulus" 2>/dev/null && DISPLAY=:0 xdotool key F5 2>/dev/null || true
fi
# The home screen's saved data (app order, playlists) used to live in /tmp,
# which is emptied at boot. Copy it to its new home now, while it still exists.
# Best effort: changes made between now and the reboot are not carried over.
PROFILE=${CHEWBOX_PROFILE:-/home/mythtv/.config/braun-kiosk}
OLDPROFILE=${CHEWBOX_OLDPROFILE:-/tmp/braun-kiosk}
if [ ! -d "$PROFILE" ] && [ -d "$OLDPROFILE" ]; then
  sleep 2   # let the reloaded page write its settings
  mkdir -p "$PROFILE" && (cd "$OLDPROFILE" && tar cf - --exclude='Singleton*' .) | tar xf - -C "$PROFILE" 2>/dev/null \
    && echo "home screen settings copied to $PROFILE"
fi

if "$BIN/chewbox-ctl.sh" status | grep -q '^homehook=no'; then
  echo "WARNING: /opt/System/bin/mainmenu.sh is the stock one. The remote's Home button"
  echo "         (and Control4 room-on) would close the Chew Box home screen. Re-apply the Braun hook."
fi
echo "Installed. Reboot once (sudo reboot) so the new launcher speed flags take effect."
