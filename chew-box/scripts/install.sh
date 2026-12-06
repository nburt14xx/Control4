#!/bin/bash
# Install or update Chew Box on the Modulus. Run as mythtv from the unpacked bundle:
#   mkdir -p ~/chewbox-pkg && tar xzf ~/chewbox-bundle.tgz -C ~/chewbox-pkg && bash ~/chewbox-pkg/install.sh
# Touches only:
#   /home/mythtv/braun                          the home screen (web page)
#   /home/mythtv/chewbox/bin                    our scripts (our own folder: /home/mythtv/bin is the
#                                               box's /opt/System/bin, which the box's updater owns)
#   ~/.config/autostart/braun-home.desktop      starts the home screen at login (an existing
#                                               autostart entry for braun-launch.sh is pointed here)
#   /.t/htsrv/braun                             the link the box's web server serves the page from
# Copies that versions 1.3.0 and older put in /home/mythtv/bin are moved into the dated backup folder.
# It never edits the box's own scripts. The Home-button hook and the arrow-key highlight in apps
# are separate, optional steps:
#   bash ~/chewbox/bin/apply-braun-hook.sh      (see that file)
#   bash ~/chewbox/bin/apply-appnav.sh          (see that file)
set -e
SRC=$(cd "$(dirname "$0")" && pwd)
UI=${CHEWBOX_UI:-/home/mythtv/braun}
CB=${CHEWBOX_HOME:-/home/mythtv/chewbox}
BIN=$CB/bin
OLDBIN=${CHEWBOX_OLDBIN:-/home/mythtv/bin}
HTSRV=${CHEWBOX_HTSRV:-/.t/htsrv}
AUTOSTART=${CHEWBOX_AUTOSTART:-/home/mythtv/.config/autostart}
UIFILES="index.html app.css app.js"
SCRIPTS="chewbox-ctl.sh braun-launch.sh diagnostics.sh chewbox-investigate.sh apply-braun-hook.sh apply-appnav.sh chewbox-backup.sh"

# ---- 1. check everything first, change nothing until all is in place
for f in $UIFILES; do [ -s "$SRC/braun/$f" ] || { echo "STOP: bundle incomplete, braun/$f missing. Nothing changed."; exit 1; }; done
for f in $SCRIPTS; do [ -s "$SRC/bin/$f" ] || { echo "STOP: bundle incomplete, bin/$f missing. Nothing changed."; exit 1; }; done
mkdir -p "$UI" "$BIN" "$AUTOSTART" 2>/dev/null || true
for d in "$UI" "$BIN" "$AUTOSTART"; do
  [ -d "$d" ] && [ -w "$d" ] || { echo "STOP: cannot write to $d (run as mythtv). Nothing changed."; exit 1; }
done

# ---- 2. keep what was there before, every time, in a dated folder (never overwritten)
# Undo: copy the files back from that folder (README "Undo"); the old autostart entry is in it too.
ours() { [ -f "$1" ] && head -5 "$1" | grep -qi 'chew box\|braun'; }
PREV="$UI.prev-$(date +%Y%m%d-%H%M%S)"
mkdir -p "$PREV"
for f in $UIFILES; do [ -f "$UI/$f" ] && cp -p "$UI/$f" "$PREV/"; done
for f in $SCRIPTS; do [ -f "$BIN/$f" ] && cp -p "$BIN/$f" "$PREV/"; done
OLD_STARTERS=$(grep -l 'braun-launch.sh' "$AUTOSTART"/*.desktop 2>/dev/null || true)
for f in $OLD_STARTERS; do cp -p "$f" "$PREV/"; done
MOVED=""
if [ "$(readlink -f "$OLDBIN" 2>/dev/null)" != "$(readlink -f "$BIN")" ]; then
  for f in $SCRIPTS; do
    if ours "$OLDBIN/$f"; then
      mkdir -p "$PREV/old-bin"
      if mv -f "$OLDBIN/$f" "$PREV/old-bin/" 2>/dev/null; then MOVED="$MOVED $f"
      else cp -p "$OLDBIN/$f" "$PREV/old-bin/" 2>/dev/null || true
           echo "note: could not move $OLDBIN/$f (not ours to delete there?): left in place, unused"; fi
    fi
  done
fi
echo "previous files kept in: $PREV"
[ -n "$MOVED" ] && echo "moved out of $OLDBIN (the box's own folder):$MOVED"

# ---- 3. copy the new files
for f in $UIFILES; do cp "$SRC/braun/$f" "$UI/$f.new" && mv -f "$UI/$f.new" "$UI/$f"; done
for f in $SCRIPTS; do cp "$SRC/bin/$f" "$BIN/$f.new" && chmod +x "$BIN/$f.new" && mv -f "$BIN/$f.new" "$BIN/$f"; done
ln -sfn "$UI" "$HTSRV/braun" 2>/dev/null || echo "note: could not link $HTSRV/braun (the launcher retries at login)"

# ---- 4. start at login: our entry, and any older entry for braun-launch.sh pointed at the new place
cat >"$AUTOSTART/braun-home.desktop.new" <<EOF
[Desktop Entry]
Type=Application
Name=Chew Box home screen
Comment=Chew Box (Braun) home screen kiosk. Installed by chew-box install.sh; remove this file to stop it.
Exec=$BIN/braun-launch.sh
Terminal=false
Hidden=false
X-GNOME-Autostart-enabled=true
EOF
mv -f "$AUTOSTART/braun-home.desktop.new" "$AUTOSTART/braun-home.desktop"
for f in $OLD_STARTERS; do
  [ "$f" = "$AUTOSTART/braun-home.desktop" ] && continue
  # a second entry would start the launcher twice: keep its copy in $PREV, take it out of autostart
  mv -f "$f" "$PREV/$(basename "$f").was-in-autostart" && echo "older autostart entry $(basename "$f") replaced by braun-home.desktop"
done

echo "--- Chew Box settings helper:"
"$BIN/chewbox-ctl.sh" status
"$BIN/chewbox-ctl.sh" thumbs >/dev/null && echo "poster thumbnails: building in the background"
# the keep-alive loop (re-links /braun when the box's web server restarts); one copy only
(setsid nohup "$BIN/chewbox-ctl.sh" watch >/dev/null 2>&1 &) 2>/dev/null || true

# reload the home screen if it's running
# (not while a stream recording runs: raising the home screen would cover the recorded window)
if pgrep -f "/tmp/gsr-record" >/dev/null; then
  echo "A recording is running: home screen NOT reloaded. Press F5 on it later."
elif pgrep -f "user-data-dir=.*braun-kiosk" >/dev/null; then
  DISPLAY=:0 wmctrl -F -a "Modulus" 2>/dev/null && DISPLAY=:0 xdotool key F5 2>/dev/null || true
fi
# The home screen's saved data (app order, playlists) used to live in /tmp,
# which is emptied at boot. Copy it to its new home now, while it still exists.
# Best effort: changes made between now and the restart are not carried over.
PROFILE=${CHEWBOX_PROFILE:-/home/mythtv/.config/braun-kiosk}
OLDPROFILE=${CHEWBOX_OLDPROFILE:-/tmp/braun-kiosk}
if [ ! -d "$PROFILE" ] && [ -d "$OLDPROFILE" ]; then
  sleep 2   # let the reloaded page write its settings
  mkdir -p "$PROFILE" && (cd "$OLDPROFILE" && tar cf - --exclude='Singleton*' .) | tar xf - -C "$PROFILE" 2>/dev/null \
    && echo "home screen settings copied to $PROFILE"
fi

if "$BIN/chewbox-ctl.sh" status | grep -q '^homehook=no'; then
  echo "WARNING: /opt/System/bin/mainmenu.sh is the stock one. The remote's Home button"
  echo "         (and Control4 room-on) would close the Chew Box home screen, or (newer box"
  echo "         versions) leave MythTV's menu in front of it."
  echo "         To add the hook: bash $BIN/apply-braun-hook.sh"
fi
if "$BIN/chewbox-ctl.sh" status | grep -q '^appnav=no'; then
  echo "Optional: arrow keys that highlight links and buttons inside the apps:"
  echo "          bash $BIN/apply-appnav.sh"
fi
if "$BIN/chewbox-ctl.sh" status | grep -q '^audioshare=yes'; then
  "$BIN/chewbox-ctl.sh" audioshare off >/dev/null
  echo "Removed the audioshare block from ~/.asoundrc (it hangs the sound server). Restart the box."
fi
case "$("$BIN/chewbox-ctl.sh" player status)" in
  cbplayer=on)  echo "Films and shows from the home screen and Control4 play in the Chew Box player (mpv)."
                echo "  Back to the box's own player: Settings > Chew Box player on the TV, or"
                echo "  $BIN/chewbox-ctl.sh player off" ;;
  cbplayer=off) echo "Films and shows play in the box's own player (Chew Box player switched off):"
                echo "  $BIN/chewbox-ctl.sh player on   to use the Chew Box player" ;;
  *)            echo "Note: no mpv on this box: films and shows play in the box's own player." ;;
esac
echo "Installed (version $("$BIN/chewbox-ctl.sh" status | sed -n 's/^version=//p'))."
echo "Restart the box once when convenient so the home screen starts from its new place."
echo "Use the box's own restart, which shuts its database down cleanly:  /opt/System/bin/boot r"
