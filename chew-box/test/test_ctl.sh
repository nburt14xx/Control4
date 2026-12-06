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
db="$FAKEDB/db"; force=n
while :; do case "$1" in -f) force=y; shift ;; -N) shift ;; *) break ;; esac; done
q="$1"
echo "$q" >>"$FAKEDB/sql.log"
# the helper must skip the wrapper's endless wait (-f); a hung database is simulated too
[ "$force" = y ] || echo "$q" >>"$FAKEDB/nof.log"
[ -e "$FAKEDB/dbhang" ] && exec sleep 30
# the real wrapper rewrites its table shortcut " v " to " videometadata ": such SQL would break
case "$q" in *" v "*) echo "alias v" >>"$FAKEDB/badsql.log"; exit 1 ;; esac
case "$q" in
  *"information_schema.processlist where command='Killed'"*) cat "$FAKEDB/killed" 2>/dev/null || echo 0 ;;
  *"count(*)"*"data<>'bicubic'"*) awk '$2!="bicubic"' "$db" | wc -l ;;
  *"count(*)"*) wc -l <"$db" ;;
  "select profileid, data"*) tr ' ' '\t' <"$db" ;;
  *"set data='bilinear'"*"data='bicubic'"*) sed -i 's/ bicubic$/ bilinear/' "$db" ;;
  *"set data='bicubic' where value='pref_upscale'") sed -i 's/ [a-z0-9]*$/ bicubic/' "$db" ;;
  *"profileid="*)
    v=$(echo "$q" | sed -n "s/.*set data='\([a-z0-9]*\)'.*/\1/p"); id=${q##*profileid=}
    sed -i "s/^$id [a-z0-9]*$/$id $v/" "$db" ;;
  "delete from filemarkup where type='2' and filename in (select"*) echo del >>"$FAKEDB/fm.log" ;;
  *"select recordedid from recorded"*) cat "$FAKEDB/recid" 2>/dev/null ;;
  "delete from recordedmarkup where type='2'"*"recordedid="*) echo "${q##*recordedid=}" | tr -d ')' >>"$FAKEDB/rm.log" ;;
  *bookmarkdb*) [ -e "$FAKEDB/nobm" ] || cat "$FAKEDB/vm" ;;
  *"select hash from videometadata where intid="*) echo "abc123hash" ;;
  *videometadata*) sed 's/\x1f[^\x1f]*$/\x1f/' "$FAKEDB/vm" ;;
esac
EOF
chmod +x "$T/bin/Mysql"
export PATH="$T/bin:$PATH" FAKEDB="$T" CHEWBOX_STATE="$T/state" CHEWBOX_SYSCPU="$T/cpu" CHEWBOX_ASOUNDRC="$T/home/.asoundrc" CHEWBOX_BACKUP="$T/backup" \
       CHEWBOX_THUMBS="$T/thumbs" CHEWBOX_ARTDIR="$T/art"
# the watch that every play starts (player-front) ends quickly here
export CHEWBOX_PF_TRIES=4 CHEWBOX_PF_SECS=0.05
printf '1 bilinear\n2 bilinear\n3 bicubic\n' >"$T/db"
for c in 0 1; do mkdir -p "$T/cpu/cpu$c/cpufreq"; echo schedutil >"$T/cpu/cpu$c/cpufreq/scaling_governor"; done
echo "performance schedutil powersave" >"$T/cpu/cpu0/cpufreq/scaling_available_governors"
# fake 'sudo -n' so the governor writes work when not root
printf '#!/bin/bash\n[ "$1" = -n ] && shift\nexec "$@"\n' >"$T/bin/sudo"; chmod +x "$T/bin/sudo"
# fake pgrep: only the box's playback-profile rebuild is ever looked for
cat >"$T/bin/pgrep" <<'EOF2'
#!/bin/bash
case "$*" in
  "-f /tmp/gsr-record") [ -e "$FAKEDB/recording" ] ;;
  *mythconverg-vpp*) [ -e "$FAKEDB/vpprunning" ] ;;
  *braun-kiosk*)     [ -e "$FAKEDB/kiosk" ] ;;
  *mythfrontend*)    [ -e "$FAKEDB/mfe" ] ;;
  *chrome*)          [ -e "$FAKEDB/playing" ] ;;
  *movie-play*)      [ -e "$FAKEDB/mpbusy" ] ;;
  *) exit 1 ;;
esac
EOF2
chmod +x "$T/bin/pgrep"
# fake ps: the process list comes from $T/ps
printf '#!/bin/bash\ncat "$FAKEDB/ps" 2>/dev/null\n' >"$T/bin/ps"; chmod +x "$T/bin/ps"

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
# ...and so does any status call (the box resets them at every frontend start)...
printf '1 bilinear\n2 bilinear\n' >"$T/db"
touch "$T/vpprunning"
out=$(bash "$CTL" status);           check "no heal while the box rebuilds" "$(kv "$out" upscale)" off
rm -f "$T/vpprunning"
out=$(bash "$CTL" status);           check "status heals upscale" "$(kv "$out" upscale)" on
bash "$CTL" upscale off >/dev/null
: >"$T/sql.log"
bash "$CTL" status >/dev/null;       check "no heal when off" "$(grep -c '^update' "$T/sql.log")" 0

# ---- performance mode
out=$(bash "$CTL" perf on);          check "perf on" "$(kv "$out" perf)" on
check "cpu1 governor" "$(cat "$T/cpu/cpu1/cpufreq/scaling_governor")" performance
out=$(bash "$CTL" perf toggle);      check "perf toggle off" "$(kv "$out" perf)" off
check "previous governor back" "$(cat "$T/cpu/cpu1/cpufreq/scaling_governor")" schedutil
rm -rf "$T/cpu"
out=$(bash "$CTL" status);           check "no cpufreq" "$(kv "$out" perf)" n/a

# ---- library JSON (13 fields: ..., length, category, contenttype, hash, bookmark data "mark@@@...@@@fps")
printf '12\x1fThe Bear\x1fSystem\x1f1\x1f1\x1f2023\x1fbear.jpg\x1fbearfan.jpg\x1f30\x1f9\x1fTELEVISION\x1fh12\x1f27000@@@a@@@b@@@f.mkv@@@c@@@d@@@29.97\n' >"$T/vm"
printf '11\x1fHow High\x1f\x1f0\x1f0\x1f2001\x1fNo Cover\x1fFAIL1FA\x1f93\x1f1\x1fMOVIE\x1fh11\x1f\n' >>"$T/vm"
printf 'garbage line\n' >>"$T/vm"
pyq='import json,sys; d=json.load(sys.stdin); a,b=d["items"]; print(len(d["items"]), a["season"], a["subtitle"], a["length"], a["resume"], a["category"], a["contenttype"], a["hash"], repr(b["coverfile"]), repr(b["fanart"]), b["resume"], d["full"])'
: >"$T/sql.log"
out=$(bash "$CTL" library)
check "library json" "$(echo "$out" | python3 -c "$pyq")" "2 1 System 30 892 9 TELEVISION h12 '' '' 0 True"
check "library leaves out trailers" "$(grep -c 'ifnull(category,0)<>6' "$T/sql.log")" 1
check "library leaves out bookmark objects" "$(grep -c "not like '%.bookmark:%.bm'" "$T/sql.log")" 1
touch "$T/nobm"
out=$(bash "$CTL" library)
check "library without bookmark table" "$(echo "$out" | python3 -c "$pyq")" "2 1 System 30 0 9 TELEVISION h12 '' '' 0 True"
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
# an item that is also a MythTV TV recording: only that recording's bookmark goes
: >"$T/bm.log"; echo 4417 >"$T/recid"
out=$(bash "$CTL" startover 1281); sleep 0.3
check "DVR item: recording bookmark cleared" "$(cat "$T/rm.log")" "4417"
check "DVR item: bookmark-manage not used" "$(cat "$T/bm.log")" ""
rm -f "$T/recid"

# ---- play one item without the box's auto-next-episode
: >"$T/play.log"
out=$(bash "$CTL" play 77); sleep 0.3
check "play answer" "$out" "play=77"
check "play uses -noautonext" "$(cat "$T/play.log")" "-i 77 -noautonext"
bash "$CTL" play "7 -k" >/dev/null 2>&1; check "play refuses junk" "$?" 2
: >"$T/play.log"
out=$(bash "$CTL" open 78); sleep 0.3
check "open answer" "$out" "open=78"
check "open plays the box's usual way" "$(cat "$T/play.log")" "-i 78"
# no library play while a stream recording runs (the player's "app -k" would close the recorded app)
: >"$T/play.log"; : >"$T/fm.log"; touch "$T/recording"
check "play refused while recording" "$(bash "$CTL" play 77)" "play=recording"
check "open refused while recording" "$(bash "$CTL" open 77)" "open=recording"
check "startover refused while recording" "$(bash "$CTL" startover 77)" "startover=recording"
sleep 0.3
check "nothing played, no bookmark touched" "$(cat "$T/play.log" "$T/fm.log")" ""
rm -f "$T/recording"

# ---- front: raises the home screen window
cat >"$T/bin/wmctrl" <<'EOF2'
#!/bin/bash
[ "$1" = -l ] && { cat "$FAKEDB/wmlist" 2>/dev/null; exit 0; }
[ "$1" = -lp ] && { cat "$FAKEDB/wmlistp" 2>/dev/null; exit 0; }
echo "$@" >>"$FAKEDB/wm.log"
EOF2
chmod +x "$T/bin/wmctrl"
# getactivewindow alone: the window's number ($T/activeid); with getwindowname: its name ($T/active)
cat >"$T/bin/xdotool" <<'EOF2'
#!/bin/bash
case "$*" in
  getactivewindow) cat "$FAKEDB/activeid" 2>/dev/null ;;
  "getactivewindow getwindowname") cat "$FAKEDB/active" 2>/dev/null ;;
  *) echo "$*" >>"$FAKEDB/xdo.log" ;;
esac
EOF2
chmod +x "$T/bin/xdotool"
out=$(bash "$CTL" front);            check "front answer" "$out" "front=ok"
check "front raises exactly Modulus" "$(cat "$T/wm.log")" "-F -a Modulus"
: >"$T/wm.log"
out=$(bash "$CTL" mythtv);           check "mythtv answer" "$out" "mythtv=ok"
check "mythtv raises MythTV" "$(cat "$T/wm.log")" "-F -a MythTV Frontend"

# ---- a library video in its own window (mythavtest, Mpv) is brought in front of the home screen
MAV=0x04200007
cat >"$T/ps" <<'EOF2'
 4242 /usr/bin/mythavtest --geometry 1920x1080+0+0 /home/mythtv/storage/Top/TV/Twin Peaks S01E01.mp4
 4300 /usr/bin/mpv --fs /opt/System/animations/please-wait.mp4
EOF2
printf '0x00c00003  0 4100 scooter Modulus\n%s  1 4242 scooter mythavtest\n0x04400002  1 4300 scooter please-wait.mp4 - mpv\n' "$MAV" >"$T/wmlistp"
echo Modulus >"$T/active"; echo 12582915 >"$T/activeid"
: >"$T/wm.log"
out=$(bash "$CTL" front);            check "front over a playing video: left alone" "$out" "front=player"
check "front over a playing video: nothing raised" "$(cat "$T/wm.log")" ""
CHEWBOX_PF_TRIES=4 CHEWBOX_PF_SECS=0.05 CHEWBOX_PF_MAX=2 bash "$CTL" player-front
check "player under the home screen: given the keyboard, at most PF_MAX times" "$(cat "$T/wm.log")" "-i -a $MAV
-i -a $MAV"
check "front log: what it saw" "$(grep -c "player-front: player $MAV; keyboard: 12582915 \"Modulus\"" "$T/state/front.log")" 1
check "front log: what it did" "$(grep -c "player-front: gave $MAV the keyboard (try [12], wmctrl rc 0)" "$T/state/front.log")" 2
check "front log: front asked over a video" "$(grep -c 'front: asked, a video plays: left it' "$T/state/front.log")" 1
for i in $(seq 1 450); do echo "old $i"; done >>"$T/state/front.log"
bash "$CTL" front >/dev/null
check "front log: kept short" "$(wc -l <"$T/state/front.log")" 300
: >"$T/wm.log"; echo "MythTV Frontend" >"$T/active"
CHEWBOX_PF_TRIES=1 CHEWBOX_PF_SECS=0.01 bash "$CTL" player-front
check "player under MythTV's menu: given the keyboard" "$(cat "$T/wm.log")" "-i -a $MAV"
: >"$T/wm.log"; echo "Possible issue detected with media" >"$T/active"
CHEWBOX_PF_TRIES=3 CHEWBOX_PF_SECS=0.05 bash "$CTL" player-front
check "a box dialog with the keyboard keeps it" "$(cat "$T/wm.log")" ""
: >"$T/wm.log"; echo mythavtest >"$T/active"; echo $((MAV)) >"$T/activeid"
s0=$(date +%s)
CHEWBOX_PF_TRIES=400 CHEWBOX_PF_SECS=0.05 CHEWBOX_PF_HOLD=3 bash "$CTL" player-front
s1=$(date +%s)
check "player already has the keyboard: left alone" "$(cat "$T/wm.log")" ""
[ $((s1 - s0)) -le 3 ]; check "player already has the keyboard: the watch ends ($((s1 - s0)) s)" "$?" 0
# a window that names no process is found by its title, as the box itself does
printf '0x00c00003  0 4100 scooter Modulus\n0x04200009  1 0 N/A mythavtest\n' >"$T/wmlistp"
: >"$T/wm.log"; echo Modulus >"$T/active"; echo 1 >"$T/activeid"
CHEWBOX_PF_TRIES=1 CHEWBOX_PF_SECS=0.01 bash "$CTL" player-front
check "player found by its title" "$(cat "$T/wm.log")" "-i -a 0x04200009"
# the box's animations play in Mpv too: not a player
cat >"$T/ps" <<'EOF2'
 4300 /usr/bin/mpv --fs /opt/System/animations/please-wait.mp4
EOF2
printf '0x00c00003  0 4100 scooter Modulus\n0x04400002  1 4300 scooter please-wait.mp4 - mpv\n' >"$T/wmlistp"
: >"$T/wm.log"
CHEWBOX_PF_TRIES=2 CHEWBOX_PF_SECS=0.01 bash "$CTL" player-front
check "an animation is not a player" "$(cat "$T/wm.log")" ""
out=$(bash "$CTL" front);            check "front with only an animation" "$out" "front=ok"
# a video in Mpv is one
cat >"$T/ps" <<'EOF2'
 4400 /usr/bin/mpv --fs --title=mpv /home/mythtv/storage/Stream Recordings/Show.mkv
EOF2
printf '0x00c00003  0 4100 scooter Modulus\n0x04600002  1 4400 scooter mpv\n' >"$T/wmlistp"
: >"$T/wm.log"
CHEWBOX_PF_TRIES=1 CHEWBOX_PF_SECS=0.01 bash "$CTL" player-front
check "a video in Mpv is brought in front" "$(cat "$T/wm.log")" "-i -a 0x04600002"
# the watch ends when the video does
cat >"$T/ps" <<'EOF2'
 4242 /usr/bin/mythavtest /x.mp4
EOF2
printf '%s  1 4242 scooter mythavtest\n' "$MAV" >"$T/wmlistp"
echo "Some dialog" >"$T/active"
s0=$(date +%s)
CHEWBOX_PF_TRIES=400 CHEWBOX_PF_SECS=0.05 bash "$CTL" player-front & pf=$!
sleep 0.4; rm -f "$T/ps" "$T/wmlistp"; wait $pf; s1=$(date +%s)
[ $((s1 - s0)) -le 3 ]; check "the watch ends with the video ($((s1 - s0)) s)" "$?" 0
# one watch at a time: a second play restarts the running one's count
cat >"$T/ps" <<'EOF2'
 4242 /usr/bin/mythavtest /x.mp4
EOF2
printf '%s  1 4242 scooter mythavtest\n' "$MAV" >"$T/wmlistp"
CHEWBOX_PF_TRIES=10 CHEWBOX_PF_SECS=0.05 bash "$CTL" player-front & pf=$!
sleep 0.1
s0=$(date +%s%N); bash "$CTL" player-front; s1=$(date +%s%N)
[ $(( (s1 - s0) / 1000000 )) -le 300 ]; check "a second watch leaves at once" "$?" 0
wait $pf
rm -f "$T/state/playerfront.again"
# open / play / startover start the watch
echo Modulus >"$T/active"; echo 1 >"$T/activeid"; : >"$T/wm.log"
out=$(CHEWBOX_PF_TRIES=6 CHEWBOX_PF_SECS=0.05 bash "$CTL" open 79); sleep 0.8
check "open answer (watch started)" "$out" "open=79"
check "open: the video's window brought in front" "$(sort -u "$T/wm.log")" "-i -a $MAV"
: >"$T/wm.log"
out=$(CHEWBOX_PF_TRIES=6 CHEWBOX_PF_SECS=0.05 bash "$CTL" play 79); sleep 0.8
check "play: the video's window brought in front" "$(sort -u "$T/wm.log")" "-i -a $MAV"
# the keep-alive loop: the home screen over a player's window gives it back, once per window
: >"$T/wm.log"
CHEWBOX_WATCH_SECS=0.1 timeout 1 bash "$CTL" watch
check "watch: the player brought back once" "$(grep -c -- "-i -a $MAV" "$T/wm.log")" 1
rm -f "$T/ps" "$T/wmlistp" "$T/active" "$T/activeid"; : >"$T/wm.log"

# ---- Mouse Mode glide: one xdotool moving the pointer in small steps, ended by "glide stop"
# (this fake xdotool keeps running, as the real one does through its steps)
cat >"$T/bin/xdotool" <<'EOF2'
#!/bin/bash
case "$*" in
  getactivewindow) cat "$FAKEDB/activeid" 2>/dev/null ;;
  "getactivewindow getwindowname") cat "$FAKEDB/active" 2>/dev/null ;;
  mousemove_relative*) echo "$*" >"$FAKEDB/glide.args"; for i in $(seq 1 300); do sleep 0.1; done ;;
  *) echo "$*" >>"$FAKEDB/xdo.log" ;;
esac
EOF2
chmod +x "$T/bin/xdotool"
gpid() { cat "$T/state/glide.pid" 2>/dev/null; }
# running, not just a finished process its parent has not collected yet (no init reaps here)
alive() { [ -r "/proc/$1/stat" ] && ! awk '{ exit ($3 == "Z") ? 0 : 1 }' "/proc/$1/stat" 2>/dev/null; }
s0=$(date +%s%N); out=$(bash "$CTL" glide right); s1=$(date +%s%N)
check "glide answer" "$out" "glide=right"
[ $(( (s1 - s0) / 1000000 )) -le 1000 ]; check "glide answers at once (the moving goes on in the background)" "$?" 0
sleep 0.3
p1=$(gpid); alive "$p1"; check "glide: xdotool running" "$?" 0
a=$(cat "$T/glide.args")
check "glide: 375 steps" "$(grep -o 'mousemove_relative' <<<"$a" | wc -l)" 375
check "glide: slow first (3 px, 16 ms)" "${a:0:38}" "mousemove_relative -- 3 0 sleep 0.016 "
check "glide: up to 22 px a step" "$(grep -o -- '-- [0-9-]* [0-9-]*' <<<"$a" | sort -u | tail -1)" "-- 9 0"
check "glide: fastest step" "$(grep -o -- '-- [0-9-]* 0' <<<"$a" | awk '{print $2}' | sort -n | tail -1)" 22
check "glide: speeds up in between (step 69 is 21 px)" "$(grep -o -- '-- [0-9-]* 0' <<<"$a" | sed -n 70p)" "-- 21 0"
out=$(bash "$CTL" glide up); sleep 0.3
check "glide up answer" "$out" "glide=up"
alive "$p1"; check "a new glide ends the one before" "$?" 1
check "glide up moves up" "$(grep -o -- '-- [0-9-]* [0-9-]*' "$T/glide.args" | sort -u | head -1 | awk '{print $2}')" 0
check "glide up: negative y" "$(grep -o -- '-- 0 -22' "$T/glide.args" | head -1)" "-- 0 -22"
p2=$(gpid)
out=$(bash "$CTL" glide stop); sleep 0.3
check "glide stop answer" "$out" "glide=stop"
alive "$p2"; check "glide stop ends it" "$?" 1
check "glide stop: no number left behind" "$(gpid)" ""
check "glide stop with nothing gliding" "$(bash "$CTL" glide stop)" "glide=stop"
# the saved number now belongs to another program: left alone
sleep 30 & other=$!
echo "$other" >"$T/state/glide.pid"
bash "$CTL" glide stop >/dev/null
alive "$other"; check "glide stop leaves another program alone" "$?" 0
kill "$other" 2>/dev/null; wait "$other" 2>/dev/null
out=$(bash "$CTL" glide sideways); rc=$?
check "glide refuses a bad direction" "$out/$rc" "glide=bad-direction/2"
check "glide with no direction" "$(bash "$CTL" glide)" "glide=bad-direction"
CHEWBOX_GLIDE_FRAMES=3 bash "$CTL" glide left >/dev/null; sleep 0.3
check "glide frames can be set" "$(cat "$T/glide.args")" "mousemove_relative -- -3 0 sleep 0.016 mousemove_relative -- -3 0 sleep 0.016 mousemove_relative -- -3 0 sleep 0.016"
bash "$CTL" glide stop >/dev/null
printf '#!/bin/bash\ncase "$*" in getactivewindow) cat "$FAKEDB/activeid" 2>/dev/null ;; "getactivewindow getwindowname") cat "$FAKEDB/active" 2>/dev/null ;; *) echo "$*" >>"$FAKEDB/xdo.log" ;; esac\n' >"$T/bin/xdotool"

# ---- stream recordings from the process list
cat >"$T/ps" <<'EOF2'
    5 /usr/bin/python3 /opt/System/bin/SimpleHTTPServerMMS.py
  312 timeout 60m /tmp/gsr-record.Netflix0 -w 0x00e00002 -c matroska -q very_high -k hevc -ac aac -f 30 -cursor no -cr full -v no -o /home/mythtv/storage/Stream Recordings/Sim Show/Season 01/Sim Show S01E02.mkv -a SRecordNetflix0.monitor
  311 /tmp/gsr-record.Netflix0 -w 0x00e00002 -c matroska -o /x.mkv -a SRecordNetflix0.monitor
   40 timeout 1.5m /tmp/gsr-record.Hulu1 -w 0x1 -o /home/mythtv/storage/Stream Recordings/Plain.mkv -a SRecordHulu1.monitor
    9 grep /tmp/gsr-record
EOF2
out=$(bash "$CTL" rec)
check "rec list" "$(kv "$out" recording)" "Netflix:0,Hulu:1"
check "rec details" "$(echo "$out" | grep '^rec=' | tr '\n' ';')" "rec=Netflix:0|312|60m|Sim Show S01E02;rec=Hulu:1|40|1.5m|Plain;"
out=$(bash "$CTL" status);           check "status names recordings" "$(kv "$out" recording)" "Netflix:0,Hulu:1"
: >"$T/ps"
out=$(bash "$CTL" status);           check "status: nothing recording" "$(echo "$out" | grep -c '^recording=$')" 1
# the investigation asks "rec" read-only: no settings folder is made
out=$(CHEWBOX_READONLY=1 CHEWBOX_STATE="$T/nostate" bash "$CTL" rec)
check "read-only rec makes nothing" "$(kv "$out" recording)|$([ -e "$T/nostate" ] && echo made)" "|"

# ---- an open app window, which the box's status line stops reporting once its music player has played
check "rec: no app open" "$(kv "$(bash "$CTL" rec)" appopen)" 0
touch "$T/playing"
check "rec: an app open" "$(kv "$(bash "$CTL" rec)" appopen)" 1
rm -f "$T/playing"

# ---- which window has the keyboard: a recording app is behind MythTV (seen on the box)
frontcase() { printf '%s\n' "$2" >"$T/active"; check "rec: front for '$2'" "$(kv "$(bash "$CTL" rec)" front)" "$1"; }
frontcase mythtv "MythTV Frontend"
frontcase app    "Netflix0 - Google Chrome"
frontcase app    "Netflix - Google Chrome"
frontcase app    "VoiceWebSearch0 - Google Chrome"
frontcase home   "Modulus"
frontcase player "mythavtest"
frontcase other  "Stream Recording"
rm -f "$T/active"
check "rec: front unknown when X gives no answer" "$(bash "$CTL" rec | grep -c '^front=$')" 1

# ---- the box's other player (Mpv): reported by "rec", ended by "stop"
check "rec: nothing in Mpv" "$(kv "$(bash "$CTL" rec)" altplay)" 0
cat >"$T/ps" <<'EOF2'
   30 /bin/bash /opt/System/bin/movie-play -i 77
   29 /bin/bash /usr/bin/Mpv /home/mythtv/storage/Stream Recordings/Show S01E02.mkv
   28 /usr/bin/mpv --fs /home/mythtv/storage/Stream Recordings/Show S01E02.mkv
EOF2
check "rec: library video in Mpv" "$(kv "$(bash "$CTL" rec)" altplay)" 1
: >"$T/play.log"; : >"$T/wm.log"
s0=$(date +%s%N); out=$(bash "$CTL" stop); s1=$(date +%s%N)
check "stop answers at once" "$(( (s1 - s0) / 1000000 < 800 ))" 1
sleep 1.6
check "stop ends it the box's way, then the home screen comes back" "$out|$(cat "$T/play.log")|$(cat "$T/wm.log")" "stop=alt|-k|-F -a Modulus"
# the home screen waits for the box's player (and its switch back to 1080p) to finish
: >"$T/wm.log"; touch "$T/mpbusy"
bash "$CTL" stop >/dev/null; sleep 1.6
check "home screen not raised while the box's player still exits" "$(cat "$T/wm.log")" ""
rm -f "$T/mpbusy"; sleep 2
check "home screen raised once it has" "$(cat "$T/wm.log")" "-F -a Modulus"
# ...and left alone when the box's player is still busy after the wait
: >"$T/wm.log"; touch "$T/mpbusy"
CHEWBOX_STOP_WAIT=2 bash "$CTL" stop >/dev/null; sleep 2.6
check "home screen left alone when the box's player never finished" "$(cat "$T/wm.log")" ""
rm -f "$T/mpbusy"
altcase() {   # label, then process lines
  local label=$1; shift
  printf '%s\n' "$@" >"$T/ps"
  check "not Mpv playback: $label" "$(kv "$(bash "$CTL" rec)" altplay)" 0
}
altcase "the box's animation"  "30 bash /opt/System/bin/movie-play -i 77" "28 /usr/bin/mpv --fs --loop /opt/System/animations/disc.mp4"
altcase "an Mpv encode"        "30 bash /opt/System/bin/movie-play -i 77" "28 /usr/bin/mpv /x.mkv --o=pipe0001.mkv --ovc=h264_qsv"
altcase "the main player plays" "30 bash /opt/System/bin/movie-play -i 77" "29 /usr/bin/mythavtest /x.mkv" "28 /usr/bin/mpv /tmp/speech.wav"
altcase "the sound before a spoken title" "30 bash /opt/System/bin/movie-play -i 77" "28 /usr/bin/mpv --really-quiet /opt/System/sounds/silence-prefix.wav"
altcase "Mpv without movie-play (a trailer)" "28 /usr/bin/mpv --fs https://example.invalid/trailer.mp4"
altcase "only movie-play -k"   "30 bash /opt/System/bin/movie-play -k" "28 /usr/bin/mpv /x.mkv"
: >"$T/play.log"
check "stop with nothing in Mpv" "$(bash "$CTL" stop)|$(sleep 0.2; cat "$T/play.log")" "stop=none|"
: >"$T/ps"

# ---- the /braun link: put back by boot and by the keep-alive loop
mkdir -p "$T/htsrv" "$T/ui"
export CHEWBOX_HTSRV="$T/htsrv" CHEWBOX_UI="$T/ui"
bash "$CTL" boot >/dev/null;         check "boot makes link" "$(readlink "$T/htsrv/braun")" "$T/ui"
rm -f "$T/htsrv/braun"
CHEWBOX_WATCH_SECS=0.2 timeout 3 bash "$CTL" watch & wpid=$!
sleep 0.5
check "watch makes link" "$(readlink "$T/htsrv/braun")" "$T/ui"
rm -f "$T/htsrv/braun"; sleep 0.6
check "watch puts link back" "$(readlink "$T/htsrv/braun")" "$T/ui"
s0=$(date +%s%N); timeout 2 bash "$CTL" watch; rc=$?; s1=$(date +%s%N)
check "second watch exits at once" "$rc:$(( (s1 - s0) / 1000000 < 1500 ))" "0:1"
kill $wpid 2>/dev/null; wait $wpid 2>/dev/null
# ...and puts the Home hook back after a box update, only when it was added before
cp "$HERE/fixtures/mainmenu-standin.sh" "$T/mm-stock.sh"
export CHEWBOX_BACKUP="$T/backup"
CHEWBOX_MAINMENU="$T/mm-stock.sh" CHEWBOX_WATCH_SECS=0.2 timeout 1 bash "$CTL" watch
check "watch leaves mainmenu alone without opt-in" "$(grep -c BRAUN-HOOK "$T/mm-stock.sh")" 0
echo on >"$T/state/homehook"
CHEWBOX_MAINMENU="$T/mm-stock.sh" CHEWBOX_WATCH_SECS=0.2 timeout 1 bash "$CTL" watch
check "watch re-adds the hook after an update" "$(grep -c 'BRAUN-HOOK v2 begin' "$T/mm-stock.sh")" 1
rm -f "$T/state/homehook"
# ...and the arrow-key highlight in apps, the same way
cp "$HERE/fixtures/modbrowser-standin.sh" "$T/mb-stock"
CHEWBOX_MODBROWSER="$T/mb-stock" CHEWBOX_WATCH_SECS=0.2 timeout 1 bash "$CTL" watch
check "watch leaves modbrowser alone without opt-in" "$(grep -c CHEWBOX-APPNAV "$T/mb-stock")" 0
echo on >"$T/state/appnav"
CHEWBOX_MODBROWSER="$T/mb-stock" CHEWBOX_WATCH_SECS=0.2 timeout 1 bash "$CTL" watch
check "watch re-adds the app flag after an update" "$(grep -c 'CHEWBOX-APPNAV v1' "$T/mb-stock")" 1
rm -f "$T/state/appnav"

# ---- a new MythTV window that covers the home screen (late at boot, MythTV restart)
printf '#!/bin/bash\ncat "$FAKEDB/pbstat"\n' >"$T/bin/playback-stat.sh"; chmod +x "$T/bin/playback-stat.sh"
echo "Playback is stopped" >"$T/pbstat"
printf '0x0a00001  0 box MythTV Frontend\n0x0c00002  0 box Modulus\n' >"$T/wmlist"
echo "MythTV Frontend" >"$T/active"; touch "$T/kiosk"; : >"$T/wm.log"
CHEWBOX_MFE_LAST= CHEWBOX_WATCH_SECS=0.1 timeout 0.5 bash "$CTL" watch
check "new MythTV window: home screen back once" "$(cat "$T/wm.log")" "-F -a Modulus"
: >"$T/wm.log"; touch "$T/playing"
CHEWBOX_MFE_LAST= CHEWBOX_WATCH_SECS=0.1 timeout 0.5 bash "$CTL" watch
check "not while something plays" "$(cat "$T/wm.log")" ""
rm -f "$T/playing"; echo "Video Playback is active (MFE)" >"$T/pbstat"
CHEWBOX_MFE_LAST= CHEWBOX_WATCH_SECS=0.1 timeout 0.5 bash "$CTL" watch
check "not while MythTV's own player plays" "$(cat "$T/wm.log")" ""
echo "Playback is stopped" >"$T/pbstat"
CHEWBOX_WATCH_SECS=0.1 timeout 0.5 bash "$CTL" watch
check "a MythTV window there before the loop is left alone" "$(cat "$T/wm.log")" ""
echo "Netflix0 - Google Chrome" >"$T/active"
CHEWBOX_MFE_LAST= CHEWBOX_WATCH_SECS=0.1 timeout 0.5 bash "$CTL" watch
check "not when MythTV is not the window in front" "$(cat "$T/wm.log")" ""
rm -f "$T/kiosk" "$T/wmlist" "$T/active"

# ---- the home screen closed by something: started again once nothing plays
printf '#!/bin/bash\necho launched >>"$FAKEDB/launch.log"\n' >"$T/launch"; chmod +x "$T/launch"
export CHEWBOX_LAUNCH="$T/launch"
echo "Playback is stopped" >"$T/pbstat"; : >"$T/launch.log"; rm -f "$T/kiosk"
CHEWBOX_WATCH_SECS=0.1 timeout 0.6 bash "$CTL" watch
check "kiosk never seen (boot): not started" "$(wc -l <"$T/launch.log")" 0
CHEWBOX_KIOSK_SEEN=1 CHEWBOX_WATCH_SECS=0.1 timeout 0.6 bash "$CTL" watch; sleep 0.2
check "kiosk gone, nothing plays: started once" "$(wc -l <"$T/launch.log")" 1
: >"$T/launch.log"; echo "Video Playback is active (MFE)" >"$T/pbstat"
CHEWBOX_KIOSK_SEEN=1 CHEWBOX_WATCH_SECS=0.1 timeout 0.6 bash "$CTL" watch; sleep 0.2
check "not while MythTV plays" "$(wc -l <"$T/launch.log")" 0
# MythTV running: only at its main menu (Home leaves it there), not in a screen being used
printf '#!/bin/bash\ncat "$FAKEDB/mfeloc"\n' >"$T/bin/MFElocation"; chmod +x "$T/bin/MFElocation"
touch "$T/mfe"; echo "Playback is stopped (MFE)" >"$T/pbstat"; echo playbackbox >"$T/mfeloc"
CHEWBOX_KIOSK_SEEN=1 CHEWBOX_WATCH_SECS=0.1 timeout 0.6 bash "$CTL" watch; sleep 0.2
check "not over a MythTV screen in use" "$(wc -l <"$T/launch.log")" 0
echo mainmenu >"$T/mfeloc"
CHEWBOX_KIOSK_SEEN=1 CHEWBOX_WATCH_SECS=0.1 timeout 0.6 bash "$CTL" watch; sleep 0.2
check "MythTV at its main menu: started" "$(wc -l <"$T/launch.log")" 1
: >"$T/launch.log"; rm -f "$T/mfe"
echo "Playback is stopped" >"$T/pbstat"; touch "$T/playing"
CHEWBOX_KIOSK_SEEN=1 CHEWBOX_WATCH_SECS=0.1 timeout 0.6 bash "$CTL" watch; sleep 0.2
check "not while an app is open" "$(wc -l <"$T/launch.log")" 0
rm -f "$T/playing"; touch "$T/state/kiosk-off"
CHEWBOX_KIOSK_SEEN=1 CHEWBOX_WATCH_SECS=0.1 timeout 0.6 bash "$CTL" watch; sleep 0.2
check "not when closed on purpose (kiosk-off)" "$(wc -l <"$T/launch.log")" 0
rm -f "$T/state/kiosk-off"; touch "$T/kiosk"
CHEWBOX_KIOSK_SEEN=1 CHEWBOX_WATCH_SECS=0.1 timeout 0.6 bash "$CTL" watch; sleep 0.2
check "running kiosk left alone" "$(wc -l <"$T/launch.log")" 0
rm -f "$T/kiosk"

# ---- a screen-mode lock left behind by a finished recording
export CHEWBOX_XLOCKDIR="$T/xl"; mkdir -p "$T/xl"
touch -d '-5 minutes' "$T/xl/.xrandrlock.0"; touch "$T/recording"
bash "$CTL" status >/dev/null;       check "lock kept while a recorder runs" "$(ls -A "$T/xl")" ".xrandrlock.0"
rm -f "$T/recording"; touch "$T/playing"
bash "$CTL" status >/dev/null;       check "old lock, recorder gone, its app still open: removed" "$(ls -A "$T/xl")" ""
rm -f "$T/playing"; touch "$T/xl/.xrandrlock.0"
bash "$CTL" status >/dev/null;       check "fresh lock kept" "$(ls -A "$T/xl")" ".xrandrlock.0"
touch -d '-5 minutes' "$T/xl/.xrandrlock.0"
CHEWBOX_READONLY=1 bash "$CTL" status >/dev/null
check "read-only status leaves it" "$(ls -A "$T/xl")" ".xrandrlock.0"
bash "$CTL" status >/dev/null;       check "old lock, nothing running: removed" "$(ls -A "$T/xl")" ""

# ---- home hook check
export CHEWBOX_MAINMENU="$T/mainmenu.sh"
out=$(bash "$CTL" status);           check "no mainmenu" "$(kv "$out" homehook)" n/a
echo 'chrome -k' >"$T/mainmenu.sh"
out=$(bash "$CTL" status);           check "stock mainmenu" "$(kv "$out" homehook)" no
echo '# braun hook' >>"$T/mainmenu.sh"
out=$(bash "$CTL" status);           check "hooked mainmenu" "$(kv "$out" homehook)" yes
export CHEWBOX_MODBROWSER="$T/modbrowser"
out=$(bash "$CTL" status);           check "no modbrowser" "$(kv "$out" appnav)" n/a
cp "$HERE/fixtures/modbrowser-standin.sh" "$T/modbrowser"
out=$(bash "$CTL" status);           check "stock modbrowser" "$(kv "$out" appnav)" no
bash "$HERE/../scripts/apply-appnav.sh" --quiet "$T/modbrowser"
out=$(bash "$CTL" status);           check "modbrowser with the flag" "$(kv "$out" appnav)" yes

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

# ---- the database: every question skips the wrapper's wait, and a hung database can't hang the helper
check "every SQL call uses -f" "$(cat "$T/nof.log" 2>/dev/null | head -3)" ""
cp "$T/db" "$T/db.keep"; touch "$T/dbhang"
s0=$(date +%s); out=$(CHEWBOX_DB_SECS=1 bash "$CTL" status); s1=$(date +%s)
check "status with a hung database: upscale" "$(kv "$out" upscale)" n/a
check "status with a hung database: still answers" "$(kv "$out" version)" "$(sed -n 's/^VERSION=//p' "$CTL")"
[ $((s1 - s0)) -le 12 ]; check "status with a hung database: within 12 s ($((s1 - s0)) s)" "$?" 0
s0=$(date +%s); out=$(CHEWBOX_DB_SECS=1 CHEWBOX_LIB_DB_SECS=1 bash "$CTL" library); s1=$(date +%s)
check "library with a hung database: empty list" "$out" '{"items":[],"full":true}'
[ $((s1 - s0)) -le 9 ]; check "library with a hung database: within the home screen's 12 s ($((s1 - s0)) s)" "$?" 0
rm -f "$T/dbhang"; cp "$T/db.keep" "$T/db"

# ---- health: load, waiting database calls, stuck connections, screen mode
printf '#!/bin/bash\nprintf "Screen 0: x\\nHDMI-1 connected\\n   1920x1080     60.00*+  50.00    24.00\\n"\n' >"$T/bin/xrandr"; chmod +x "$T/bin/xrandr"
out=$(bash "$CTL" health)
check "health load" "$(kv "$out" load | grep -c '^[0-9.]*$')" 1
check "health dbwaiting" "$(kv "$out" dbwaiting | grep -c '^[0-9]*$')" 1
check "health dbkilled" "$(kv "$out" dbkilled)" 0
check "health screen" "$(kv "$out" screen)" "1920x1080@60.00"
echo 2 >"$T/killed"
out=$(bash "$CTL" health);  check "health sees stuck connections" "$(kv "$out" dbkilled)" 2
rm -f "$T/killed"; touch "$T/dbhang"
out=$(bash "$CTL" health);  check "health with a hung database" "$(kv "$out" dbkilled)" "?"
rm -f "$T/dbhang"; rm -f "$T/bin/xrandr"
out=$(bash "$CTL" health);  check "health without X" "$(kv "$out" screen)" "?"

# ---- bad arguments are refused
bash "$CTL" upscale sideways >/dev/null 2>&1; check "bad arg exit" "$?" 2
bash "$CTL" "status; reboot" >/dev/null 2>&1; check "injection exit" "$?" 2

# ---- audioshare: the film player's HDMI device through PipeWire (~/.asoundrc)
mkdir -p "$T/home"
out=$(bash "$CTL" status);                 check "audioshare: no file" "$(kv "$out" audioshare)" no
out=$(bash "$CTL" audioshare on);          check "audioshare on" "$out" "audioshare=yes"
check "audioshare: our block" "$(grep -c 'CHEWBOX-AUDIOSHARE begin\|^pcm.!hdmi {\|type pipewire\|CHEWBOX-AUDIOSHARE end' "$T/home/.asoundrc")" 4
check "audioshare: both device names accepted" "$(grep -c '@args \[ CARD DEV AES0 AES1 AES2 AES3 \]' "$T/home/.asoundrc")" 1
check "audioshare: no backup of nothing" "$(ls "$T"/backup/asoundrc.* 2>/dev/null | wc -l)" 0
out=$(bash "$CTL" audioshare on);          check "audioshare on twice: one block" "$out:$(grep -c 'CHEWBOX-AUDIOSHARE begin' "$T/home/.asoundrc")" "audioshare=yes:1"
out=$(bash "$CTL" status);                 check "audioshare: status yes" "$(kv "$out" audioshare)" yes
out=$(bash "$CTL" audioshare off);         check "audioshare off" "$out" "audioshare=no"
check "audioshare off: file gone" "$([ -e "$T/home/.asoundrc" ] && echo there || echo gone)" gone
printf 'pcm.mine { type null }\n' >"$T/home/.asoundrc"
out=$(bash "$CTL" status);                 check "audioshare: someone else's file" "$(kv "$out" audioshare)" no
out=$(bash "$CTL" audioshare on);          check "audioshare on over it" "$out" "audioshare=yes"
check "audioshare: their content kept, ours after it" "$(sed -n 1p "$T/home/.asoundrc"):$(grep -c 'type pipewire' "$T/home/.asoundrc")" "pcm.mine { type null }:1"
check "audioshare: their file backed up first" "$(cat "$T"/backup/asoundrc.* 2>/dev/null)" "pcm.mine { type null }"
out=$(bash "$CTL" audioshare off);         check "audioshare off: theirs stays" "$out:$(cat "$T/home/.asoundrc")" "audioshare=no:pcm.mine { type null }"
out=$(bash "$CTL" audioshare sideways); rc=$?; check "audioshare: bad argument" "$rc:$out" "2:audioshare=bad-argument"
rm -f "$T/home/.asoundrc"

echo "chewbox-ctl: $pass passed, $fail failed"
[ "$fail" = 0 ]
