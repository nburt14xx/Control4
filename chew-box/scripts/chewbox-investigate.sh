#!/bin/bash
# =====================================================================
# Chew Box: one-shot investigation  [READ-ONLY]
#
# Answers the open questions before anything is installed or changed.
# It only reads: files, process lists, window lists, database SELECTs and
# the same status request the Control4 driver sends. It starts nothing,
# stops nothing and writes one file: ~/chewbox-investigation-<label>.txt
#
#   bash chewbox-investigate.sh            # box idle (do this first)
#   bash chewbox-investigate.sh movie      # while a library movie is playing
#   bash chewbox-investigate.sh app        # while Netflix (or any app) is open and playing
#   bash chewbox-investigate.sh recording  # while a stream recording is running
#
# Copy the .txt files back (pscp) or paste them into the chat.
# =====================================================================
LABEL=$(echo "${1:-idle}" | tr -dc 'a-z')
OUT="$HOME/chewbox-investigation-${LABEL:-idle}.txt"
HERE=$(cd "$(dirname "$0")" && pwd)
export DISPLAY=:0
export PATH=/opt/System/bin:$PATH
line(){ echo; echo "########## $* ##########"; }
api(){ curl -s -m 8 --data-urlencode "cmd=api://$1" http://localhost:6555/ 2>/dev/null; }
sql(){ Mysql -N "$1" 2>&1 | head -"${2:-12}"; }

{
echo "Chew Box investigation: $LABEL   $(date)"

line "1. LIVE STATE (the line the Control4 driver reads)"
echo "state.playback  -> $(api state.playback)"
echo "sys.svrversion  -> $(api sys.svrversion)"
echo "state.movies    -> $(api state.movies)"
echo "--- windows (title, desktop) ---"
wmctrl -l 2>/dev/null
echo "--- window in front ---"
xdotool getactivewindow getwindowname 2>/dev/null
echo "--- players and recorders running ---"
ps -eo user:10,pid,etimes,args 2>/dev/null | grep -E 'mythfrontend|mythavtest|[m]pv |gsr-record|gpu-screen-recorder|gsr-monitor|simplescreenrecorder|modbrowser|chrome.*user-data-dir' | grep -v grep | cut -c1-210
echo "--- recorder state files ---"
ls -la /tmp/.srecvars.* /tmp/gsr* /tmp/apps 2>/dev/null | head -20
echo "--- scheduled 'at' jobs (the recorder's stop timer shows here) ---"
atq 2>/dev/null
echo "--- load ---"
echo "loadavg: $(cat /proc/loadavg)"
top -bn1 2>/dev/null | sed -n 1,5p
top -bn1 2>/dev/null | sed -n '7,14p' | cut -c1-120
command -v intel_gpu_top >/dev/null 2>&1 && echo "(intel_gpu_top is installed: GPU load can be measured)"

line "2. HOME BUTTON HOOK (Home / room-on / Stop Playback depend on it)"
MM=/opt/System/bin/mainmenu.sh
ls -la $MM /home/mythtv/braun/mainmenu.sh.stock.bak 2>/dev/null
echo "mentions braun: $(grep -ci braun $MM 2>/dev/null)"
echo "--- what was changed from stock ---"
[ -f /home/mythtv/braun/mainmenu.sh.stock.bak ] && diff /home/mythtv/braun/mainmenu.sh.stock.bak $MM | head -60
echo "--- autostart entry ---"
cat /home/mythtv/.config/autostart/braun-home.desktop 2>/dev/null

line "3. HOME SCREEN (kiosk) AND ITS SAVED DATA"
echo "installed UI version: $(grep -o "UI_VERSION = '[^']*'" /home/mythtv/braun/app.js 2>/dev/null)"
ls -la /home/mythtv/braun /home/mythtv/bin 2>/dev/null
echo "helper: $(/home/mythtv/bin/chewbox-ctl.sh status 2>&1 | tr '\n' ' ')"
echo "old profile:  $(ls -d /tmp/braun-kiosk 2>/dev/null)   new profile: $(ls -d /home/mythtv/.config/braun-kiosk 2>/dev/null)"
echo "/tmp is: $(df -hT /tmp 2>/dev/null | tail -1)"
echo "link: $(ls -la /.t/htsrv/braun 2>/dev/null)"
echo "home page answers: $(curl -s -m 5 -o /dev/null -w '%{http_code}' http://localhost:6555/braun/)"

line "4. APPS: does each name find a launcher? (same lookup the box does, nothing is launched)"
SA=$(grep -h '^streamaccts=' /home/mythtv/.scripts.cfg /etc/scripts.cfg 2>/dev/null | head -1 | cut -d'"' -f2)
FILES=$(ls /opt/System/bin/modulus-* "$SA"/.stream-services/modulus-* 2>/dev/null)
echo "launchers found: $(echo "$FILES" | wc -l)"
for n in Netflix Hulu Paramount AppleTV Max Amazon Disney YouTube YouTubeTV Paramountplus Disneyplus; do
  printf '  %-14s -> %s\n' "$n" "$(echo "$FILES" | grep -m 1 -i "$n" | sed 's@.*/@@')"
done
echo "--- names the box lists (get.apps:video) ---"
api get.apps:video | grep -o '"name": *"[^"]*"' | cut -d'"' -f4 | tr '\n' ',' ; echo
echo "--- hidden apps (for the add-app flow) ---"
sql "select mode,seq,name,hide from streamapps where hide='1' order by seq" 40

line "5. RECORDER: which one, how it is set"
echo "config: $(grep -hE '^(sysmodel|swmodel|srecqual|passthru|autonextep|streamcompress|streamrec|storagef)=' /home/mythtv/.scripts.cfg 2>/dev/null | tr '\n' ' ')"
echo "gpu-screen-recorder: $(command -v gpu-screen-recorder gsr-record 2>/dev/null | tr '\n' ' ')"
echo "simplescreenrecorder: $(command -v simplescreenrecorder 2>/dev/null)"
grep -nE '^(vcodec|acodec|cfmt|crange|maxrecnum|maxrecord|maxalive)=' /opt/System/bin/modbrowser 2>/dev/null
echo "launchers using the new recorder: $(grep -l 'modbrowser' /opt/System/bin/modulus-*.sh 2>/dev/null | wc -l) of $(ls /opt/System/bin/modulus-*.sh 2>/dev/null | wc -l)"
echo "--- Netflix launcher's start settings ---"
grep -nE '^(name|url|udd|mouseXY[a-z]*|zoom[a-z]*)=' /opt/System/bin/modulus-Netflix.sh 2>/dev/null | cut -c1-140
echo "--- recorder accounts (one per simultaneous app) ---"
getent passwd web web2 web3 web4 web5 2>/dev/null | cut -d: -f1 | tr '\n' ' '; echo
echo "--- remembered titles per app ---"
ls -la /.t/.srecord.titlelist* 2>/dev/null | head
echo "--- newest stream recordings and where they are filed ---"
SR=$(grep -h '^streamrec=' /home/mythtv/.scripts.cfg 2>/dev/null | head -1 | cut -d'"' -f2)
echo "folder: $SR"
[ -n "$SR" ] && find "$SR" -type f \( -name '*.mkv' -o -name '*.mp4' \) -printf '%TY-%Tm-%Td %s %p\n' 2>/dev/null | sort -r | head -8
NEW=$( [ -n "$SR" ] && find "$SR" -type f -name '*.mkv' -printf '%T@ %p\n' 2>/dev/null | sort -rn | head -1 | cut -d' ' -f2-)
if [ -n "$NEW" ] && command -v ffprobe >/dev/null 2>&1; then
  echo "--- newest file: what is inside ---"
  ffprobe -v error -show_entries format=duration,bit_rate:stream=codec_type,codec_name,width,height,r_frame_rate,channels -of default=noprint_wrappers=1 "$NEW" 2>&1 | head -20
fi
echo "--- recorder logs (last lines) ---"
ls -t /.t/modbrowser*.log /.t/srecord*.log 2>/dev/null | head -3 | while read -r f; do echo "### $f"; tail -15 "$f" | cut -c1-200; done

line "6. DISPLAY, SOUND, SLEEP (matters for recording with the TV off)"
xrandr --current 2>/dev/null | grep -E ' connected|\*'
xset q 2>/dev/null | grep -A3 -i 'dpms' | head -5
pactl list sinks short 2>/dev/null
pactl list sink-inputs short 2>/dev/null | head
echo "default sink: $(pactl get-default-sink 2>/dev/null)"
echo "standby tools present: $(ls /opt/System/bin 2>/dev/null | grep -iE 'standby|stb-power|powerbutton' | tr '\n' ' ')"
systemctl list-timers --no-pager 2>/dev/null | head -8
crontab -l 2>/dev/null | grep -v '^#' | head -10

line "7. LIBRARY, RESUME POINTS (Continue / Start over)"
echo "videos: $(sql 'select count(*) from videometadata' 1)   bookmarkdb rows: $(sql 'select count(*) from bookmarkdb' 1)   filemarkup bookmarks: $(sql "select count(*) from filemarkup where type='2'" 1)"
echo "--- bookmarkdb columns ---";  sql "show columns from bookmarkdb" 8
echo "--- filemarkup columns ---";  sql "show columns from filemarkup" 8
echo "--- three saved positions (type, data) ---"
sql "select type, left(data,160) from bookmarkdb limit 3" 3
echo "--- do the two tables agree on file names? (videometadata.filename vs filemarkup.filename) ---"
sql "select m.type, left(m.filename,90), m.mark from filemarkup m where m.type='2' limit 3" 3
sql "select intid, left(filename,90), length, left(hash,16) from videometadata order by intid desc limit 3" 3
echo "--- playback profiles (upscaler setting) ---"
sql "select data, count(*) from displayprofiles where value='pref_upscale' group by data" 6
echo "--- helper's library answer (first 400 characters) ---"
/home/mythtv/bin/chewbox-ctl.sh library 2>/dev/null | head -c 400; echo

line "8. PERMISSIONS (performance mode, server)"
echo "server runs as: $(ps -eo user:12,args | grep '[S]impleHTTPServerMMS' | awk '{print $1}' | sort -u | tr '\n' ' ')"
echo "passwordless sudo for mythtv: $(sudo -n true 2>/dev/null && echo yes || echo no)"
echo "tools: $(for t in ffmpeg ffprobe python3 wmctrl xdotool flock vainfo curl at; do command -v $t >/dev/null 2>&1 && echo -n "$t " || echo -n "[$t MISSING] "; done)"

line "9. HARDWARE (diagnostics.sh)"
for d in "$HERE/diagnostics.sh" /home/mythtv/bin/diagnostics.sh; do
  [ -f "$d" ] && { bash "$d" 2>&1; break; }
done
echo
echo "########## END ##########"
} >"$OUT" 2>&1
echo "Saved: $OUT  ($(wc -l <"$OUT") lines). Send this file back."
