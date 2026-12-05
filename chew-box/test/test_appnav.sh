#!/bin/bash
# Tests for chew-box/scripts/apply-appnav.sh on a stand-in for the box's modbrowser
# (fixtures/modbrowser-standin.sh). Run: bash chew-box/test/test_appnav.sh
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
NAV="$HERE/../scripts/apply-appnav.sh"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
fail=0; pass=0
check() { if [ "$2" = "$3" ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL $1: expected [$3] got [$2]"; fi; }
export CHEWBOX_STATE="$T/state" CHEWBOX_BACKUP="$T/backup"
MB="$T/modbrowser"
cp "$HERE/fixtures/modbrowser-standin.sh" "$MB"; chmod 755 "$MB"
orig=$(md5sum <"$MB")
stock_run=$(bash "$MB")

out=$(bash "$NAV" --check "$MB");  check "check rc" "$?" 0
check "check says it can" "$out" "appnav: $MB is a stock copy: the flag can be added"
check "check changes nothing" "$(md5sum <"$MB")" "$orig"
out=$(bash "$NAV" "$MB");          check "apply rc" "$?" 0
check "marker once" "$(grep -c 'CHEWBOX-APPNAV v1' "$MB")" 1
bash -n "$MB";                     check "edited file parses" "$?" 0
check "mode kept" "$(stat -c %a "$MB")" 755
check "apps start with the flag, everything else as before" "$(bash "$MB")" \
  "/tmp/chrome.Netflix0 --kiosk --no-default-browser-check --no-first-run --enable-spatial-navigation --remote-debugging-port=9222 --user-data-dir=/home/mythtv/.streamaccts/Netflix https://www.netflix.com"
check "only the one line changed" "$(diff "$T/backup/"modbrowser.stock-* "$MB" | grep -c '^[<>]')" 2
check "backup is the original" "$(md5sum <"$(cat "$T/state/appnav.backup")")" "$orig"
check "state on" "$(cat "$T/state/appnav")" on
h1=$(md5sum <"$MB")
out=$(bash "$NAV" "$MB");          check "second run rc" "$?" 0
check "second run says so" "$out" "appnav: already present in $MB"
check "second run changes nothing" "$(md5sum <"$MB")" "$h1"
out=$(bash "$NAV" --check "$MB");  check "check on an edited file" "$out" "appnav: already present in $MB"
out=$(bash "$NAV" --undo "$MB");   check "undo rc" "$?" 0
check "undo restores the original" "$(md5sum <"$MB")" "$orig"
check "undo: apps as stock" "$(bash "$MB")" "$stock_run"
check "state off" "$(cat "$T/state/appnav")" off
out=$(bash "$NAV" --undo "$MB");   check "undo on a stock file leaves it" "$?" 0
check "undo on a stock file changes nothing" "$(md5sum <"$MB")" "$orig"

# a link is edited where it points; the link stays a link
ln -s "$MB" "$T/link"
bash "$NAV" --quiet "$T/link";     check "through a link rc" "$?" 0
check "link still a link" "$([ -L "$T/link" ] && echo yes)" yes
check "target edited" "$(grep -c 'CHEWBOX-APPNAV' "$MB")" 1
bash "$NAV" --quiet --undo "$T/link"
check "target restored" "$(md5sum <"$MB")" "$orig"

# files it does not know are left alone
sed 's/--no-first-run"/--no-first-run --enable-spatial-navigation"/' "$MB" >"$T/hand"; hm=$(md5sum <"$T/hand")
bash "$NAV" "$T/hand" >/dev/null;  check "hand-made flag refused" "$?" 4
check "hand-made flag untouched" "$(md5sum <"$T/hand")" "$hm"
sed 's/--no-first-run"/--no-first-run --mute-audio"/' "$MB" >"$T/other"; om=$(md5sum <"$T/other")
bash "$NAV" "$T/other" >/dev/null; check "changed stock line refused" "$?" 3
check "changed stock line untouched" "$(md5sum <"$T/other")" "$om"
cat "$MB" "$MB" >"$T/twice"
bash "$NAV" "$T/twice" >/dev/null; check "line twice refused" "$?" 3
sed 's/CHEWBOX-APPNAV v1/CHEWBOX-APPNAV v0/' <(bash "$NAV" --quiet "$MB" >/dev/null; cat "$MB") >"$T/old"
bash "$NAV" "$T/old" >/dev/null;   check "older version: undo first" "$?" 4
bash "$NAV" --quiet --undo "$MB"
bash "$NAV" "$T/missing" >/dev/null; check "missing file" "$?" 2
bash "$NAV" --bogus >/dev/null;    check "bad option" "$?" 2

# cannot write the file (and no sudo): nothing changed, state not set (root can write anything: skipped)
if [ "$(id -u)" != 0 ]; then
mkdir -p "$T/ro" "$T/bin"; cp "$MB" "$T/ro/modbrowser"; chmod 555 "$T/ro"; chmod 444 "$T/ro/modbrowser"
printf '#!/bin/bash\nexit 1\n' >"$T/bin/sudo"; chmod +x "$T/bin/sudo"
rm -f "$T/state/appnav"
PATH="$T/bin:$PATH" bash "$NAV" "$T/ro/modbrowser" >/dev/null; check "read-only file rc" "$?" 7
check "read-only file untouched" "$(md5sum <"$T/ro/modbrowser")" "$orig"
check "read-only: state not set" "$(cat "$T/state/appnav" 2>/dev/null)" ""
chmod 755 "$T/ro"
else echo "(read-only case skipped: running as root)"; fi

echo "apply-appnav: $pass passed, $fail failed"
[ "$fail" = 0 ]
