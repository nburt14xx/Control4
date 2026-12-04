#!/bin/bash
# Tests for chew-box/scripts/chewbox-ctl.sh against a fake Mysql, a fake
# cpufreq tree and a fake cover-art folder. Run: bash chew-box/test/test_ctl.sh
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
CTL="$HERE/../scripts/chewbox-ctl.sh"
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
fail=0; pass=0
check() { if [ "$2" = "$3" ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL $1: expected [$3] got [$2]"; fi; }

# ---- fake Mysql: displayprofiles rows "profileid data" in $T/db, videometadata in $T/vm
mkdir -p "$T/bin"
cat >"$T/bin/Mysql" <<'EOF'
#!/bin/bash
db="$FAKEDB/db"; [ "$1" = "-N" ] && shift; q="$1"
# the real wrapper rewrites its table shortcut " v " to " videometadata ": such SQL would break
case "$q" in *" v "*) echo "alias v" >>"$FAKEDB/badsql.log"; exit 1 ;; esac
case "$q" in
  *"count(*)"*"data<>'bicubic'"*) awk '$2!="bicubic"' "$db" | wc -l ;;
  *"count(*)"*) wc -l <"$db" ;;
  "select profileid, data"*) tr ' ' '\t' <"$db" ;;
  *"set data='bilinear'"*"data='bicubic'"*) sed -i 's/ bicubic$/ bilinear/' "$db" ;;
  *"set data='bicubic' where value='pref_upscale'") sed -i 's/ [a-z0-9]*$/ bicubic/' "$db" ;;
  *"profileid="*)
    v=$(echo "$q" | sed -n "s/.*set data='\([a-z0-9]*\)'.*/\1/p"); id=${q##*profileid=}
    sed -i "s/^$id [a-z0-9]*$/$id $v/" "$db" ;;
  "delete from filemarkup where type='2' and filename in (select"*) echo del >>"$FAKEDB/fm.log" ;;
  *bookmarkdb*) [ -e "$FAKEDB/nobm" ] || cat "$FAKEDB/vm" ;;
  *"select hash from videometadata where intid="*) echo "abc123hash" ;;
  *videometadata*) sed 's/\x1f[^\x1f]*$/\x1f/' "$FAKEDB/vm" ;;
esac
EOF
chmod +x "$T/bin/Mysql"
export PATH="$T/bin:$PATH" FAKEDB="$T" CHEWBOX_STATE="$T/state" CHEWBOX_SYSCPU="$T/cpu" \
       CHEWBOX_THUMBS="$T/thumbs" CHEWBOX_ARTDIR="$T/art"
printf '1 bilinear\n2 bilinear\n3 bicubic\n' >"$T/db"
for c in 0 1; do mkdir -p "$T/cpu/cpu$c/cpufreq"; echo schedutil >"$T/cpu/cpu$c/cpufreq/scaling_governor"; done
echo "performance schedutil powersave" >"$T/cpu/cpu0/cpufreq/scaling_available_governors"
# fake 'sudo -n' so the governor writes work when not root
printf '#!/bin/bash\n[ "$1" = -n ] && shift\nexec "$@"\n' >"$T/bin/sudo"; chmod +x "$T/bin/sudo"

kv() { echo "$1" | sed -n "s/^$2=//p"; }

# ---- upscaler
out=$(bash "$CTL" status);           check "initial upscale" "$(kv "$out" upscale)" off
out=$(bash "$CTL" upscale on);       check "upscale on" "$(kv "$out" upscale)" on
check "all rows bicubic" "$(cut -d' ' -f2 "$T/db" | sort -u)" bicubic
out=$(bash "$CTL" upscale off);      check "upscale off" "$(kv "$out" upscale)" off
check "originals restored" "$(tr '\n' ',' <"$T/db")" "1 bilinear,2 bilinear,3 bicubic,"
out=$(bash "$CTL" upscale toggle);   check "toggle -> on" "$(kv "$out" upscale)" on
echo "4 bicubic" >>"$T/db"           # a profile the backup never saw
out=$(bash "$CTL" upscale toggle);   check "toggle -> off" "$(kv "$out" upscale)" off
check "unknown profile to stock" "$(grep '^4 ' "$T/db")" "4 bilinear"
check "saved flag" "$(cat "$T/state/upscale")" off

# ---- boot re-applies a saved 'on' after the box resets the profiles
bash "$CTL" upscale on >/dev/null
printf '1 bilinear\n2 bilinear\n' >"$T/db"
out=$(bash "$CTL" boot);             check "boot re-applies upscale" "$(kv "$out" upscale)" on
bash "$CTL" upscale off >/dev/null

# ---- performance mode
out=$(bash "$CTL" perf on);          check "perf on" "$(kv "$out" perf)" on
check "cpu1 governor" "$(cat "$T/cpu/cpu1/cpufreq/scaling_governor")" performance
out=$(bash "$CTL" perf toggle);      check "perf toggle off" "$(kv "$out" perf)" off
check "previous governor back" "$(cat "$T/cpu/cpu1/cpufreq/scaling_governor")" schedutil
rm -rf "$T/cpu"
out=$(bash "$CTL" status);           check "no cpufreq" "$(kv "$out" perf)" n/a

# ---- library JSON (10 fields: ..., length, bookmark data "mark@@@...@@@fps")
printf '12\x1fThe Bear\x1fSystem\x1f1\x1f1\x1f2023\x1fbear.jpg\x1fbearfan.jpg\x1f30\x1f27000@@@a@@@b@@@f.mkv@@@c@@@d@@@29.97\n' >"$T/vm"
printf '11\x1fHow High\x1f\x1f0\x1f0\x1f2001\x1fNo Cover\x1f\x1f93\x1f\n' >>"$T/vm"
printf 'garbage line\n' >>"$T/vm"
pyq='import json,sys; d=json.load(sys.stdin); a,b=d["items"]; print(len(d["items"]), a["season"], a["subtitle"], a["length"], a["resume"], repr(b["coverfile"]), b["resume"], d["full"])'
out=$(bash "$CTL" library)
check "library json" "$(echo "$out" | python3 -c "$pyq")" "2 1 System 30 900 '' 0 True"
touch "$T/nobm"
out=$(bash "$CTL" library)
check "library without bookmark table" "$(echo "$out" | python3 -c "$pyq")" "2 1 System 30 0 '' 0 True"
rm -f "$T/nobm"

# ---- start over: clears the bookmark by hash, then plays
printf '#!/bin/bash\necho "$@" >>"$FAKEDB/bm.log"\n' >"$T/bin/bookmark-manage.sh"
printf '#!/bin/bash\necho "$@" >>"$FAKEDB/play.log"\n' >"$T/bin/movie-play"
chmod +x "$T/bin/bookmark-manage.sh" "$T/bin/movie-play"
out=$(bash "$CTL" startover 1280); sleep 0.3
check "startover answer" "$out" "startover=1280"
check "bookmark cleared" "$(cat "$T/bm.log")" "-c abc123hash"
check "played" "$(cat "$T/play.log")" "-i 1280"
check "no SQL trips the wrapper's ' v ' shortcut" "$(cat "$T/badsql.log" 2>/dev/null)" ""
check "MythTV's own resume marks removed too" "$(wc -l <"$T/fm.log" | tr -d ' ')" 2
bash "$CTL" startover "12; reboot" >/dev/null 2>&1; check "startover refuses junk" "$?" 2

# ---- play one item without the box's auto-next-episode
: >"$T/play.log"
out=$(bash "$CTL" play 77); sleep 0.3
check "play answer" "$out" "play=77"
check "play uses -noautonext" "$(cat "$T/play.log")" "-i 77 -noautonext"
bash "$CTL" play "7 -k" >/dev/null 2>&1; check "play refuses junk" "$?" 2

# ---- front: raises the home screen window
printf '#!/bin/bash\necho "$@" >>"$FAKEDB/wm.log"\n' >"$T/bin/wmctrl"; chmod +x "$T/bin/wmctrl"
out=$(bash "$CTL" front);            check "front answer" "$out" "front=ok"
check "front raises Modulus" "$(cat "$T/wm.log")" "-a Modulus"

# ---- home hook check
export CHEWBOX_MAINMENU="$T/mainmenu.sh"
out=$(bash "$CTL" status);           check "no mainmenu" "$(kv "$out" homehook)" n/a
echo 'chrome -k' >"$T/mainmenu.sh"
out=$(bash "$CTL" status);           check "stock mainmenu" "$(kv "$out" homehook)" no
echo '# braun hook' >>"$T/mainmenu.sh"
out=$(bash "$CTL" status);           check "hooked mainmenu" "$(kv "$out" homehook)" yes

# ---- thumbnails (only if ffmpeg exists here)
if command -v ffmpeg >/dev/null 2>&1; then
  mkdir -p "$T/art/sub"
  ffmpeg -loglevel error -f lavfi -i color=c=red:s=800x1200 -frames:v 1 "$T/art/sub/poster one.jpg"
  bash "$CTL" thumbs-run
  check "thumb made" "$(ls "$T/thumbs")" "sub__poster one.jpg.jpg"
  check "thumb width" "$(ffprobe -v error -show_entries stream=width -of csv=p=0 "$T/thumbs/sub__poster one.jpg.jpg")" 360
else
  echo "(ffmpeg not installed: thumbnail test skipped)"
fi

# ---- bad arguments are refused
bash "$CTL" upscale sideways >/dev/null 2>&1; check "bad arg exit" "$?" 2
bash "$CTL" "status; reboot" >/dev/null 2>&1; check "injection exit" "$?" 2

echo "chewbox-ctl: $pass passed, $fail failed"
[ "$fail" = 0 ]
