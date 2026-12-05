#!/bin/bash
# Tests for chew-box/scripts/apply-braun-hook.sh on a stand-in for the box's mainmenu.sh
# (fixtures/mainmenu-standin.sh), with fake ps/wmctrl/xdotool/chrome/sudo.
# Run: bash chew-box/test/test_hook.sh
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
HOOK="$HERE/../scripts/apply-braun-hook.sh"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fail=0; pass=0
check() { if [ "$2" = "$3" ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL $1: expected [$3] got [$2]"; fi; }
export CHEWBOX_STATE="$T/state" CHEWBOX_BACKUP="$T/backup" FAKE="$T/fake"
mkdir -p "$FAKE" "$T/bin"
MM="$T/mainmenu.sh"
cp "$HERE/fixtures/mainmenu-standin.sh" "$MM"; chmod 755 "$MM"
orig=$(md5sum <"$MM")

# ---- editing the file
out=$(bash "$HOOK" --check "$MM"); check "check rc" "$?" 0
check "check changes nothing" "$(md5sum <"$MM")" "$orig"
out=$(bash "$HOOK" "$MM");         check "apply rc" "$?" 0
check "hook marker" "$(grep -c 'BRAUN-HOOK v2 begin' "$MM")" 1
bash -n "$MM";                     check "hooked file parses" "$?" 0
check "mode kept" "$(stat -c %a "$MM")" 755
check "backup is the original" "$(md5sum <"$(cat "$T/state/homehook.backup")")" "$orig"
check "state on" "$(cat "$T/state/homehook")" on
h1=$(md5sum <"$MM")
out=$(bash "$HOOK" "$MM");         check "second run rc" "$?" 0
check "second run changes nothing" "$(md5sum <"$MM")" "$h1"
out=$(bash "$HOOK" --undo "$MM");  check "undo rc" "$?" 0
check "undo restores the original" "$(md5sum <"$MM")" "$orig"
check "state off" "$(cat "$T/state/homehook")" off

cp "$MM" "$T/hand.sh"; echo '# keep the braun kiosk alive' >>"$T/hand.sh"; hm=$(md5sum <"$T/hand.sh")
bash "$HOOK" "$T/hand.sh" >/dev/null; check "hand-made hook refused" "$?" 4
check "hand-made hook untouched" "$(md5sum <"$T/hand.sh")" "$hm"
grep -v 'chrome -k' "$MM" >"$T/other.sh"
bash "$HOOK" "$T/other.sh" >/dev/null; check "unknown file refused" "$?" 3

# ---- what the hooked script does (fakes log what would have happened)
bash "$HOOK" --quiet "$MM"
cat >"$T/bin/ps" <<'F'
#!/bin/bash
case "$*" in *"args= -p"*) cat "$FAKE/parent" ;; *) cat "$FAKE/snap" 2>/dev/null ;; esac
F
printf '#!/bin/bash\n[ "$1 $2" = "getactivewindow getwindowname" ] && { cat "$FAKE/active"; exit 0; }\necho "xdotool $*" >>"$FAKE/log"\n' >"$T/bin/xdotool"
printf '#!/bin/bash\n[ "$1 $2" = "-l -p" ] && { cat "$FAKE/wmlist"; exit 0; }\necho "wmctrl $*" >>"$FAKE/log"\n' >"$T/bin/wmctrl"
printf '#!/bin/bash\necho "chrome $*" >>"$FAKE/log"\n' >"$T/bin/chrome"
printf '#!/bin/bash\necho "sudo $*" >>"$FAKE/log"\n' >"$T/bin/sudo"
printf '#!/bin/bash\n' >"$T/bin/key"
chmod +x "$T/bin/"*
cat >"$FAKE/snap" <<'F'
  100     1 /usr/bin/python3 /opt/System/bin/SimpleHTTPServerMMS.py
  200     1 /usr/bin/google-chrome-stable --new-window --kiosk --app=http://localhost:6555/braun/ --user-data-dir=/home/mythtv/.config/braun-kiosk --no-first-run
  201   200 /opt/google/chrome/chrome --type=zygote --no-zygote-sandbox
  202   201 /opt/google/chrome/chrome --type=renderer --lang=en-US
  203     1 /opt/google/chrome/chrome_crashpad_handler --database=/home/mythtv/.config/braun-kiosk/Crash Reports --url=x
  300     1 /tmp/chrome.Netflix0 --kiosk --user-data-dir=/home/mythtv/.streamaccts/Netflix
  301   300 /tmp/chrome.Netflix0 --type=renderer
  400     1 grep chrome
  500     1 /bin/bash /home/mythtv/chewbox/bin/chewbox-ctl.sh watch
F
printf '0x01 0 200 box Modulus\n0x02 0 300 box Netflix0 - Google Chrome\n' >"$FAKE/wmlist"
run() { : >"$FAKE/log"; echo "$1" >"$FAKE/parent"; echo "$2" >"$FAKE/active"; echo "$3" >"$FAKE/mmready"; echo 1 >"$FAKE/killok"
        PATH="$T/bin:$PATH" bash "$MM"; sleep 0.4; tr '\n' ';' <"$FAKE/log"; }
out=$(run "/bin/sh -c mainmenu.sh; playback-stat.sh -status" "Netflix0 - Google Chrome" 1)
check "Home from an app" "$out" "xdotool mousemove 50 50 click 1 mousemove 0 0;wmctrl -i -a 0x01;sudo kill 300 301;"
out=$(run "/bin/sh -c mainmenu.sh; playback-stat.sh -status" "Modulus" 1)
check "Home on the home screen: no click on its menu button" "$out" "wmctrl -i -a 0x01;sudo kill 300 301;"
out=$(run "/bin/bash /opt/System/bin/app -menu" "Modulus" 1)
check "box app menu: MythTV in front for its keys" "$out" "wmctrl -F -a MythTV Frontend;xdotool mousemove 50 50 click 1 mousemove 0 0;wmctrl -F -a MythTV Frontend;sudo kill 300 301;"
out=$(run "/bin/sh -c mainmenu.sh; DISPLAY=:0.0 xdotool key m; echo x" "Modulus" 0)
check "API jump that types into MythTV" "$out" "wmctrl -F -a MythTV Frontend;sudo kill 300 301;"
grep -v 'braun-kiosk' "$FAKE/snap" >"$FAKE/snap2"; mv "$FAKE/snap2" "$FAKE/snap"
out=$(run "/bin/sh -c mainmenu.sh; playback-stat.sh -status" "Netflix0 - Google Chrome" 0)
check "no home screen running: stock chrome -k" "$out" "chrome -k;"
echo 0 >"$FAKE/killok"
: >"$FAKE/log"; PATH="$T/bin:$PATH" bash "$MM"; sleep 0.3
check "recording running: Chrome left alone" "$(cat "$FAKE/log")" ""

# ---- the newer stock version (mms-scripts 5.0.257): "chrome -k live" closes only apps that are not
# recording and the box's own browser; the hook keeps that and adds the front/click handling
LIVE="$T/mainmenu-live.sh"
sed 's/^  1) chrome -k >\/dev\/null;;$/  1) chrome -k live >\/dev\/null;;/' "$HERE/fixtures/mainmenu-standin.sh" >"$LIVE"
check "live stand-in made" "$(grep -c '^  1) chrome -k live >/dev/null;;$' "$LIVE")" 1
lorig=$(md5sum <"$LIVE")
out=$(bash "$HOOK" --check "$LIVE"); check "live: check rc" "$?" 0
check "live: check says stock" "$out" "hook: $LIVE is a stock copy: the hook can be added"
out=$(bash "$HOOK" "$LIVE");         check "live: apply rc" "$?" 0
bash -n "$LIVE";                     check "live: hooked file parses" "$?" 0
check "live: stock line kept in the comment" "$(grep -c 'braunchromekill;;   # BRAUN-HOOK (stock: chrome -k live >/dev/null)' "$LIVE")" 1
check "live: no own kill list" "$(grep -c 'sudo kill' "$LIVE")" 0
out=$(bash "$HOOK" --undo "$LIVE");  check "live: undo restores" "$(md5sum <"$LIVE")" "$lorig"
cp "$LIVE" "$T/both.sh"; echo '  1) chrome -k >/dev/null;;' >>"$T/both.sh"
bash "$HOOK" "$T/both.sh" >/dev/null; check "both versions in one file refused" "$?" 3
bash "$HOOK" --quiet "$LIVE"
MM=$LIVE
cat >"$FAKE/snap" <<'F'
  100     1 /usr/bin/python3 /opt/System/bin/SimpleHTTPServerMMS.py
  200     1 /usr/bin/google-chrome-stable --new-window --kiosk --app=http://localhost:6555/braun/ --user-data-dir=/home/mythtv/.config/braun-kiosk --no-first-run
  201   200 /opt/google/chrome/chrome --type=zygote --no-zygote-sandbox
  300     1 /tmp/chrome.Netflix0 --kiosk --user-data-dir=/home/mythtv/.streamaccts/Netflix
F
out=$(run "/bin/sh -c mainmenu.sh; playback-stat.sh -status" "Netflix0 - Google Chrome" 1)
check "live: Home from an app" "$out" "xdotool mousemove 50 50 click 1 mousemove 0 0;chrome -k live;wmctrl -i -a 0x01;"
out=$(run "/bin/sh -c mainmenu.sh; playback-stat.sh -status" "Modulus" 1)
check "live: Home on the home screen: no click on its menu button" "$out" "chrome -k live;wmctrl -i -a 0x01;"
out=$(run "/bin/bash /opt/System/bin/app -menu" "Modulus" 1)
check "live: box app menu: MythTV in front for its keys" "$out" "wmctrl -F -a MythTV Frontend;xdotool mousemove 50 50 click 1 mousemove 0 0;chrome -k live;wmctrl -F -a MythTV Frontend;"
out=$(run "/bin/sh -c mainmenu.sh; DISPLAY=:0.0 xdotool key m; echo x" "Modulus" 0)
check "live: API jump that types into MythTV" "$out" "chrome -k live;wmctrl -F -a MythTV Frontend;"
grep -v 'braun-kiosk' "$FAKE/snap" >"$FAKE/snap2"; mv "$FAKE/snap2" "$FAKE/snap"
out=$(run "/bin/sh -c mainmenu.sh; playback-stat.sh -status" "Netflix0 - Google Chrome" 0)
check "live: no home screen running: stock chrome -k live" "$out" "chrome -k live;"
echo 0 >"$FAKE/killok"
: >"$FAKE/log"; PATH="$T/bin:$PATH" bash "$MM"; sleep 0.3
check "live: recording running: Chrome left alone" "$(cat "$FAKE/log")" ""

echo "apply-braun-hook: $pass passed, $fail failed"
[ "$fail" = 0 ]
