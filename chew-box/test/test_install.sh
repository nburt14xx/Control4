#!/bin/bash
# Tests for chew-box/scripts/install.sh in a fake home folder: an update over a
# 1.3.0 layout (scripts in the box's own folder, old autostart entry), a second
# run, and a bundle with a missing file. Run: bash chew-box/test/test_install.sh
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
REPO=$(cd "$HERE/../.." && pwd)
T=$(mktemp -d)
cleanup() { pkill -f "$T/home/chewbox/bin/chewbox-ctl.sh watch" 2>/dev/null; rm -rf "$T"; }
trap cleanup EXIT
fail=0; pass=0
check() { if [ "$2" = "$3" ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL $1: expected [$3] got [$2]"; fi; }

# ---- the bundle, laid out as build-bundle.sh makes it
P="$T/pkg"; mkdir -p "$P/braun" "$P/bin"
cp "$REPO"/chew-box/braun/{index.html,app.css,app.js} "$P/braun/"
for f in chewbox-ctl.sh braun-launch.sh diagnostics.sh chewbox-investigate.sh apply-braun-hook.sh apply-appnav.sh chewbox-backup.sh; do cp "$REPO/chew-box/scripts/$f" "$P/bin/"; done
cp "$REPO/chew-box/scripts/install.sh" "$P/install.sh"

# ---- fakes: nothing runs, no window, no database rows
mkdir -p "$T/fake"
for c in pgrep wmctrl xdotool Mysql playback-stat.sh; do printf '#!/bin/bash\necho "%s $*" >>"%s/calls.log"\nexit 1\n' "$c" "$T" >"$T/fake/$c"; chmod +x "$T/fake/$c"; done
printf '#!/bin/bash\n[ "$1" = -n ] && shift\nexec "$@"\n' >"$T/fake/sudo"; chmod +x "$T/fake/sudo"
printf '#!/bin/bash\necho "mpv 0.34.1"\n' >"$T/fake/mpv"; chmod +x "$T/fake/mpv"   # the box has mpv

H="$T/home"
export PATH="$T/fake:$PATH" CHEWBOX_UI="$H/braun" CHEWBOX_HOME="$H/chewbox" CHEWBOX_OLDBIN="$H/bin" \
  CHEWBOX_HTSRV="$T/htsrv" CHEWBOX_AUTOSTART="$H/.config/autostart" CHEWBOX_STATE="$H/.chewbox" \
  CHEWBOX_PROFILE="$H/.config/braun-kiosk" CHEWBOX_OLDPROFILE="$T/tmp-braun-kiosk" CHEWBOX_THUMBS="$H/braun/thumbs" \
  CHEWBOX_ARTDIR="$T/art" CHEWBOX_MAINMENU="$T/mainmenu.sh" CHEWBOX_SYSCPU="$T/cpu" CHEWBOX_WATCH_SECS=3600 \
  CHEWBOX_BACKUP="$H/chewbox/backup" CHEWBOX_MODBROWSER="$T/modbrowser" CHEWBOX_ASOUNDRC="$H/.asoundrc" \
  CHEWBOX_MPV="$T/fake/mpv"
cp "$HERE/fixtures/modbrowser-standin.sh" "$T/modbrowser"
mkdir -p "$T/htsrv" "$T/art" "$H/.config/autostart" "$H/bin" "$H/braun"
echo 'chrome -k' >"$T/mainmenu.sh"

# ---- a 1.3.0 box: our scripts in the box's folder, the box's own script beside them
printf '#!/bin/bash\n# chewbox-ctl.sh - Chew Box settings helper (1.3.0)\n' >"$H/bin/chewbox-ctl.sh"
printf '#!/bin/bash\n## Launch the Braun kiosk (old)\n' >"$H/bin/braun-launch.sh"
printf '#!/bin/bash\n# the box s own diagnostics\n' >"$H/bin/diagnostics.sh"      # same name, not ours
printf '#!/bin/bash\n# box script\n' >"$H/bin/mainmenu.sh"
echo old >"$H/braun/app.js"
printf '[Desktop Entry]\nName=Braun\nExec=/home/mythtv/bin/braun-launch.sh\n' >"$H/.config/autostart/braun.desktop"
printf '[Desktop Entry]\nName=Other\nExec=/usr/bin/something\n' >"$H/.config/autostart/other.desktop"
mkdir -p "$T/tmp-braun-kiosk/Default"; echo prefs >"$T/tmp-braun-kiosk/Default/Preferences"

out=$(bash "$P/install.sh" 2>&1); rc=$?
check "install exit" "$rc" 0
for f in chewbox-ctl.sh braun-launch.sh diagnostics.sh chewbox-investigate.sh apply-braun-hook.sh apply-appnav.sh chewbox-backup.sh; do
  check "$f installed, runnable" "$([ -x "$H/chewbox/bin/$f" ] && cmp -s "$H/chewbox/bin/$f" "$P/bin/$f" && echo y)" y
done
check "UI installed" "$(cmp -s "$H/braun/app.js" "$P/braun/app.js" && echo y)" y
check "link to the UI" "$(readlink "$T/htsrv/braun")" "$H/braun"
PREV=$(ls -d "$H"/braun.prev-* | head -1)
check "old UI kept" "$(cat "$PREV/app.js")" old
check "our old helper moved out of the box folder" "$([ -e "$H/bin/chewbox-ctl.sh" ] && echo there || cat "$PREV/old-bin/chewbox-ctl.sh" | sed -n 2p)" "# chewbox-ctl.sh - Chew Box settings helper (1.3.0)"
check "our old launcher moved" "$([ -e "$H/bin/braun-launch.sh" ] && echo there || echo moved)" moved
check "box's own same-name script left" "$(sed -n 2p "$H/bin/diagnostics.sh")" "# the box s own diagnostics"
check "box script left" "$([ -e "$H/bin/mainmenu.sh" ] && echo y)" y
check "autostart entry" "$(grep '^Exec=' "$H/.config/autostart/braun-home.desktop")" "Exec=$H/chewbox/bin/braun-launch.sh"
check "old autostart entry out (kept)" "$(ls "$H/.config/autostart" | tr '\n' ' ')$(ls "$PREV" | grep -c was-in-autostart)" "braun-home.desktop other.desktop 1"
check "profile copied from /tmp" "$(cat "$H/.config/braun-kiosk/Default/Preferences" 2>/dev/null)" prefs
check "stock Home warned" "$(echo "$out" | grep -c 'apply-braun-hook.sh')" 1
check "app highlight offered" "$(echo "$out" | grep -c 'apply-appnav.sh')" 1
check "film sound fix not offered (withdrawn)" "$(echo "$out" | grep -c 'audioshare on')" 0
check "installer never writes .asoundrc" "$([ -e "$H/.asoundrc" ] && echo there || echo none)" none
check "installer never edits the box's modbrowser" "$(grep -c CHEWBOX-APPNAV "$T/modbrowser")" 0
check "version shown" "$(echo "$out" | grep -c '^Installed (version 1\.5\.0)')" 1
check "player named, with the way back" "$(echo "$out" | grep -c -e 'play in the Chew Box player (mpv)' -e 'player off')" 2
check "restart the box's way" "$(echo "$out" | grep -c 'boot r')" 1
check "no box file edited" "$(cat "$T/mainmenu.sh")" "chrome -k"
sleep 0.3
check "keep-alive loop started" "$(pgrep -f "$T/home/chewbox/bin/chewbox-ctl.sh watch" -c 2>/dev/null || /usr/bin/pgrep -cf "$T/home/chewbox/bin/chewbox-ctl.sh watch")" 1

# ---- again: same result, one more kept folder, still one autostart entry, one loop
sleep 1.1    # a new second, so a new dated folder
out=$(bash "$P/install.sh" 2>&1); rc=$?
check "second run exit" "$rc" 0
check "two kept folders" "$(ls -d "$H"/braun.prev-* | wc -l)" 2
check "still one autostart entry for us" "$(grep -l braun-launch "$H/.config/autostart"/*.desktop | wc -l)" 1
sleep 0.3
check "still one loop" "$(/usr/bin/pgrep -cf "$T/home/chewbox/bin/chewbox-ctl.sh watch")" 1

# ---- a bundle with a file missing changes nothing
rm "$P/bin/apply-braun-hook.sh"; echo changed >"$P/braun/app.js"
out=$(bash "$P/install.sh" 2>&1); rc=$?
check "incomplete bundle refused" "$rc:$(echo "$out" | grep -c 'Nothing changed')" "1:1"
check "UI untouched" "$(cmp -s "$H/braun/app.js" "$REPO/chew-box/braun/app.js" && echo y)" y
check "no third kept folder" "$(ls -d "$H"/braun.prev-* | wc -l)" 2

echo "install: $pass passed, $fail failed"
[ "$fail" = 0 ]
