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
#   bash chewbox-investigate.sh browser    # while the box's web browser is open
#   bash chewbox-investigate.sh app        # while Netflix (or any app) is open and playing
#   bash chewbox-investigate.sh recording  # while a stream recording is running
#   bash chewbox-investigate.sh after      # a minute after that recording has ended
#   bash chewbox-investigate.sh mpv        # while that new recording plays from the library
#   bash chewbox-investigate.sh tvoff      # TV and receiver switched off for a minute
# Any other lowercase word works as a label; each label writes its own file.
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
# -f: do not wait for other queries; -to 15: give up after 15 s (the wrapper's default waits without limit)
sql(){ timeout 25 Mysql -f -to 15 -N "$1" 2>&1 | head -"${2:-12}"; }
light(){ timeout 20 nice ionice -c3 "$@"; }   # disk reads that must not disturb a running recording
# the helper: version 1.4.0 and later live in ~/chewbox/bin, older ones in ~/bin
CTLX=""; for c in /home/mythtv/chewbox/bin/chewbox-ctl.sh /home/mythtv/bin/chewbox-ctl.sh; do [ -f "$c" ] && { CTLX=$c; break; }; done
# the helper that came with this script (in the unpacked bundle): asked read-only what it sees
CTLNEW="$HERE/chewbox-ctl.sh"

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
ps -eo user:10,pid,etimes,args 2>/dev/null | grep -E 'mythfrontend|mythavtest|[m]pv |gsr-record|gpu-screen-recorder|gsr-monitor|simplescreenrecorder|modbrowser|chrome.*user-data-dir|mkvfix|mkvmerge|mkclean|mkvpropedit' | grep -v -e grep -e 'type=' | cut -c1-420
echo "--- app windows by process name (count, name; 1.4.0 counts any process naming /tmp/chrome.* as an open app) ---"
ps -eo args= 2>/dev/null | grep -o '/tmp/chrome\.[^ ]*' | sort | uniq -c
echo "--- library playback: movie-play, the box's players, the spoken title (1.4.0's Stop reads these) ---"
ps -eo etimes=,user:10,args= 2>/dev/null | grep -E 'movie-play|/usr/bin/mpv|mythavtest|/xres |speakit|mkvfix' | grep -v -e grep -e 'type=' | cut -c1-260 | head -12
echo "--- what the 1.4.0 helper reads from these (its 'rec' answer; it only reads the process list) ---"
[ -f "$CTLNEW" ] && CHEWBOX_READONLY=1 timeout 15 bash "$CTLNEW" rec 2>&1 | head -12
echo "--- MythTV: where it is (1.4.0's keep-alive loop only acts while this says mainmenu) ---"
echo "location: $(timeout 4 MFElocation 2>/dev/null | tr -d '\n' | cut -c1-80)"
echo "--- MythTV music: last decoder line in its log (after 'Stopping decoder' the box calls every stopped state '(MFE)', an open app's too) ---"
light strings /.t/mythfrontend.log 2>/dev/null | grep -E 'decoder handler is ready|DecoderHandler: Stopping decoder' | tail -1 | sed -E 's#(decoding ).*#\1<file>#' | cut -c1-160
echo "--- recorder state files ---"
ls -la /tmp/.srecvars.* /tmp/gsr* /tmp/apps 2>/dev/null | head -20
echo "--- what the recorder wrote about each open app / recording ---"
for v in /tmp/.srecvars.*; do [ -s "$v" ] && { echo "### $v"; grep -E '^(id|nameidx|rdport|chpid|winid|wintitle|chromesinknum|title|s|e|dur|gsrpid|gsrmonpid|maxpid|fil|filsize|srecqual|fps|qual|vcodec|acodec|chancfg|crange|bpp|appfps|recstart|recstop|exited)=' "$v" | cut -c1-200; grep -E '^(url|recurl)=' "$v" | sed -E 's#(https?://[^/ ?"]+)[^"]*#\1/...#' ; }; done
for f in $(ls -t /tmp/gsr.*.log 2>/dev/null | head -2); do echo "### $f"; head -3 "$f" | cut -c1-400; tail -8 "$f" | cut -c1-200; done
echo "recording, by the box's own test: $(grep -L 'recstart=""' /tmp/.srecvars.* 2>/dev/null | tr '\n' ' ')"
echo "--- the page each app has open (title only), through Chrome's own local port ---"
for v in /tmp/.srecvars.*; do p=$(grep -h '^rdport=' "$v" 2>/dev/null | cut -d'"' -f2); case "$p" in ''|*[!0-9]*) ;; *) curl -s -m 2 "http://localhost:$p/json/version" | grep -E '"Browser"'; curl -s -m 2 "http://localhost:$p/json" | grep -E '"title"' | head -4 | cut -c1-160;; esac; done
echo "--- Chrome start line (flags) ---"
cut -c1-700 /tmp/chrome.args 2>/dev/null
echo "--- scheduled 'at' jobs (the recorder's stop timer shows here) ---"
atq 2>/dev/null
for j in $(atq 2>/dev/null | awk '{print $1}'); do echo "at job $j: $(at -c "$j" 2>/dev/null | tail -2 | tr '\n' ' ' | cut -c1-220)"; done
echo "--- load ---"
echo "loadavg: $(cat /proc/loadavg)"
top -bn1 2>/dev/null | sed -n 1,5p
top -bn1 2>/dev/null | sed -n '7,14p' | cut -c1-120
echo "--- graphics chip load (needs intel_gpu_top; blank if missing) ---"
sudo -n timeout 3 intel_gpu_top -l -s 1000 2>/dev/null | sed -n '1,2p;$p' | cut -c1-160

line "2. HOME BUTTON HOOK (Home / room-on / Stop Playback depend on it)"
MM=/opt/System/bin/mainmenu.sh
ls -la $MM /home/mythtv/braun/mainmenu.sh.stock.bak /home/mythtv/chewbox/backup/mainmenu.sh.stock-* 2>/dev/null
echo "mentions braun: $(grep -ci braun $MM 2>/dev/null)   hook version: $(grep -o 'BRAUN-HOOK v[0-9]*' $MM 2>/dev/null | head -1)   md5: $(md5sum <$MM 2>/dev/null | cut -c1-12)"
echo "hook state: $(cat /home/mythtv/.chewbox/homehook 2>/dev/null)   saved copy: $(cat /home/mythtv/.chewbox/homehook.backup 2>/dev/null)"
echo "--- what was changed from stock ---"
STOCK=$(cat /home/mythtv/.chewbox/homehook.backup 2>/dev/null); [ -f "$STOCK" ] || STOCK=/home/mythtv/braun/mainmenu.sh.stock.bak
[ -f "$STOCK" ] && diff "$STOCK" $MM | head -80
echo "--- lines that decide whether Home closes Chrome / the home screen ---"
grep -nE 'chrome -k|chromekillOK|/tmp/gsr|nkill mpv|braun' $MM 2>/dev/null | cut -c1-200
[ -f /opt/System/.bin/mainmenu.sh ] && { cmp -s /opt/System/.bin/mainmenu.sh $MM && echo "master copy in /opt/System/.bin: same" || echo "master copy in /opt/System/.bin: DIFFERENT (an update could put that one back)"; }
echo "--- autostart entries that start the home screen ---"
grep -l 'braun' /home/mythtv/.config/autostart/*.desktop 2>/dev/null | while read -r f; do echo "### $f"; grep -E '^(Exec|Hidden|X-GNOME-Autostart-enabled)=' "$f"; done
echo "--- box updates: can they bring back a stock mainmenu.sh? ---"
echo "updater repo in pacman.conf: $(grep -c '^\[mod-prop\]' /etc/pacman.conf 2>/dev/null)   cron: $(sudo -n crontab -l 2>/dev/null | grep -c mod-auto-update)   swupdisable: $(grep -h '^swupdisable=' /home/mythtv/.scripts.cfg 2>/dev/null)"
echo "package: $(pacman -Q mms-scripts 2>/dev/null)   owns mainmenu.sh: $(pacman -Qqo /opt/System/bin/mainmenu.sh 2>/dev/null)"
tail -5 /.t/mod-update.log 2>/dev/null | cut -c1-160

line "3. HOME SCREEN (kiosk) AND ITS SAVED DATA"
echo "installed UI version: $(grep -o "UI_VERSION = '[^']*'" /home/mythtv/braun/app.js 2>/dev/null)"
ls -la /home/mythtv/braun /home/mythtv/chewbox/bin 2>/dev/null; ls -la /home/mythtv/bin 2>/dev/null | head -3
echo "our scripts in the box's own folder (1.3.0 and older put them there): $(ls /opt/System/bin 2>/dev/null | grep -E '^(chewbox-ctl|braun-launch|chewbox-investigate|diagnostics|apply-braun-hook)\.sh$' | tr '\n' ' ')"
echo "helper ($CTLX): $([ -n "$CTLX" ] && CHEWBOX_READONLY=1 bash "$CTLX" status 2>&1 | tr '\n' ' ')"
echo "keep-alive loop: $(pgrep -f 'chewbox-ctl.sh watch' | wc -l) running   home screen Chrome: $(pgrep -f 'user-data-dir=.*braun-kiosk' | wc -l) processes"
echo "kept closed on purpose: $(ls /home/mythtv/.chewbox/kiosk-off 2>/dev/null)"
echo "old profile:  $(ls -d /tmp/braun-kiosk 2>/dev/null)   new profile: $(ls -d /home/mythtv/.config/braun-kiosk 2>/dev/null)"
echo "/tmp is: $(df -hT /tmp 2>/dev/null | tail -1)"
echo "link: $(ls -la /.t/htsrv/braun 2>/dev/null)"
echo "home page answers: $(curl -s -m 5 -o /dev/null -w '%{http_code}' http://localhost:6555/braun/)"

line "4. APPS: does each name find a launcher? (same lookup the box does, nothing is launched)"
SA=$(grep -h '^streamaccts=' /home/mythtv/.scripts.cfg /etc/scripts.cfg 2>/dev/null | head -1 | cut -d'"' -f2)
FILES=$(ls /opt/System/bin/modulus-* "$SA"/.stream-services/modulus-* 2>/dev/null)
echo "launchers found: $(echo "$FILES" | wc -l)   sort order (locale): ${LC_ALL:-${LC_COLLATE:-${LANG:-unset}}}"
for n in Netflix Hulu Paramount AppleTV Max Amazon Disney YouTube YouTubeTV Paramountplus Disneyplus; do
  printf '  %-14s -> %s\n' "$n" "$(echo "$FILES" | grep -m 1 -i "$n" | sed 's@.*/@@')"
done
echo "--- names the box lists (get.apps:video) ---"
api get.apps:video | grep -o '"name": *"[^"]*"' | cut -d'"' -f4 | tr '\n' ',' ; echo
echo "--- hidden apps (for the add-app flow) ---"
sql "select mode,seq,name,hide from streamapps where hide='1' order by seq" 40

line "5. RECORDER: which one, how it is set"
echo "config: $(grep -hE '^(sysmodel|swmodel|srecqual|passthru|autonextep|streamcompress|streamrec|storagef|stswitch4k|switch4k|mpswitch4k|bpp|fixedresfps|forceHDMIaudio|demostream)=' /home/mythtv/.scripts.cfg 2>/dev/null | tr '\n' ' ')"
echo "gpu-screen-recorder: $(command -v gpu-screen-recorder gsr-record 2>/dev/null | tr '\n' ' ')"
echo "simplescreenrecorder: $(command -v simplescreenrecorder 2>/dev/null)"
grep -nE '^(vcodec|acodec|cfmt|crange|maxrecnum|maxrecord|maxalive)=' /opt/System/bin/modbrowser 2>/dev/null
echo "launchers using the new recorder: $(grep -l 'modbrowser' /opt/System/bin/modulus-*.sh 2>/dev/null | wc -l) of $(ls /opt/System/bin/modulus-*.sh 2>/dev/null | wc -l)"
echo "--- Netflix launcher's start settings ---"
grep -nE '^(name|url|udd|mouseXY[a-z]*|zoom[a-z]*)=' /opt/System/bin/modulus-Netflix.sh 2>/dev/null | cut -c1-140
echo "--- recorder accounts (one per simultaneous app) ---"
getent passwd web web2 web3 web4 web5 2>/dev/null | cut -d: -f1 | tr '\n' ' '; echo
echo "--- remembered titles per app ---"
ls -la /.t/.srecord.titlelist* /.t/.srec.titlelist.db.* 2>/dev/null | head
for f in /.t/.srec.titlelist.db.*; do [ -s "$f" ] && command -v sqlite3 >/dev/null 2>&1 && { echo "### $f"; sqlite3 -readonly "$f" "select datetime(datesec,'unixepoch','localtime'), title from tlist order by datesec desc limit 5" 2>&1; }; done
for f in /.t/.srecord.titlelist.*; do [ -s "$f" ] && { echo "### $f"; tail -5 "$f"; }; done
echo "--- newest stream recordings and where they are filed ---"
SR=$(grep -h '^streamrec=' /home/mythtv/.scripts.cfg /etc/scripts.cfg 2>/dev/null | head -1 | cut -d'"' -f2)
STF=$(grep -h '^storagef=' /home/mythtv/.scripts.cfg /etc/scripts.cfg 2>/dev/null | head -1 | cut -d'"' -f2)
SR=${SR//\$storagef/$STF}      # the config stores it as "$storagef/Stream Recordings"
echo "folder: $SR"; [ -d "$SR" ] || echo "(folder not found)"
[ -n "$SR" ] && light find "$SR" -type f \( -name '*.mkv' -o -name '*.mp4' \) -printf '%TY-%Tm-%Td %s %p\n' 2>/dev/null | sort -r | head -8
NEW=$( [ -n "$SR" ] && light find "$SR" -type f -name '*.mkv' -printf '%T@ %p\n' 2>/dev/null | sort -rn | head -1 | cut -d' ' -f2-)
if [ -n "$NEW" ] && command -v ffprobe >/dev/null 2>&1; then
  echo "--- newest file: what is inside ---"
  ffprobe -v error -show_entries format=duration,size,bit_rate:stream=codec_type,codec_name,profile,pix_fmt,width,height,r_frame_rate,avg_frame_rate,channels,channel_layout,sample_rate -of default=noprint_wrappers=1 "$NEW" 2>&1 | head -30
  if ! pgrep -f '/tmp/gsr-record|mkvfix|mkvmerge|mkclean' >/dev/null; then
    D=$(ffprobe -v error -show_entries format=duration -of csv=p=0 "$NEW" 2>/dev/null | cut -d. -f1)
    case "$D" in ''|*[!0-9]*) echo "duration missing: file was not closed properly (will not seek)";; *)
      echo "video frames stored: $(light ffprobe -v error -select_streams v:0 -count_packets -show_entries stream=nb_read_packets -of csv=p=0 "$NEW" 2>/dev/null) in $D s"
      if [ "$D" -gt 30 ]; then T0=$(date +%s%N); light ffprobe -v error -select_streams v:0 -read_intervals "$((D-15))%+#1" -show_entries packet=pts_time -of csv=p=0 "$NEW" 2>&1 | head -1; echo "jump to the last 15 s took $(( ($(date +%s%N)-T0)/1000000 )) ms"; fi;; esac
  else echo "(recorder or indexing still running: frame count and seek test skipped)"; fi
fi
echo "--- recorder logs (last lines) ---"
ls -t /.t/modbrowser*.log /.t/srecord*.log 2>/dev/null | head -3 | while read -r f; do echo "### $f"; tail -15 "$f" | sed -E 's/\(id: [^)]*\)/(id: <masked>)/; s/[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}/<email>/g; s#(https?://[^/ ?]+)[^ ]*#\1/...#g' | cut -c1-200; done   # account names and page addresses are masked

echo "--- recorder milestones in its log ---"
grep -nE "Using srec parms|GSR log|Started record|Stream Recording Started|duration: stop|'at' timeout|gsr-monitor|Indexing|No HDMI|Invalid argument" /.t/modbrowser.log 2>/dev/null | tail -40 | sed -E 's/[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}/<email>/g; s#(https?://[^/ ?]+)[^ ]*#\1/...#g' | cut -c1-220

line "6. DISPLAY, SOUND, SLEEP (matters for recording with the TV off)"
xrandr --current 2>/dev/null | grep -E ' connected|\*'
echo "screen-mode lock (set when a stream recording starts; one left after it ended stops 4K/frame-rate switching): $(ls -la --time-style=+%H:%M /tmp/.xrandrlock.* 2>/dev/null | awk '{print $6, $7}')"
echo "--- Alt+digit shortcuts (Alt+6 restarts the box; a key sent while an app holds Alt can hit them) ---"
xfconf-query -c xfce4-keyboard-shortcuts -l -v 2>/dev/null | grep -iE '<Alt>([0-9]|F[0-9])' | head -12
echo "--- earlier shutdowns (a plain 'sudo reboot' may count as unsafe and trigger a database repair) ---"
echo "unsafe shutdowns noted: $(grep -c 'not shutdown safely' /.t/ms1.log 2>/dev/null)"
tail -3 /.t/ms0.log /.t/manage-db.log 2>/dev/null | cut -c1-160
for c in /sys/class/drm/card*-*; do [ -r "$c/status" ] && echo "$(basename "$c"): $(cat "$c/status") enabled=$(cat "$c/enabled" 2>/dev/null) dpms=$(cat "$c/dpms" 2>/dev/null)"; done
echo "recorder's own display test (0 = it refuses to record): $(xrandr 2>/dev/null | grep -c -m1 ' connected ')"
xset q 2>/dev/null | grep -A3 -i 'dpms' | head -5
pactl list sinks short 2>/dev/null
pactl list sink-inputs short 2>/dev/null | head
echo "default sink: $(pactl get-default-sink 2>/dev/null)"
pactl list modules short 2>/dev/null | grep -E 'SRecord|loopback|null-sink'
pactl list sink-inputs 2>/dev/null | grep -E 'Sink Input #|Sink:|Sample Specification:|Channel Map:|application.process.(user|binary)' | head -30
grep -E '^(hdmisink|defsink)' /home/mythtv/.config/.pulseprofiles 2>/dev/null
echo "--- sound settings the recorder reads (channels, passthrough) ---"
sql "select value,data,hostname from settings where value in ('MaxChannels','AudioOutputDevice','PassThruOutputDevice','AC3PassThru','DTSPassThru','EAC3PassThru','TrueHDPassThru','DTSHDPassThru','ATMOSPassThru','AudioDefaultUpmix')" 24
echo "standby tools present: $(ls /opt/System/bin 2>/dev/null | grep -iE 'standby|stb-power|powerbutton' | tr '\n' ' ')"
systemctl list-timers --no-pager 2>/dev/null | head -8
crontab -l 2>/dev/null | grep -v '^#' | head -10

line "7. LIBRARY, RESUME POINTS (Continue / Start over)"
echo "--- the box's other player (movie-play hands it files MythTV can't index, e.g. a recording that ended on its timer) ---"
echo "Mpv: $(type -P Mpv 2>/dev/null)   mpv: $(type -P mpv 2>/dev/null)   $(grep -hE '^(speech|speechlvl)=' /home/mythtv/.scripts.cfg 2>/dev/null | tr '\n' ' ')"
MPVW=$(type -P Mpv 2>/dev/null); [ -f "$MPVW" ] && { file "$MPVW" 2>/dev/null | cut -c1-140; grep -nE '/usr/bin/mpv|^ *exec ' "$MPVW" 2>/dev/null | head -6 | cut -c1-200; }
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
[ -n "$CTLX" ] && bash "$CTLX" library 2>/dev/null | head -c 400; echo

line "8. PERMISSIONS (performance mode, server)"
echo "server runs as: $(ps -eo user:12,args | grep '[S]impleHTTPServerMMS' | awk '{print $1}' | sort -u | tr '\n' ' ')"
echo "passwordless sudo for mythtv: $(sudo -n true 2>/dev/null && echo yes || echo no)"
echo "tools: $(for t in ffmpeg ffprobe python3 wmctrl xdotool flock vainfo curl at; do command -v $t >/dev/null 2>&1 && echo -n "$t " || echo -n "[$t MISSING] "; done)"

line "9. HARDWARE (diagnostics.sh)"
for d in "$HERE/diagnostics.sh" /home/mythtv/chewbox/bin/diagnostics.sh /home/mythtv/bin/diagnostics.sh; do
  [ -f "$d" ] && { bash "$d" 2>&1; break; }
done
echo
echo "########## END ##########"
} >"$OUT" 2>&1
echo "Saved: $OUT  ($(wc -l <"$OUT") lines). Send this file back."
