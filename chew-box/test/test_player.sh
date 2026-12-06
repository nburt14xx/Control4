#!/bin/bash
# Tests for the Chew Box player (chewbox-ctl.sh open / play / startover / stop / player)
# with the real mpv (no picture, no sound), the real ffprobe and python3, and fakes for
# the box: its database (Mysql), screen tool (xres, xrandr), window tools, movie-play.
# Run: bash chew-box/test/test_player.sh   (needs mpv, ffmpeg, ffprobe, python3; skips without)
set -u
HERE=$(cd "$(dirname "$0")" && pwd)
CTL="$HERE/../scripts/chewbox-ctl.sh"
for t in mpv ffmpeg ffprobe python3; do
  command -v "$t" >/dev/null 2>&1 || { echo "test_player: $t missing, skipped"; exit 0; }
done
REALMPV=$(command -v mpv)
T=$(mktemp -d)
cleanup() { pkill -f "$T/" >/dev/null 2>&1; rm -rf "$T"; }
[ -n "${KEEP:-}" ] || trap cleanup EXIT
fail=0; pass=0
check() { if [ "$2" = "$3" ]; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL $1: expected [$3] got [$2]"; fi; }
ok() { if eval "$2"; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL $1 ($2)"; fi; }
kv() { echo "$1" | sed -n "s/^$2=//p"; }

# ---- test videos: a film at 23.976, a 30 fps show (3 episodes + a second listing of
# episode 2), a TV recording interlaced at 29.97, a name with a quote, a disc image
S="$T/storage"
mkdir -p "$S/Top/Movies" "$S/Stream Recordings" "$S/Series/Show" "$S/Videos"
mk() {  # file seconds rate [extra ffmpeg output options]
  local f=$1 s=$2 r=$3; shift 3
  ffmpeg -loglevel error -y -f lavfi -i "testsrc2=size=160x90:rate=$r" -f lavfi -i "sine=frequency=440:sample_rate=48000" \
    -t "$s" -c:v libx264 -preset ultrafast -g 12 -c:a aac -shortest "$@" "$f"
}
mk "$S/Stream Recordings/Love Hard.mkv" 70 24000/1001
ln -s "../../Stream Recordings/Love Hard.mkv" "$S/Top/Movies/Love Hard.mkv"
mk "$S/Series/Show/s1e1.mp4" 4 30
mk "$S/Series/Show/s1e2.mp4" 50 30
mk "$S/Series/Show/s1e3.mp4" 4 30
mk "$S/Videos/Ocean's Eleven.mkv" 60 24
mk "$S/Videos/Elf.mkv" 20 24000/1001
mkdir -p "$S/Series/Show2"
mk "$S/Series/Show2/s1e1.mp4" 50 30
mk "$S/Series/Show2/s1e2.mp4" 50 30
mk "$S/Series/Show2/s1e3.mp4" 50 30
mk "$S/Videos/$(printf 'bad\xff.mkv')" 60 24
ffmpeg -loglevel error -y -f lavfi -i "testsrc2=size=320x240:rate=30000/1001" -t 6 -vf setfield=tff \
  -c:v mpeg2video -flags +ilme+ildct -top 1 -an "$S/Videos/news.ts"
head -c 4096 /dev/urandom >"$S/Videos/disc.iso"
printf 'videolink="https://example.invalid/v"\n' >"$S/Videos/link.mkv"
ln -s "../Series" "$S/Top/Series"; ln -s "../Videos" "$S/Top/Videos"

# ---- library rows: intid|filename|season|episode|bookmark data|title|hash
# Love Hard: a mark at frame 1440 of 23.976 -> continue from (1440-240)/23.976 = 50 s
cat >"$T/vm" <<'EOF'
10|Movies/Love Hard.mkv|0|0|1440@@@NULL@@@2@@@/myth/Love Hard.mkv@@@devhostname@@@x@@@23.976@@@/x@@@|Love Hard|h10
21|Series/Show/s1e1.mp4|1|1||Show|h21
22|Series/Show/s1e2.mp4|1|2|1290@@@NULL@@@2@@@x@@@devhostname@@@x@@@30@@@x@@@|Show|h22
24|By App/Netflix/Show/s1e2.mp4|1|2||Show|h24
23|Series/Show/s1e3.mp4|1|3||Show|h23
30|Videos/Ocean's Eleven.mkv|0|0||Ocean's Eleven|h30
40|Videos/news.ts|0|0||News|h40
50|Videos/disc.iso|0|0||Disc|h50
51|Videos/link.mkv|0|0||Link|h51
60|Videos/Elf.mkv|0|0||Elf|h60
70|Series/Show2/s1e1.mp4|1|1||Show2|h70
71|Series/Show2/s1e2.mp4|1|2||Show2|h71
72|Series/Show2/s1e3.mp4|1|3||Show2|h72
EOF
# a name that is not UTF-8 (the database's utf8 can't hold it)
printf '61|Videos/bad\xff.mkv|0|0||Bad|h61\n' >>"$T/vm"

mkdir -p "$T/bin"
cat >"$T/bin/Mysql" <<'EOF'
#!/bin/bash
while :; do case "$1" in -f|-N) shift ;; *) break ;; esac; done
q="$1"
echo "$q" >>"$FAKEDB/sql.log"
# the database not answering (dbdown: every question; dbwrite: what changes it)
[ -e "$FAKEDB/dbdown" ] && exit 1
# a slow database (dbslow): the queue question takes 2 s
case "$q" in *"videometadata cur"*) [ -e "$FAKEDB/dbslow" ] && sleep 2 ;; esac
# the recordings question slow (dvrslow): 3 s
case "$q" in *"left join recordedmarkup"*) [ -e "$FAKEDB/dvrslow" ] && sleep 3 ;; esac
# the recordings question alone not answering (dvrdown)
case "$q" in *"left join recordedmarkup"*) [ -e "$FAKEDB/dvrdown" ] && exit 1 ;; esac
# the item question slow (itemslow): 2 s
case "$q" in *"from videometadata vm where vm.intid="*) [ -e "$FAKEDB/itemslow" ] && sleep 2 ;; esac
case "$q" in insert*|delete*) [ -e "$FAKEDB/dbwrite" ] && exit 1 ;; esac
# writes that take 3 s (writeslow)
case "$q" in insert*|delete*) [ -e "$FAKEDB/writeslow" ] && sleep 3 ;; esac
# remember: what is saved or cleared is what the next question finds (vm's bookmark
# data, the recording's mark in dvr)
setbm() { awk -F'|' -v OFS='|' -v i="$1" -v d="$2" '$1 == i { $5 = d } { print }' "$FAKEDB/vm" >"$FAKEDB/vm.n" && mv "$FAKEDB/vm.n" "$FAKEDB/vm"; }
setdvr() { [ -e "$FAKEDB/dvr" ] && awk -v h="$1" -v m="$2" '$1 == h { $2 = m } { print }' "$FAKEDB/dvr" >"$FAKEDB/dvr.n" && mv "$FAKEDB/dvr.n" "$FAKEDB/dvr"; }
if [ -e "$FAKEDB/remember" ]; then
  case "$q" in
    *"insert into bookmarkdb"*)
      setbm "$(echo "$q" | sed -n 's/.*where intid=\([0-9]*\) and.*/\1/p')" "$(echo "$q" | sed -n "s/.*concat('\([0-9]*\)@@@'.*/\1/p")@@@NULL@@@2@@@x@@@devhostname@@@x@@@x@@@x@@@" ;;
    "delete from bookmarkdb where signature in"*)
      setbm "$(echo "$q" | sed -n 's/.*where intid=\([0-9]*\)).*/\1/p')" "" ;;
    *"into recordedmarkup"*)
      setdvr "$(echo "$q" | sed -n "s/.*basename=x'\([0-9a-f]*\)'.*/\1/p" | tr a-f A-F)" "$(echo "$q" | sed -n 's/.*select chanid,starttime,\([0-9]*\),2,NULL.*/\1/p')" ;;
    "delete from recordedmarkup where type='2' and (chanid,starttime) in (select chanid,starttime from recorded where basename="*)
      setdvr "$(echo "$q" | sed -n "s/.*basename=x'\([0-9a-f]*\)'.*/\1/p" | tr a-f A-F)" 0 ;;
  esac
fi
row() { awk -F'|' -v OFS='\037' -v i="$1" '$1 == i { print $1, $2, $3, $4, $5 }' "$FAKEDB/vm"; }
case "$q" in
  "select ifnull((select substring_index(b.data,'@@@',1)"*)
    id=$(echo "$q" | sed -n 's/.*vm\.intid=\([0-9]*\).*/\1/p')
    awk -F'|' -v i="$id" '$1 == i { d = $5; sub(/@@@.*/, "", d); print d }' "$FAKEDB/vm" ;;
  *"from videometadata vm where vm.intid in ("*)
    for i in $(echo "$q" | sed -n 's/.*vm\.intid in (\([0-9,]*\)).*/\1/p' | tr ',' ' '); do
      awk -F'|' -v OFS='\037' -v i="$i" '$1 == i { print $1, $5 }' "$FAKEDB/vm"
    done ;;
  *"from videometadata vm, videometadata cur where cur.intid="*)
    id=$(echo "$q" | sed -n 's/.*cur\.intid=\([0-9]*\).*/\1/p')
    awk -F'|' -v OFS='\037' -v i="$id" '
      NR == FNR { if ($1 == i) { t = $6; s = $3; e = $4 } ; next }
      $1 != i && $6 == t && (s > 0 || e > 0) && ($3 > s || ($3 == s && $4 > e)) { print $3 * 1000 + $4, $1, $1, $2, $3, $4, $5 }' \
      "$FAKEDB/vm" "$FAKEDB/vm" | sort -n -k1,1 -k2,2 -t $'\037' | cut -d $'\037' -f3- ;;
  *"from videometadata vm where vm.intid="*)
    row "$(echo "$q" | sed -n 's/.*vm\.intid=\([0-9]*\).*/\1/p')" ;;
  "select hex("*) cat "$FAKEDB/prevhex" 2>/dev/null ;;
  *"insert into bookmarkdb"*) echo "$q" >>"$FAKEDB/bmsave.log" ;;
  *"left join recordedmarkup"*) cat "$FAKEDB/dvr" 2>/dev/null ;;
  *"into recordedmarkup"*) echo "$q" >>"$FAKEDB/dvrsave.log" ;;
  "select ifnull(filename,'') from videometadata where intid="*)
    id=${q##*intid=}; awk -F'|' -v i="$id" '$1 == i { print $2 }' "$FAKEDB/vm" ;;
esac
exit 0
EOF
printf '#!/bin/bash\necho "$*" >>"$FAKEDB/forget.log"\n' >"$T/bin/bookmark-manage.sh"
cat >"$T/bin/movie-play" <<'EOF'
#!/bin/bash
echo "$*" >>"$FAKEDB/movieplay.log"
case "$1" in
  -k) rm -f "$FAKEDB/mpbusy"; [ -e "$FAKEDB/mpexit" ] && { (sleep 1; xres -lock -d 0 hd 60) >/dev/null 2>&1 & }
      # (mpslow: its save still running for 6 s after it ends, as "movie-play-save")
      [ -e "$FAKEDB/mpslow" ] && { ( exec -a "$FAKEDB/bin/movie-play-save" sleep 6 ) >/dev/null 2>&1 & }
      # (mpsave: "id|data", the place it saves as it stops)
      if [ -e "$FAKEDB/mpsave" ]; then
        IFS='|' read -r i d <"$FAKEDB/mpsave"
        awk -F'|' -v OFS='|' -v i="$i" -v d="$d" '$1 == i { $5 = d } { print }' "$FAKEDB/vm" >"$FAKEDB/vm.n" && mv "$FAKEDB/vm.n" "$FAKEDB/vm"
      fi ;;
  -i) [ -e "$FAKEDB/mplinger" ] && { sleep 20 & } ;;
esac
exit 0
EOF
printf '#!/bin/bash\necho "$*" >>"$FAKEDB/app.log"\n' >"$T/bin/app"
printf '#!/bin/bash\necho "$*" >>"$FAKEDB/modrc.log"\n' >"$T/bin/modrc"
printf '#!/bin/bash\ncat "$FAKEDB/pbstat" 2>/dev/null || echo "Playback is stopped"\n' >"$T/bin/playback-stat.sh"
printf '#!/bin/bash\necho "Default Sink: alsa_output.pci-0000_00_1f.3.hdmi-stereo"\n' >"$T/bin/pactl"
# the screen: xres sets it (and says what it was asked), xrandr reports it
cat >"$T/bin/xres" <<'EOF'
#!/bin/bash
echo "$*" >>"$FAKEDB/xres.log"
[ -n "${XRES_SLEEP:-}" ] && sleep "$XRES_SLEEP"
case "$*" in
  "-nowallp hd "*) r=${@: -1}; case "$r" in 23.98|59.94) ;; *) r="$r.00" ;; esac; echo "$r" >"$FAKEDB/rate" ;;
  "-nowallp") echo "60.00" >"$FAKEDB/rate" ;;
  "-lock -d 0 hd 60") sleep 0.5; echo "60.00" >"$FAKEDB/rate" ;;
esac
EOF
printf '#!/bin/bash\necho "Screen 0: current 1920 x 1080"\necho "HDMI-1 connected primary 1920x1080+0+0"\necho "   1920x1080     $(cat "$FAKEDB/rate")*+"\n' >"$T/bin/xrandr"
printf '#!/bin/bash\necho "$*" >>"$FAKEDB/wm.log"\n' >"$T/bin/wmctrl"
printf '#!/bin/bash\ncase "$*" in *getwindowname*) cat "$FAKEDB/winname" 2>/dev/null || echo Modulus ;; *getactivewindow*) echo 12582915 ;; esac\n' >"$T/bin/xdotool"
printf '#!/bin/bash\necho "$* (screen $(cat "$FAKEDB/rate"))" >>"$FAKEDB/modmsg.log"\n' >"$T/bin/modmsg"
# pgrep: the recorder, an open app and movie-play from flag files; the rest is real
cat >"$T/bin/pgrep" <<'EOF'
#!/bin/bash
case "$*" in
  *gsr-record*) [ -e "$FAKEDB/recording" ] ;;
  *chrome*) [ -e "$FAKEDB/appopen" ] ;;
  "-f /movie-play") [ -e "$FAKEDB/mpbusy" ] ;;
  *) exec /usr/bin/pgrep "$@" ;;
esac
EOF
# mpv: the real one, no picture or sound; what it was given goes to a log
cat >"$T/bin/mpv" <<EOF
#!/bin/bash
printf '%s\n' "\$*" >>"\$FAKEDB/mpvargs.log"
[ -e "\$FAKEDB/mpvfail" ] && exit 2
exec "$REALMPV" "\$@" --vo=null --ao=null
EOF
chmod +x "$T/bin/"*
echo "60.00" >"$T/rate"

export PATH="$T/bin:$PATH" FAKEDB="$T" CHEWBOX_STATE="$T/state" CHEWBOX_STORAGE="$S" CHEWBOX_MPV="$T/bin/mpv" \
       CHEWBOX_PLAYER_MIN_BYTES=1000 CHEWBOX_PF_TRIES=4 CHEWBOX_PF_SECS=0.05 CHEWBOX_THUMBS="$T/thumbs" \
       CHEWBOX_ARTDIR="$T/art" CHEWBOX_HTSRV="$T/htsrv" CHEWBOX_UI="$T/ui" CHEWBOX_MAINMENU="$T/mainmenu.sh" \
       CHEWBOX_MODBROWSER="$T/modbrowser" CHEWBOX_ASOUNDRC="$T/home/.asoundrc" CHEWBOX_BACKUP="$T/backup"
P="$T/state/player"
run_pid() { cat "$P/run.pid" 2>/dev/null; }
playing() { bash "$CTL" rec | sed -n 's/^altplay=//p'; }
# wait until <cond> holds (max <s> seconds)
waitfor() { local s=$1 i=0; shift; while ! eval "$*"; do sleep 0.2; i=$((i + 1)); [ "$i" -ge $((s * 5)) ] && return 1; done; return 0; }
mpv_up() { [ -S "$P/ipc.sock" ] && [ -s "$P/pos" ]; }
run_done() { [ -z "$(run_pid)" ] || ! kill -0 "$(run_pid)" 2>/dev/null; }
reset_logs() { rm -f "$T/sql.log" "$T/bmsave.log" "$T/forget.log" "$T/movieplay.log" "$T/xres.log" "$T/wm.log" "$T/mpvargs.log" "$T/app.log" "$T/modrc.log" "$T/dvrsave.log" "$T/modmsg.log"; }
posof() { awk -v i="$1" '$1 == i { print int($2) }' "$P/pos" 2>/dev/null; }
mpvq() {  # a command to the running mpv, its "data" answer
  python3 - "$P/ipc.sock" "$1" <<'PY'
import json, socket, sys
s = socket.socket(socket.AF_UNIX); s.settimeout(3); s.connect(sys.argv[1])
s.sendall(sys.argv[2].encode() + b"\n"); buf = b""
while b"\n" not in buf: buf += s.recv(4096)
for line in buf.split(b"\n"):
    if line.strip():
        m = json.loads(line)
        if "error" in m: print(json.dumps(m.get("data"))); break
PY
}

# ---- status
out=$(bash "$CTL" status)
check "status: player on by default" "$(kv "$out" cbplayer)" on
check "status: version" "$(kv "$out" version)" 1.5.0
check "player status" "$(bash "$CTL" player status)" "cbplayer=on"

# ---- a film: continues from its mark, at its own rate; Stop saves where it was
reset_logs
out=$(bash "$CTL" open 10)
check "open answers at once" "$out" "open=10"
waitfor 20 mpv_up; ok "film: mpv started and reports" "mpv_up"
check "film: playing (rec altplay)" "$(playing)" 1
check "film: screen set to its rate" "$(head -1 "$T/xres.log")" "-nowallp hd 23.98"
ok "film: continued from 50 s" "grep -q -- '--start=50 $S/Stream Recordings/Love Hard.mkv' '$T/mpvargs.log'"
ok "film: given through its link, as the real file" "grep -q 'Stream Recordings/Love Hard.mkv' '$P/list'"
ok "film: sound through PipeWire (pulse, then ALSA), stereo" "grep -q -- '--ao=pulse,alsa .*--audio-channels=stereo' '$T/mpvargs.log'"
ok "film: our keys only" "grep -q -- '--input-default-bindings=no' '$T/mpvargs.log' && grep -q '^ESC  *quit' '$P/conf/input.conf'"
ok "film: not de-interlaced" "! grep -q deinterlace '$T/mpvargs.log'"
check "film: a key reaches it (Select pauses)" "$(mpvq '{"command":["keypress","ENTER"]}' >/dev/null; sleep 0.3; mpvq '{"command":["get_property","pause"]}')" true
mpvq '{"command":["set_property","pause",false]}' >/dev/null
check "film: stop answer" "$(bash "$CTL" stop)" "stop=chewbox"
waitfor 15 run_done; ok "film: the run ended" "run_done"
check "film: no longer playing" "$(playing)" 0
bm=$(cat "$T/bmsave.log" 2>/dev/null)
mark=$(echo "$bm" | sed -n "s/.*concat('\([0-9]*\)@@@'.*/\1/p")
ok "film: position saved near 50-55 s ($mark frames)" "[ -n '$mark' ] && [ '$mark' -ge 1190 ] && [ '$mark' -le 1340 ]"
ok "film: saved at its own rate" "echo \"\$bm\" | grep -q '@@@devhostname@@@[0-9A-Za-z: ]*@@@23.976@@@'"
ok "film: saved for its item, host devhostname" "echo \"\$bm\" | grep -q \"from videometadata where intid=10 and\" && echo \"\$bm\" | grep -q \"hostname='devhostname' and signature=(select hash from videometadata where intid=10)\""
check "film: screen back to the box's setting" "$(tail -1 "$T/xres.log")" "-nowallp"
ok "film: home screen back in front" "grep -q -- '-F -a Modulus' '$T/wm.log'"
check "film: no mark cleared" "$(cat "$T/forget.log" 2>/dev/null)" ""
ok "film: a new record names the file as MythTV does, the path last" "grep -q \"concat('NULL@@@2@@@', ifnull(filename,''))\" '$T/bmsave.log'"
check "film: not a TV recording: no recording mark" "$(cat "$T/dvrsave.log" 2>/dev/null)" ""
check "film: no box player" "$(cat "$T/movieplay.log" 2>/dev/null)" ""
ok "film: run log" "grep -q '10: stopped at 5[0-9] of 69 s: position saved' '$T/state/player.log'"

# ---- the box's earlier record keeps MythTV's own fields (2-4)
reset_logs
printf '%s' "NULL@@@2@@@/myth/x.mkv" | od -An -v -tx1 | tr -d ' \n' >"$T/prevhex"
bash "$CTL" open 10 >/dev/null; waitfor 20 mpv_up
bash "$CTL" stop >/dev/null; waitfor 15 run_done
ok "kept fields: the earlier record's middle reused" "grep -q \"convert(x'$(cat "$T/prevhex")' using utf8)\" '$T/bmsave.log'"
rm -f "$T/prevhex"

# ---- a show: the following episodes queued (each once); one watched to its end is
# cleared, the next continues from its mark; Home (the box kills mpv) still saves
reset_logs
out=$(bash "$CTL" open 21)
check "show: open answer" "$out" "open=21"
waitfor 20 mpv_up
check "show: queue: episodes 1, 2, 3 (By App copy left out)" "$(cut -f2 "$P/list" | tr '\n' ' ')" "21 22 23 "
check "show: 30 fps on the 60 Hz screen: left as it is" "$(cat "$T/xres.log" 2>/dev/null)" ""
ok "show: log says so" "grep -q '21: 30.000 fps: screen left at 1920x1080 60.00' '$T/state/player.log'"
ok "show: episode 2 continues from 35 s" "grep -q -- '--{ --start=35 $S/Series/Show/s1e2.mp4 --}' '$T/mpvargs.log'"
waitfor 20 '[ "$(posof 1)" -ge 37 ] 2>/dev/null'; ok "show: on to episode 2, past 37 s" '[ "$(posof 1)" -ge 37 ]'
pkill -TERM -f "^/usr/bin/mpv .*$P/ipc.sock" 2>/dev/null || kill -TERM "$(cat "$P/mpv.pid")"
waitfor 15 run_done; ok "show: the run ended after Home's kill" "run_done"
ok "show: episode 1 cleared (watched)" "grep -q \"delete from bookmarkdb where signature in (select hash from videometadata where intid=21)\" '$T/sql.log'"
ok "show: episode 2 saved at 37 s or later" "m=\$(sed -n \"s/.*concat('\\([0-9]*\\)@@@'.*/\\1/p\" '$T/bmsave.log'); [ \"\$m\" -ge 1110 ] && grep -q 'intid=22 and' '$T/bmsave.log'"
check "show: episode 3 untouched" "$(grep -c 'intid=23' "$T/bmsave.log")" 0
ok "show: and MythTV's own mark of its file" "grep -q \"delete from filemarkup where type='2' and filename in (select filename from videometadata where intid=21)\" '$T/sql.log'"
check "show: not with the box's clear" "$(cat "$T/forget.log" 2>/dev/null)" ""
ok "show: log" "grep -q '21: watched to the end' '$T/state/player.log' && grep -q '22: stopped at' '$T/state/player.log'"
check "show: screen not touched after" "$(cat "$T/xres.log" 2>/dev/null)" ""

# ---- play: one item alone, no queue; startover: from the start, mark cleared first
reset_logs
bash "$CTL" play 21 >/dev/null; waitfor 20 mpv_up
check "play: no queue" "$(wc -l <"$P/list")" 1
waitfor 15 run_done
ok "play: one episode to its end, then done" "grep -q 'intid=21)' '$T/sql.log' && grep -q '21: watched to the end' '$T/state/player.log'"
reset_logs
out=$(bash "$CTL" startover 22)
check "startover answer" "$out" "startover=22"
waitfor 10 "grep -q 'from videometadata vm where vm.intid=22' '$T/sql.log'"
ok "startover: mark cleared before playing" "[ \"\$(grep -n 'delete from bookmarkdb where signature in (select hash from videometadata where intid=22)' '$T/sql.log' | head -1 | cut -d: -f1)\" -lt \"\$(grep -n 'from videometadata vm where vm.intid=22' '$T/sql.log' | head -1 | cut -d: -f1)\" ]"
waitfor 20 mpv_up
ok "startover: from the start" "! grep -q -- '--start=' '$T/mpvargs.log'"
check "startover: queue continues with episode 3" "$(cut -f2 "$P/list" | tr '\n' ' ')" "22 23 "
bash "$CTL" stop >/dev/null; waitfor 15 run_done

# ---- a TV recording interlaced at 29.97: de-interlaced, screen at 59.94
reset_logs
bash "$CTL" open 40 >/dev/null; waitfor 20 mpv_up
ok "interlaced: de-interlaced" "grep -q -- '--deinterlace=yes' '$T/mpvargs.log'"
check "interlaced: 59.94 Hz" "$(head -1 "$T/xres.log")" "-nowallp hd 59.94"
bash "$CTL" stop >/dev/null; waitfor 15 run_done

# ---- a quote in the file name reaches SQL only as hex
reset_logs
bash "$CTL" open 30 >/dev/null; waitfor 20 mpv_up
mpvq '{"command":["seek",33,"absolute"]}' >/dev/null; sleep 2.5
bash "$CTL" stop >/dev/null; waitfor 15 run_done
ok "quote: saved" "[ -s '$T/bmsave.log' ]"
ok "quote: no quote of the name in the SQL" "! grep -q \"Ocean's\" '$T/bmsave.log'"
ok "quote: the name as hex" "grep -q \"$(printf '%s' "$S/Videos/Ocean's Eleven.mkv" | od -An -v -tx1 | tr -d ' \n')\" '$T/bmsave.log'"
check "quote: 24 fps on a 24 Hz screen" "$(head -1 "$T/xres.log")" "-nowallp hd 24"

# ---- a new play while one plays: the first is saved, the screen goes straight to the
# second's rate, the home screen comes back once, at the very end
reset_logs
bash "$CTL" open 10 >/dev/null; waitfor 20 mpv_up
first=$(run_pid)
bash "$CTL" open 30 >/dev/null
waitfor 25 '[ "$(run_pid)" != "$first" ] && grep -q Ocean "$P/list" 2>/dev/null && mpv_up'
ok "hand-over: the second plays" "grep -q 'Ocean' '$P/list'"
ok "hand-over: the first saved" "grep -q 'intid=10 and' '$T/bmsave.log'"
check "hand-over: screen not put back in between" "$(tr '\n' '|' <"$T/xres.log")" "-nowallp hd 23.98|-nowallp hd 24|"
check "hand-over: home screen not brought in between" "$(grep -c -- '-F -a Modulus' "$T/wm.log")" 0
bash "$CTL" stop >/dev/null; waitfor 15 run_done
check "hand-over: then back, once" "$(grep -c -- '-F -a Modulus' "$T/wm.log")|$(tail -1 "$T/xres.log")" "1|-nowallp"

# ---- Stop while it is still getting ready (the screen change is slow): nothing starts
reset_logs
XRES_SLEEP=2 bash "$CTL" open 10 >/dev/null
waitfor 10 '[ -s "$T/xres.log" ]'
check "early stop: answer" "$(bash "$CTL" stop)" "stop=chewbox"
waitfor 15 run_done
check "early stop: mpv never started" "$(cat "$T/mpvargs.log" 2>/dev/null)" ""
ok "early stop: screen put back, home screen in front" "[ \"\$(tail -1 '$T/xres.log')\" = -nowallp ] && grep -q -- '-F -a Modulus' '$T/wm.log'"

# ---- what mpv isn't given goes to the box's player
reset_logs
check "disc image: answer" "$(bash "$CTL" open 50)" "open=50"
waitfor 10 '[ -s "$T/movieplay.log" ]'
check "disc image: the box's player" "$(cat "$T/movieplay.log")" "-i 50"
waitfor 10 run_done
check "disc image: no mpv, no screen change" "$(cat "$T/mpvargs.log" "$T/xres.log" 2>/dev/null)" ""
reset_logs
bash "$CTL" play 51 >/dev/null; waitfor 10 '[ -s "$T/movieplay.log" ]'
check "link file: the box's player, alone" "$(cat "$T/movieplay.log")" "-i 51 -noautonext"
waitfor 10 run_done

# ---- anything else playing is stopped first: the box's player, an open app, MythTV
reset_logs
touch "$T/mpbusy" "$T/appopen"; echo "Video Playback is active (MFE)" >"$T/pbstat"
bash "$CTL" open 10 >/dev/null; waitfor 20 mpv_up
check "clear way: box's player stopped" "$(cat "$T/movieplay.log")" "-k"
check "clear way: app closed" "$(cat "$T/app.log")" "-k"
check "clear way: MythTV stopped" "$(cat "$T/modrc.log")" "mfe:play stop"
rm -f "$T/mpbusy" "$T/appopen" "$T/pbstat"
bash "$CTL" stop >/dev/null; waitfor 15 run_done

# ---- refused while a stream recording runs; player off: the box's player
touch "$T/recording"
check "recording: open refused" "$(bash "$CTL" open 10)" "open=recording"
rm -f "$T/recording"
reset_logs
check "player off" "$(bash "$CTL" player off)" "cbplayer=off"
check "player off: answer" "$(bash "$CTL" open 10)" "open=10"
sleep 0.3
check "player off: the box's player" "$(cat "$T/movieplay.log")" "-i 10"
check "player off: no run" "$(run_pid)" ""
check "player toggle" "$(bash "$CTL" player toggle)" "cbplayer=on"
check "player bad argument" "$(bash "$CTL" player maybe; echo "rc=$?")" "player=bad-argument
rc=2"
out=$(bash "$CTL" player check)
check "check: mpv found" "$(kv "$out" mpv | grep -c '^[0-9]')" 1
check "check: sound" "$(kv "$out" sound)" "alsa_output.pci-0000_00_1f.3.hdmi-stereo"
check "check: not playing" "$(kv "$out" playing)" no
CHEWBOX_MPV="$T/none" bash "$CTL" status | grep -q '^cbplayer=n/a$'; check "no mpv: n/a" "$?" 0

# ---- positions left by a run that died with the box: saved at boot
reset_logs
mkdir -p "$P"
printf '0\t10\t0\t23.976\t-\t1440/-\t%s\n' "$S/Stream Recordings/Love Hard.mkv" >"$P/list"
printf '0 40.000 70.000 -\n' >"$P/pos"
bash "$CTL" boot >/dev/null 2>&1
ok "recover: saved at boot" "grep -q \"concat('959@@@'\" '$T/bmsave.log'"
ok "recover: files gone" "[ ! -e '$P/pos' ]"

# ---- a hand-over at the same rate: the second changes nothing itself, and the screen
# still goes back at the end
reset_logs
bash "$CTL" open 10 >/dev/null; waitfor 20 mpv_up
first=$(run_pid)
bash "$CTL" open 60 >/dev/null
waitfor 25 '[ "$(run_pid)" != "$first" ] && grep -q Elf "$P/list" 2>/dev/null && mpv_up'
ok "same rate: the second plays" "grep -q Elf '$P/list'"
ok "same rate: screen left as it is" "grep -q '60: 23.976 fps: screen left at 1920x1080 23.98' '$T/state/player.log'"
bash "$CTL" stop >/dev/null; waitfor 15 run_done
check "same rate: put back at the end" "$(tr '\n' '|' <"$T/xres.log")" "-nowallp hd 23.98|-nowallp|"
check "same rate: screen at 60 again" "$(cat "$T/rate")" "60.00"

# ---- the box's player, stopped first, puts the screen back a moment later on its way
# out: the run waits for that, then sets the film's rate
reset_logs
touch "$T/mpbusy" "$T/mpexit"
bash "$CTL" open 10 >/dev/null; waitfor 25 mpv_up
check "settle: the box's reset first, then ours" "$(tr '\n' '|' <"$T/xres.log")" "-lock -d 0 hd 60|-nowallp hd 23.98|"
check "settle: the film's rate stays" "$(cat "$T/rate")" "23.98"
rm -f "$T/mpexit" "$T/mpbusy"
bash "$CTL" stop >/dev/null; waitfor 15 run_done

# ---- the box's player given a disc image keeps running (and its helpers): the next
# play is not held up by it
reset_logs; : >"$T/state/player.log"
touch "$T/mplinger"
bash "$CTL" open 50 >/dev/null; waitfor 10 '[ -s "$T/movieplay.log" ]'; waitfor 10 run_done
bash "$CTL" open 10 >/dev/null; waitfor 10 mpv_up
ok "linger: the next play starts at once" "mpv_up"
ok "linger: no waiting for the last one" "! grep -q 'the last player has not ended' '$T/state/player.log'"
rm -f "$T/mplinger"
bash "$CTL" stop >/dev/null; waitfor 15 run_done

# ---- a run waiting for the last one that is replaced meanwhile leaves at once, and
# never ends the newer play's mpv
reset_logs; : >"$T/state/player.log"
flock "$P/run.lock" sleep 4 & holder=$!
sleep 0.3
bash "$CTL" open 10 >/dev/null
sleep 1.5
bash "$CTL" open 30 >/dev/null
waitfor 15 mpv_up
ok "stale: the replaced run left" "grep -q '10: replaced or stopped while waiting' '$T/state/player.log'"
ok "stale: the newer one plays" "grep -q Ocean '$P/list'"
sleep 2
ok "stale: and keeps playing" "mpv_up && kill -0 \"\$(cat '$P/mpv.pid')\""
bash "$CTL" stop >/dev/null; waitfor 15 run_done
wait "$holder" 2>/dev/null

# ---- one whose mpv hangs (and keeps the lock) is ended after 10 s
reset_logs; : >"$T/state/player.log"
mkdir -p "$T/hang"; cp "$(command -v sleep)" "$T/hang/mpv"
flock "$P/run.lock" "$T/hang/mpv" 60 & holder=$!
sleep 0.5; pgrep -P "$holder" >"$P/mpv.pid"
bash "$CTL" open 10 >/dev/null
waitfor 25 mpv_up
ok "hung: ended, then the play started" "grep -q '10: the last player has not ended: stopping it' '$T/state/player.log' && mpv_up"
bash "$CTL" stop >/dev/null; waitfor 15 run_done
wait "$holder" 2>/dev/null

# ---- an mpv that fails at once: its watcher ends with the run, nothing is left behind
reset_logs; touch "$T/mpvfail"
bash "$CTL" open 10 >/dev/null; waitfor 15 run_done; sleep 0.5
check "failed mpv: no watcher left" "$(pgrep -fc "python3 - $P/ipc.sock")" 0
ok "failed mpv: screen put back" "[ \"\$(tail -1 '$T/xres.log')\" = -nowallp ]"
ok "failed mpv: the TV says so, the box's way" "grep -q -- '-subsys Chew Box player -head Could not play this video -to 8' '$T/modmsg.log'"
ok "failed mpv: told once the screen is back at 60 Hz" "grep -q 'Could not play this video .*(screen 60.00)' '$T/modmsg.log'"
rm -f "$T/mpvfail"

# ---- a show that is also a MythTV TV recording: starts from the recording's own mark
# (600 frames at 30 fps: 20 s, no step back), and its place is saved there too
reset_logs
hx=$(printf '%s' s1e2.mp4 | od -An -v -tx1 | tr -d ' \n')
echo "$(echo "$hx" | tr a-f A-F) 600" >"$T/dvr"
bash "$CTL" play 22 >/dev/null; waitfor 20 mpv_up
ok "recording: from its own mark (20 s)" "grep -q -- '--start=20 $S/Series/Show/s1e2.mp4' '$T/mpvargs.log'"
check "recording: marked in the list" "$(cut -f5 "$P/list")" "y"
mpvq '{"command":["seek",31,"absolute"]}' >/dev/null; sleep 2
bash "$CTL" stop >/dev/null; waitfor 15 run_done
ok "recording: saved in the box's bookmarks" "grep -q 'intid=22 and' '$T/bmsave.log'"
ok "recording: and as the recording's own mark, found by its file" "grep -Eq \"select chanid,starttime,9[0-9][0-9],2,NULL from recorded where basename=x'$hx'\" '$T/dvrsave.log'"
# the recordings question gets no answer: not known ("?"), so the save asks by the file
reset_logs; touch "$T/dvrdown"
bash "$CTL" play 22 >/dev/null; waitfor 20 mpv_up
check "recording not known: so marked in the list" "$(cut -f5 "$P/list")" "?"
mpvq '{"command":["seek",31,"absolute"]}' >/dev/null; sleep 2
bash "$CTL" stop >/dev/null; waitfor 15 run_done
rm -f "$T/dvrdown"
ok "recording not known: its mark asked for by its file" "grep -Eq \"select chanid,starttime,9[0-9][0-9],2,NULL from recorded where basename=x'$hx'\" '$T/dvrsave.log'"
rm -f "$T/dvr"
# its Start over clears the recording's mark (found by its file) and the box's record,
# not with the box's clear
reset_logs
bash "$CTL" startover 22 >/dev/null
ok "recording: start over clears its mark" "grep -q \"delete from recordedmarkup where type='2' and (chanid,starttime) in (select chanid,starttime from recorded where basename=x'$hx')\" '$T/sql.log'"
check "recording: not the box's clear" "$(cat "$T/forget.log" 2>/dev/null)" ""
ok "recording: the box's record too" "grep -q \"delete from bookmarkdb where signature in (select hash from videometadata where intid=22)\" '$T/sql.log'"
waitfor 20 mpv_up; bash "$CTL" stop >/dev/null; waitfor 15 run_done

# ---- Page Down to the next episode: each keeps its own place (mpv 0.33 and later tell
# of the new episode before the end of the old one)
reset_logs
bash "$CTL" open 70 >/dev/null; waitfor 20 mpv_up
check "page down: queue" "$(cut -f2 "$P/list" | tr '\n' ' ')" "70 71 72 "
mpvq '{"command":["seek",31,"absolute"]}' >/dev/null
waitfor 10 '[ "$(posof 0)" -ge 31 ] 2>/dev/null'
mpvq '{"command":["keypress","PGDWN"]}' >/dev/null
waitfor 10 '[ -n "$(posof 1)" ]'; sleep 0.5
mpvq '{"command":["seek",33,"absolute"]}' >/dev/null
waitfor 10 '[ "$(posof 1)" -ge 33 ] 2>/dev/null'
bash "$CTL" stop >/dev/null; waitfor 15 run_done
m0=$(grep 'intid=70 and' "$T/bmsave.log" 2>/dev/null | sed -n "s/.*concat('\([0-9]*\)@@@'.*/\1/p")
m1=$(grep 'intid=71 and' "$T/bmsave.log" 2>/dev/null | sed -n "s/.*concat('\([0-9]*\)@@@'.*/\1/p")
ok "page down: episode 1 saved where it was left ($m0 frames)" "[ '$m0' -ge 925 ] && [ '$m0' -le 1000 ]"
ok "page down: episode 2 saved where it was stopped ($m1 frames)" "[ '$m1' -ge 985 ] && [ '$m1' -le 1100 ]"

# ---- two Page Downs at once (keys bunched up): mpv skips episode 2, which never starts;
# each place goes to the episode that played it
reset_logs
bash "$CTL" open 70 >/dev/null; waitfor 20 mpv_up
mpvq '{"command":["seek",31,"absolute"]}' >/dev/null
waitfor 10 '[ "$(posof 0)" -ge 31 ] 2>/dev/null'
python3 - "$P/ipc.sock" <<'PY'
import socket, sys, time
s = socket.socket(socket.AF_UNIX); s.settimeout(3); s.connect(sys.argv[1])
s.sendall(b'{"command":["playlist-next"]}\n{"command":["playlist-next"]}\n'); time.sleep(0.5)
PY
waitfor 10 '[ -n "$(posof 2)" ]'; sleep 0.5
mpvq '{"command":["seek",33,"absolute"]}' >/dev/null
waitfor 10 '[ "$(posof 2)" -ge 33 ] 2>/dev/null'
bash "$CTL" stop >/dev/null; waitfor 15 run_done
m0=$(grep 'intid=70 and' "$T/bmsave.log" 2>/dev/null | sed -n "s/.*concat('\([0-9]*\)@@@'.*/\1/p")
m2=$(grep 'intid=72 and' "$T/bmsave.log" 2>/dev/null | sed -n "s/.*concat('\([0-9]*\)@@@'.*/\1/p")
ok "two page downs: episode 1 saved where it was left ($m0 frames)" "[ '$m0' -ge 925 ] && [ '$m0' -le 1000 ]"
ok "two page downs: episode 3 saved where it was stopped ($m2 frames)" "[ '$m2' -ge 985 ] && [ '$m2' -le 1100 ]"
ok "two page downs: episode 2 (never played) not saved" "! grep -q 'intid=71 and' '$T/bmsave.log'"
check "two page downs: no mark cleared" "$(cat "$T/forget.log" 2>/dev/null)" ""

# ---- the watcher on its own, fed what mpv sends (a stand-in for its control socket), in
# orders real mpv only shows now and then: two Page Downs handled at once, Page Down and
# Page Up at once, a watcher that got in after the first start-file, an mpv that names no
# entries (older than 0.33)
n=$(grep -n '^case "\$1 \$2" in' "$CTL" | cut -d: -f1)
head -n $((n - 1)) "$CTL" >"$T/fns.sh"
W="$T/watchtest"; mkdir -p "$W"
watchrun() {  # the messages (one per line) -> what the watcher wrote
  rm -f "$W/sock" "$W/pos" "$W/paused"
  printf '%s\n' "$@" >"$W/script"
  python3 - "$W/sock" "$W/script" <<'PY' &
import os, socket, sys, time
srv = socket.socket(socket.AF_UNIX); srv.bind(sys.argv[1]); srv.listen(1)
c, _ = srv.accept(); buf = b""
while buf.count(b"\n") < 4:          # its four observe_property commands
    buf += c.recv(4096)
for line in open(sys.argv[2]):
    c.sendall(line.encode()); time.sleep(0.01)
c.close(); srv.close(); os.remove(sys.argv[1])
PY
  local fp=$! i
  for i in $(seq 1 50); do [ -S "$W/sock" ] && break; sleep 0.05; done
  ( source "$T/fns.sh"; PSOCK="$W/sock"; PDIR="$W"; player_watch ) 2>/dev/null
  wait "$fp"
  tr '\n' '|' <"$W/pos" 2>/dev/null
}
pp() { echo "{\"event\":\"property-change\",\"id\":$1,\"name\":\"$2\",\"data\":$3}"; }
sf() { echo "{\"event\":\"start-file\",\"playlist_entry_id\":$1}"; }
ef() { echo "{\"event\":\"end-file\",\"reason\":\"$2\",\"playlist_entry_id\":$1}"; }
check "watcher: two Page Downs at once (entry 2 never starts)" "$(watchrun "$(pp 1 playlist-pos 0)" "$(sf 1)" "$(pp 3 duration 50)" \
  "$(pp 2 time-pos 31.5)" "$(pp 1 playlist-pos 1)" "$(ef 1 stop)" "$(sf 3)" "$(pp 1 playlist-pos 2)" "$(pp 3 duration 50)" \
  "$(pp 2 time-pos 33)" "$(ef 3 quit)")" "0 31.500 50.000 stop|2 33.000 50.000 quit|"
check "watcher: Page Down and Page Up at once (entry 1 again)" "$(watchrun "$(pp 1 playlist-pos 0)" "$(sf 1)" "$(pp 3 duration 50)" \
  "$(pp 2 time-pos 31.5)" "$(pp 1 playlist-pos 1)" "$(pp 1 playlist-pos 0)" "$(ef 1 stop)" "$(sf 1)" "$(pp 3 duration 50)" \
  "$(pp 2 time-pos 12)" "$(ef 1 quit)")" "0 12.000 50.000 quit|"
check "watcher: got in after the first start-file" "$(watchrun "$(pp 1 playlist-pos 0)" "$(pp 3 duration 50)" "$(pp 2 time-pos 49.9)" \
  "$(ef 1 eof)" "$(sf 2)" "$(pp 1 playlist-pos 1)" "$(pp 3 duration 40)" "$(pp 2 time-pos 5)" "$(ef 2 quit)")" \
  "0 49.900 50.000 eof|1 5.000 40.000 quit|"
check "watcher: an mpv that names no entries" "$(watchrun "$(pp 1 playlist-pos 0)" "$(pp 3 duration 50)" "$(pp 2 time-pos 31.5)" \
  "$(pp 1 playlist-pos 1)" '{"event":"end-file","reason":"stop"}' "$(pp 3 duration 50)" "$(pp 2 time-pos 33)" \
  '{"event":"end-file","reason":"quit"}')" "0 31.500 50.000 stop|1 33.000 50.000 quit|"
check "watcher: paused flag gone at the end" "$(ls "$W/paused" 2>/dev/null)" ""

# ---- a kept place against the item's marks now (kept_fresh), and what it is compared
# with from then on (kept_marks)
fresh() { ( source "$T/fns.sh"; kept_fresh "$@" && echo yes || echo no ); }
check "fresh: marks as they were" "$(fresh 1440/- save 960 - 1440/-)" yes
check "fresh: its own mark (a save partly in)" "$(fresh 1440/- save 960 - 960/-)" yes
check "fresh: a newer mark (the box's player)" "$(fresh 1440/- save 960 - 2000/-)" no
check "fresh: cleared since (watched to the end elsewhere)" "$(fresh 1440/- save 960 - -/-)" no
check "fresh: to the end, cleared already" "$(fresh 1440/- end 0 - -/-)" yes
check "fresh: a recording's newer mark (MythTV)" "$(fresh 1440/600 save 960 y 1440/700)" no
check "fresh: a recording's own mark, ours" "$(fresh 1440/600 save 960 y 1440/960)" yes
check "fresh: a recording's mark cleared, to the end" "$(fresh 1440/600 end 0 y -/0)" yes
check "fresh: not known then" "$(fresh '?/?' save 960 y 5/5)" yes
check "fresh: not known now" "$(fresh 1440/600 save 960 y '?/?')" yes
check "fresh: a list, any of it" "$(fresh 1440+960/- save 1100 - 960/-)" yes
check "fresh: not a recording, its mark not asked" "$(fresh 1440/- save 960 - 1440/5)" yes
check "fresh: kept with no marks (older line)" "$(fresh '' save 960 - 1/-)" yes
km() { ( source "$T/fns.sh"; kept_marks "$@" ); }
check "kept marks: a save, a recording" "$(km 1440/600 1440/600 save 960 y)" "1440+960/600+960"
check "kept marks: to the end, a film" "$(km 1440/- 1440/- end 0 -)" "1440+-/-"
check "kept marks: not known then" "$(km '?/?' 1440/600 save 960 y)" "1440+960/600+960"
check "kept marks: none known, still not known" "$(km '?/?' '?/?' end 0 '?')" "?/?"
check "kept marks: the recording's not known now" "$(km 1440/600 '1440/?' save 960 '?')" "1440+960/?"

# ---- the database not answering: the place is kept (~/.chewbox/player/keep) until it
# answers again; it is where the item's next play starts, it goes in at the end of a later
# play (once the screen is back) and at boot, never while a play waits on it; a newer
# place of the item replaces it, a newer mark saved by another player drops it
# (the run's end: kept places are tried after the screen is back, the run lock still held)
run_over() { run_done && flock -n "$P/run.lock" true 2>/dev/null; }
kept30() { awk -F'\t' -v t="$1" '$1 == t && $2 == 30 && $9 ~ /Ocean/' "$P/keep" 2>/dev/null | grep -q .; }
keepline() { printf '%s\t%s\t%s\t%s\t-\t%s\t%s\t%s\t%s\n' "$@" >>"$P/keep"; }  # tries id pos dur fps rec marks file
O="$S/Videos/Ocean's Eleven.mkv"
setmark() { awk -F'|' -v OFS='|' -v i="$1" -v d="$2" '$1 == i { $5 = d } { print }' "$T/vm" >"$T/vm.n" && mv "$T/vm.n" "$T/vm"; }
reset_logs; : >"$T/state/player.log"
bash "$CTL" open 30 >/dev/null; waitfor 20 mpv_up
mpvq '{"command":["seek",33,"absolute"]}' >/dev/null; sleep 2
touch "$T/dbwrite"
bash "$CTL" stop >/dev/null; waitfor 15 run_over
ok "db down: said so" "grep -q '30: stopped at 3[0-9] s: the database did not answer, not saved' '$T/state/player.log'"
ok "db down: the place kept" "kept30 0"
check "db down: kept with the marks its play found (none)" "$(cut -f8 "$P/keep")" "-/-"
ok "db down: the play's files gone" "[ ! -e '$P/pos' ] && [ ! -e '$P/list' ]"
# still down at the next play (not even the item answers): kept, untried
rm -f "$T/dbwrite"; touch "$T/dbdown"; reset_logs
bash "$CTL" open 10 >/dev/null; waitfor 15 run_over
rm -f "$T/dbdown"
ok "db still down: the next play not played" "grep -q '10: the database did not answer: not played' '$T/state/player.log'"
ok "db still down: the place still kept, untried" "kept30 0 && ! grep -q '30: a kept place, tried again' '$T/state/player.log'"
# back: the next play plays first, and the kept place goes in at its end
reset_logs
bash "$CTL" open 10 >/dev/null; waitfor 20 mpv_up
ok "db back: not tried while the play starts" "! grep -qs 'intid=30 and' '$T/bmsave.log'"
ok "db back: the new play goes on" "grep -q 'Love Hard' '$P/list'"
bash "$CTL" stop >/dev/null; waitfor 15 run_over
ok "db back: saved at the end of the play" "grep -q 'intid=30 and' '$T/bmsave.log'"
ok "db back: no longer kept" "[ ! -e '$P/keep' ]"
# writes refused though the database answers: tried, counted; given up after 3 tries
reset_logs; : >"$T/state/player.log"
keepline 1 30 40.000 60.000 24.000 - -/- "$O"
touch "$T/dbwrite"
bash "$CTL" boot >/dev/null 2>&1
ok "kept: tried at boot, counted" "kept30 2"
bash "$CTL" boot >/dev/null 2>&1
rm -f "$T/dbwrite"
ok "kept: given up after 3 tries" "[ ! -e '$P/keep' ] && grep -q '30: a kept place, not taken after 3 tries: given up' '$T/state/player.log'"
# the first one not taken ends the round: the others wait, their tries not counted
reset_logs; : >"$T/state/player.log"
keepline 0 30 40.000 60.000 24.000 - -/- "$O"; keepline 0 60 15.000 20.000 23.976 - -/- "$S/Videos/Elf.mkv"
touch "$T/dbwrite"
bash "$CTL" boot >/dev/null 2>&1
rm -f "$T/dbwrite"
check "kept: one not taken ends the round" "$(cut -f1,2 "$P/keep" | tr '\t\n' ': ')" "1:30 0:60 "
ok "kept: the next untried" "! grep -q '60: a kept place, tried again' '$T/state/player.log'"
rm -f "$P/keep"
# the next play of the item starts from its kept place (40 s at 24 fps: 960 frames, less
# 240: 30 s); stopped before 30 s, the mark is left as it was: the kept place, which goes
# in at the end; a save of the item's next play replaces it
reset_logs; : >"$T/state/player.log"
keepline 0 30 40.000 60.000 24.000 - -/- "$O"
bash "$CTL" open 30 >/dev/null; waitfor 20 mpv_up
ok "kept: the next play starts from it" "grep -q -- '--start=30 .*Eleven.mkv' '$T/mpvargs.log' && grep -q '30: from its kept place (30 s)' '$T/state/player.log'"
ok "kept: the play says so" "grep -q '30: playing (open; 1 in the queue; from 30 s)' '$T/state/player.log'"
check "kept: its marks go on with the item" "$(cut -f6 "$P/list")" "-+960/-"
mpvq '{"command":["seek",10,"absolute"]}' >/dev/null; sleep 2
bash "$CTL" stop >/dev/null; waitfor 15 run_over
ok "kept: stopped at 10 s, the kept place goes in" "grep -q '30: stopped at 1[0-9] s: mark left as it was' '$T/state/player.log' && grep -q \"concat('960@@@'\" '$T/bmsave.log' && [ ! -e '$P/keep' ]"
reset_logs
keepline 0 30 40.000 60.000 24.000 - -/- "$O"
bash "$CTL" open 30 >/dev/null; waitfor 20 mpv_up
mpvq '{"command":["seek",33,"absolute"]}' >/dev/null; sleep 2
bash "$CTL" stop >/dev/null; waitfor 15 run_over
check "kept: replaced by the newer place (one save)" "$(grep -c 'intid=30 and' "$T/bmsave.log")" 1
mark=$(sed -n "s/.*concat('\([0-9]*\)@@@'.*/\1/p" "$T/bmsave.log")
ok "kept: the newer place ($mark frames)" "[ '$mark' -ge 790 ] && [ '$mark' -le 900 ]"
ok "kept: none left" "[ ! -e '$P/keep' ]"
# saved at boot when the database answers
reset_logs
keepline 0 30 40.000 60.000 24.000 - -/- "$O"
bash "$CTL" boot >/dev/null 2>&1
ok "kept: saved at boot" "grep -q \"concat('960@@@'\" '$T/bmsave.log' && [ ! -e '$P/keep' ]"
# a save that went partly in (its mark already there): still the item's latest
reset_logs; setmark 30 '960@@@NULL@@@2@@@x@@@devhostname@@@x@@@24@@@x@@@'
keepline 0 30 40.000 60.000 24.000 - -/- "$O"
bash "$CTL" boot >/dev/null 2>&1
ok "kept: partly in, saved" "grep -q \"concat('960@@@'\" '$T/bmsave.log' && [ ! -e '$P/keep' ]"
# a newer mark saved since by the box's player (1200 frames): the kept place dropped, at
# boot and at the item's next play, which starts from that mark ((1200-240)/24 = 40 s)
reset_logs; : >"$T/state/player.log"; setmark 30 '1200@@@NULL@@@2@@@x@@@devhostname@@@x@@@24@@@x@@@'
keepline 0 30 40.000 60.000 24.000 - -/- "$O"
bash "$CTL" boot >/dev/null 2>&1
ok "newer mark: not saved over at boot" "! grep -qs 'intid=30 and' '$T/bmsave.log'"
ok "newer mark: the kept place dropped" "[ ! -e '$P/keep' ] && grep -q '30: a newer mark went in since its place was kept: the kept place dropped' '$T/state/player.log'"
reset_logs; : >"$T/state/player.log"
keepline 0 30 40.000 60.000 24.000 - -/- "$O"
bash "$CTL" open 30 >/dev/null; waitfor 20 mpv_up
ok "newer mark: the next play starts from it (40 s)" "grep -q -- '--start=40 .*Eleven.mkv' '$T/mpvargs.log'"
ok "newer mark: the kept place dropped at the start" "[ ! -e '$P/keep' ] && grep -q '30: a newer mark went in' '$T/state/player.log'"
bash "$CTL" stop >/dev/null; waitfor 15 run_over
setmark 30 ''
# Start Over: the kept place dropped
reset_logs; : >"$T/state/player.log"
keepline 0 30 40.000 60.000 24.000 - -/- "$O"
bash "$CTL" startover 30 >/dev/null; waitfor 20 mpv_up
ok "start over: from the start" "! grep -q -- '--start' '$T/mpvargs.log'"
ok "start over: the kept place dropped" "[ ! -e '$P/keep' ] && grep -q '30: start over: its kept place dropped' '$T/state/player.log'"
bash "$CTL" stop >/dev/null; waitfor 15 run_over
# a TV recording: MythTV's Recordings saved a newer mark of its own (900): dropped; with
# the mark it was kept against (600): saved, the recording's own mark too
hx=$(printf '%s' s1e2.mp4 | od -An -v -tx1 | tr -d ' \n'); HX=$(echo "$hx" | tr a-f A-F)
reset_logs; : >"$T/state/player.log"; echo "$HX 900" >"$T/dvr"
keepline 0 22 35.000 50.000 30.000 y 1290/600 "$S/Series/Show/s1e2.mp4"
bash "$CTL" boot >/dev/null 2>&1
ok "recording, newer mark: not saved over" "! grep -qs 'intid=22 and' '$T/bmsave.log' && [ ! -e '$P/keep' ]"
reset_logs; echo "$HX 600" >"$T/dvr"
keepline 0 22 35.000 50.000 30.000 y 1290/600 "$S/Series/Show/s1e2.mp4"
bash "$CTL" boot >/dev/null 2>&1
ok "recording, its mark unchanged: saved" "grep -q 'intid=22 and' '$T/bmsave.log' && grep -q 'select chanid,starttime,1050,2,NULL' '$T/dvrsave.log' && [ ! -e '$P/keep' ]"
# kept at a play's start, the recording's own place: 35 s as it is (no step back)
reset_logs; : >"$T/state/player.log"
keepline 0 22 35.000 50.000 30.000 y 1290/600 "$S/Series/Show/s1e2.mp4"
bash "$CTL" play 22 >/dev/null; waitfor 20 mpv_up
ok "recording: the next play starts from its kept place" "grep -q -- '--start=35 $S/Series/Show/s1e2.mp4' '$T/mpvargs.log'"
check "recording: its marks go on" "$(cut -f6 "$P/list")" "1290+1050/600+1050"
bash "$CTL" stop >/dev/null; waitfor 15 run_over
rm -f "$T/dvr" "$P/keep"
# the database remembering what it is given: a save not taken, then the item's next play
# (from the kept place), stopped where a save is taken: the newer place in, nothing kept
reset_logs; : >"$T/state/player.log"; touch "$T/remember"
bash "$CTL" open 30 >/dev/null; waitfor 20 mpv_up
mpvq '{"command":["seek",40,"absolute"]}' >/dev/null; sleep 2
touch "$T/dbwrite"; bash "$CTL" stop >/dev/null; waitfor 15 run_over; rm -f "$T/dbwrite"
bash "$CTL" open 30 >/dev/null; waitfor 20 mpv_up
ok "remembered: the next play from the kept place" "grep -q -- '--start=3[0-4] .*Eleven.mkv' '$T/mpvargs.log'"
mpvq '{"command":["seek",34,"absolute"]}' >/dev/null; sleep 2
bash "$CTL" stop >/dev/null; waitfor 15 run_over
m=$(awk -F'|' '$1 == 30 { sub(/@@@.*/, "", $5); print $5 }' "$T/vm")
ok "remembered: the newer place in ($m frames)" "[ '$m' -ge 816 ] && [ '$m' -le 936 ] && [ ! -e '$P/keep' ]"
rm -f "$T/remember"; setmark 30 ''
# a recording whose recordings question gets no answer at two plays in a row, neither
# save taken: the second play's place goes in once the database answers
reset_logs; : >"$T/state/player.log"; echo "$HX 600" >"$T/dvr"; touch "$T/dvrdown" "$T/dbwrite"
bash "$CTL" play 22 >/dev/null; waitfor 20 mpv_up
mpvq '{"command":["seek",32,"absolute"]}' >/dev/null; sleep 1
bash "$CTL" stop >/dev/null; waitfor 15 run_over
check "recording not known twice: the first kept" "$(cut -f2,7,8 "$P/keep" | tr '\t' ' ')" "22 ? 1290/?"
bash "$CTL" play 22 >/dev/null; waitfor 20 mpv_up
ok "recording not known twice: the second from the first's place" "grep -q '22: from its kept place' '$T/state/player.log'"
mpvq '{"command":["seek",34,"absolute"]}' >/dev/null; sleep 1
bash "$CTL" stop >/dev/null; waitfor 15 run_over
rm -f "$T/dvrdown" "$T/dbwrite"
p2=$(cut -f3 "$P/keep"); p2=${p2%.*}
kept22() { [ "$(cut -f2 "$P/keep" 2>/dev/null)" = 22 ] && cut -f8 "$P/keep" | grep -Eqx "$1"; }
ok "recording not known twice: the second kept, still not known" "kept22 '1290\\+[0-9]+/\\?'"
bash "$CTL" boot >/dev/null 2>&1
ok "recording not known twice: saved once it answers ($p2 s)" "grep -q '22: stopped at $p2 of 50 s: position saved' '$T/state/player.log' && [ ! -e '$P/keep' ]"
rm -f "$T/dvr"
# the box's player plays the item when it is opened here: stopped first, its own place
# (saved as it stops: 1200 frames) is where this play starts ((1200-240)/24 = 40 s), and
# what a kept place of this play is compared against
reset_logs; : >"$T/state/player.log"; touch "$T/mpbusy"
echo '30|1200@@@NULL@@@2@@@x@@@devhostname@@@x@@@24@@@x@@@' >"$T/mpsave"
bash "$CTL" open 30 >/dev/null; waitfor 20 mpv_up
rm -f "$T/mpsave"
ok "box's player stopped first: from its new place (40 s)" "grep -q 'movie-play.* -k\|^-k' '$T/movieplay.log' && grep -q -- '--start=40 .*Eleven.mkv' '$T/mpvargs.log'"
check "box's player stopped first: its mark is the one found" "$(cut -f6 "$P/list")" "1200/-"
mpvq '{"command":["seek",42,"absolute"]}' >/dev/null; sleep 1
touch "$T/dbwrite"; bash "$CTL" stop >/dev/null; waitfor 15 run_over; rm -f "$T/dbwrite"
ok "box's player stopped first: ours kept" "kept30 0"
bash "$CTL" boot >/dev/null 2>&1
ok "box's player stopped first: ours saved over its place" "grep -q '30: stopped at 4[0-9] of 60 s: position saved' '$T/state/player.log' && [ ! -e '$P/keep' ]"
setmark 30 ''
# an app closed first saves nothing: the marks are not read again
reset_logs; : >"$T/state/player.log"; touch "$T/appopen"
bash "$CTL" open 30 >/dev/null; waitfor 20 mpv_up
rm -f "$T/appopen"
ok "app closed first: the marks not read again" "grep -q 'an app is open: closed first' '$T/state/player.log' && ! grep -q 'vm.intid in (' '$T/sql.log'"
bash "$CTL" stop >/dev/null; waitfor 15 run_over
# the box's player still saving when the wait for it gives up: the marks are not known
reset_logs; : >"$T/state/player.log"; touch "$T/mpbusy" "$T/mpslow"
CHEWBOX_STOP_WAIT=4 bash "$CTL" open 30 >/dev/null; waitfor 25 mpv_up
rm -f "$T/mpbusy" "$T/mpslow"
ok "still saving: said so" "grep -q 'the box is still busy after 2 s: going on' '$T/state/player.log' && grep -q 'the box may still be saving: the marks not known' '$T/state/player.log'"
check "still saving: the marks not known" "$(cut -f6 "$P/list")" "?/?"
bash "$CTL" stop >/dev/null; waitfor 15 run_over
pkill -f "$T/bin/movie-play-save" 2>/dev/null
# a Stop while the recordings question is out: the run ends there, the screen untouched
reset_logs; : >"$T/state/player.log"; touch "$T/dvrslow"
bash "$CTL" open 10 >/dev/null
waitfor 10 "grep -q 'left join recordedmarkup' '$T/sql.log' 2>/dev/null"
bash "$CTL" stop >/dev/null; waitfor 15 run_over
rm -f "$T/dvrslow"
ok "stop during the questions: not started" "grep -q '10: replaced or stopped before it started' '$T/state/player.log'"
check "stop during the questions: the screen untouched" "$(cat "$T/xres.log" 2>/dev/null)" ""
check "stop during the questions: no mpv" "$(cat "$T/mpvargs.log" 2>/dev/null)" ""
# Start over stopped while it is looked up: the item's kept place goes all the same
reset_logs; : >"$T/state/player.log"
keepline 0 30 40.000 60.000 24.000 - -/- "$O"; touch "$T/itemslow"
bash "$CTL" startover 30 >/dev/null; sleep 0.5
bash "$CTL" stop >/dev/null; waitfor 15 run_over
rm -f "$T/itemslow"
ok "start over stopped early: the kept place dropped" "[ ! -e '$P/keep' ] && grep -q '30: start over: its kept place dropped' '$T/state/player.log'"
ok "start over stopped early: not started" "grep -q '30: replaced or stopped before it started' '$T/state/player.log' && [ ! -s '$T/mpvargs.log' ]"
# a play asked for while the kept places are tried (writes slow): the round ends after
# the one in hand, the play starts, the rest wait untried
reset_logs; : >"$T/state/player.log"
keepline 0 30 40.000 60.000 24.000 - -/- "$O"; keepline 0 60 15.000 20.000 23.976 - -/- "$S/Videos/Elf.mkv"
touch "$T/writeslow"
( bash "$CTL" boot >/dev/null 2>&1 & )
waitfor 10 "grep -q '30: a kept place, tried again' '$T/state/player.log'"
bash "$CTL" open 10 >/dev/null
waitfor 20 mpv_up; ok "retry: the waiting play starts" "mpv_up"
rm -f "$T/writeslow"
ok "retry: the round ended for it" "grep -q 'kept places: a play or a Stop came: the rest later' '$T/state/player.log'"
check "retry: the rest wait, untried" "$(cut -f1,2 "$P/keep" | tr '\t\n' ': ')" "0:60 "
bash "$CTL" stop >/dev/null; waitfor 15 run_over
ok "retry: in at the end of that play" "[ ! -e '$P/keep' ]"
# a play replaced by a newer one does not try them: the newer one waits for nothing
reset_logs; : >"$T/state/player.log"
keepline 0 60 15.000 20.000 23.976 - -/- "$S/Videos/Elf.mkv"
bash "$CTL" open 30 >/dev/null; waitfor 20 mpv_up
mpvq '{"command":["seek",33,"absolute"]}' >/dev/null; sleep 2
first=$(run_pid)
bash "$CTL" open 10 >/dev/null
waitfor 25 '[ "$(run_pid)" != "$first" ] && grep -q "Love Hard" "$P/list" 2>/dev/null && mpv_up'
ok "hand-over: the kept place not tried by the one replaced" "! grep -q '60: a kept place, tried again' '$T/state/player.log'"
bash "$CTL" stop >/dev/null; waitfor 15 run_over
ok "hand-over: tried at the end of the newer one" "grep -q '60: a kept place, tried again' '$T/state/player.log' && [ ! -e '$P/keep' ]"
# and nothing plays when the item can't be looked up
reset_logs; : >"$T/state/player.log"; touch "$T/dbdown"
bash "$CTL" open 10 >/dev/null; waitfor 15 run_over
rm -f "$T/dbdown"
ok "db down: not played, said so" "grep -q '10: the database did not answer: not played' '$T/state/player.log'"
check "db down: no mpv, no screen change" "$(cat "$T/mpvargs.log" "$T/xres.log" 2>/dev/null)" ""
ok "db down: home screen in front" "grep -q -- '-F -a Modulus' '$T/wm.log'"
ok "db down: the TV says so" "grep -q 'Could not play: the library did not answer' '$T/modmsg.log'"

# ---- a file name the database can't hold: saved under MythTV's name for it
reset_logs
bash "$CTL" open 61 >/dev/null; waitfor 20 mpv_up
mpvq '{"command":["seek",33,"absolute"]}' >/dev/null; sleep 2
bash "$CTL" stop >/dev/null; waitfor 15 run_done
ok "odd name: saved" "grep -q 'intid=61 and' '$T/bmsave.log'"
ok "odd name: MythTV's name in the record, not the path" "grep -qF \"@@@', ifnull(filename,''), '@@@')\" '$T/bmsave.log'"

# ---- what Control4 is told (rec): playing, paused; "player stop" ends ours only; the
# home screen does not come over an app opened meanwhile
reset_logs
check "player stop: nothing of ours" "$(bash "$CTL" player stop)" "stop=none"
bash "$CTL" open 30 >/dev/null; waitfor 20 mpv_up
check "rec: playing" "$(bash "$CTL" rec | sed -n 's/^cbplay=//p')" playing
mpvq '{"command":["set_property","pause",true]}' >/dev/null
waitfor 5 '[ -e "$P/paused" ]'
check "rec: paused" "$(bash "$CTL" rec | sed -n 's/^cbplay=//p')" paused
mpvq '{"command":["set_property","pause",false]}' >/dev/null
waitfor 5 '[ ! -e "$P/paused" ]'
check "rec: playing again" "$(bash "$CTL" rec | sed -n 's/^cbplay=//p')" playing
echo "Netflix0 - Google Chrome" >"$T/winname"
check "player stop: ours" "$(bash "$CTL" player stop)" "stop=chewbox"
waitfor 15 run_done
rm -f "$T/winname"
check "rec: after" "$(bash "$CTL" rec | sed -n 's/^cbplay=//p')" ""
check "an app in front: the home screen left behind it" "$(grep -c -- '-F -a Modulus' "$T/wm.log" 2>/dev/null)" 0
ok "an app in front: the screen still put back" "[ \"\$(tail -1 '$T/xres.log')\" = -nowallp ]"
ok "no paused flag left" "[ ! -e '$P/paused' ]"

# Control4's Play and Pause set the player outright (the box's key is one toggle)
check "player pause: nothing of ours" "$(bash "$CTL" player pause)" "pause=none"
bash "$CTL" open 30 >/dev/null; waitfor 20 mpv_up
check "player pause" "$(bash "$CTL" player pause)" "pause=chewbox"
check "player pause: paused" "$(mpvq '{"command":["get_property","pause"]}')" true
bash "$CTL" player pause >/dev/null
check "player pause twice: still paused" "$(mpvq '{"command":["get_property","pause"]}')" true
waitfor 5 '[ -e "$P/paused" ]'
check "player pause: rec says so" "$(bash "$CTL" rec | sed -n 's/^cbplay=//p')" paused
check "player play" "$(bash "$CTL" player play)" "play=chewbox"
check "player play: playing" "$(mpvq '{"command":["get_property","pause"]}')" false
bash "$CTL" player play >/dev/null
check "player play twice: still playing" "$(mpvq '{"command":["get_property","pause"]}')" false

# "player stop" is Control4 ending ours for MythTV's Recordings (or search): the home
# screen is not brought over MythTV; Stop (ctl:stop) still brings it back
reset_logs
bash "$CTL" player stop >/dev/null
echo "MythTV Frontend" >"$T/winname"     # ctl:mythtv, jump.dvr.recorded
waitfor 15 run_done
check "player stop, MythTV in front: no home screen over it" "$(cat "$T/wm.log" 2>/dev/null | grep -c -- '-F -a Modulus')" 0
rm -f "$T/winname"
reset_logs
bash "$CTL" open 30 >/dev/null; waitfor 20 mpv_up
echo "MythTV Frontend" >"$T/winname"
bash "$CTL" stop >/dev/null; waitfor 15 run_done
rm -f "$T/winname"
ok "Stop: the home screen back" "grep -q -- '-F -a Modulus' '$T/wm.log'"

# a play still getting ready (its database questions), then an app from Control4 ("player
# stop", then play.app: Chrome opens): the run closes nothing and leaves the app in front
reset_logs; : >"$T/state/player.log"
touch "$T/dbslow"
bash "$CTL" open 21 >/dev/null
sleep 0.5
check "player stop while getting ready" "$(bash "$CTL" player stop)" "stop=chewbox"
touch "$T/appopen"; echo "Netflix0 - Google Chrome" >"$T/winname"
waitfor 15 run_done
rm -f "$T/dbslow" "$T/appopen" "$T/winname"
check "getting ready, then an app: the app left open" "$(cat "$T/app.log" 2>/dev/null)" ""
check "getting ready, then an app: no mpv" "$(cat "$T/mpvargs.log" 2>/dev/null)" ""
check "getting ready, then an app: no home screen over it" "$(cat "$T/wm.log" 2>/dev/null | grep -c -- '-F -a Modulus')" 0
ok "getting ready, then an app: said why" "grep -q '21: replaced or stopped before it started' '$T/state/player.log'"

# a hand-over that ends in "not in the library": told once the screen is back at 60 Hz
reset_logs
bash "$CTL" open 10 >/dev/null; waitfor 20 mpv_up
bash "$CTL" open 99 >/dev/null; waitfor 15 run_done; sleep 0.5
ok "not in the library: said so" "grep -q 'Could not play: not in the library' '$T/modmsg.log'"
ok "not in the library: told once the screen is back at 60 Hz" "grep -q 'not in the library .*(screen 60.00)' '$T/modmsg.log'"
# a disc (the box's player plays it) asked for, then Stop or "player stop" while the item is
# looked up: the box's player is not started (it would close the app Control4 opens)
for how in "player stop" stop; do
  reset_logs; touch "$T/itemslow"
  bash "$CTL" open 50 >/dev/null; sleep 0.5
  bash "$CTL" $how >/dev/null; waitfor 15 run_done
  rm -f "$T/itemslow"
  check "disc, then $how while looked up: the box's player not started" "$(cat "$T/movieplay.log" 2>/dev/null)" ""
  check "disc, then $how while looked up: nothing told" "$(cat "$T/modmsg.log" 2>/dev/null)" ""
done

# ---- Stop with nothing of ours playing keeps its old answer
check "stop: nothing" "$(bash "$CTL" stop)" "stop=none"

echo "test_player: $pass passed, $fail failed"
[ "$fail" = 0 ]
