#!/bin/bash
# chewbox-ctl.sh — Chew Box settings helper. Lives in /home/mythtv/chewbox/bin
# (our own folder: /home/mythtv/bin is the box's /opt/System/bin, owned by its updater).
#
# Called by the Chew Box UI (Settings tab) and the Control4 driver, always
# with one of the fixed argument lists below. Every setting it changes can be
# switched back with the same command, and "boot" re-applies saved choices
# after a reboot (braun-launch.sh runs it).
#
#   chewbox-ctl.sh status                  key=value lines (see print_status); also puts a saved
#                                          upscaler back and clears a stale screen-mode lock, unless
#                                          CHEWBOX_READONLY=1 is set (chewbox-investigate.sh does; it
#                                          also runs "rec" that way, which only reads the process list)
#   chewbox-ctl.sh upscale on|off|toggle   MythTV playback upscaler: bicubic (on) / box default (off)
#   chewbox-ctl.sh perf on|off|toggle      CPU governor: performance (on) / what it was before (off)
#   chewbox-ctl.sh thumbs                  build small poster copies in the background
#   chewbox-ctl.sh library                 video library as JSON (season/episode, length, resume point)
#   chewbox-ctl.sh startover <id>          forget the saved position of library item <id>, then play it
#   chewbox-ctl.sh play <id>               play library item <id> alone (no auto-play of the next episode)
#   chewbox-ctl.sh open <id>               play library item <id> the box's usual way
#                                          (play, open, startover answer <verb>=recording and do
#                                          nothing while a stream recording runs; each starts
#                                          player-front, which brings a video playing in a window
#                                          of its own in front of the home screen: see player_wid)
#   chewbox-ctl.sh front                   bring the Chew Box home screen in front of the MythTV menu
#                                          (front=player, and nothing raised, while such a video plays)
#   chewbox-ctl.sh mythtv                  bring MythTV's own window to the front (MythTV screens from Control4)
#   chewbox-ctl.sh rec                     stream recordings running now (recording= and rec= lines),
#                                          altplay= (a library video playing in the box's Mpv),
#                                          appopen= (an app window is open) and front= (which
#                                          window has the keyboard: app, mythtv, home, player, other)
#   chewbox-ctl.sh stop                    end a library video playing in the box's Mpv (the box's
#                                          key.stop doesn't); does nothing otherwise
#   chewbox-ctl.sh boot                    re-apply saved settings, then build thumbnails
#   chewbox-ctl.sh watch                   keep-alive loop started by braun-launch.sh (see watch_loop)
#   chewbox-ctl.sh health                  load, database pile-up and screen mode (see health); safe
#                                          while the box is overloaded
#   chewbox-ctl.sh audioshare on|off|status   sound for library films on this PipeWire box: route the
#                                          film player's HDMI device through PipeWire (see audioshare)
#   chewbox-ctl.sh glide up|down|left|right|stop   Mouse Mode: glide the pointer while an arrow is
#                                          held, until "stop" (the driver sends both; see glide)
#
# Every set command prints the full status afterwards, so callers need one request.

export PATH=/opt/System/bin:$PATH:/usr/local/bin:/usr/bin:/bin
VERSION=1.4.5
STATE=${CHEWBOX_STATE:-/home/mythtv/.chewbox}
SYSCPU=${CHEWBOX_SYSCPU:-/sys/devices/system/cpu}
THUMBS=${CHEWBOX_THUMBS:-/home/mythtv/braun/thumbs}
ARTDIR=${CHEWBOX_ARTDIR:-$(readlink -f /.t/htsrv/video-metadata 2>/dev/null)}
HTSRV=${CHEWBOX_HTSRV:-/.t/htsrv}
UI=${CHEWBOX_UI:-/home/mythtv/braun}
MAINMENU=${CHEWBOX_MAINMENU:-/opt/System/bin/mainmenu.sh}
MODBROWSER=${CHEWBOX_MODBROWSER:-/opt/System/bin/modbrowser}
ASOUNDRC=${CHEWBOX_ASOUNDRC:-/home/mythtv/.asoundrc}
BACKUP=${CHEWBOX_BACKUP:-/home/mythtv/chewbox/backup}
XLOCKDIR=${CHEWBOX_XLOCKDIR:-/tmp}
HERE=$(dirname "$(readlink -f "$0")")
LAUNCH=${CHEWBOX_LAUNCH:-$HERE/braun-launch.sh}
[ -n "${CHEWBOX_READONLY:-}" ] || mkdir -p "$STATE" 2>/dev/null

saved() { cat "$STATE/$1" 2>/dev/null || echo off; }
save()  { echo "$2" >"$STATE/$1" 2>/dev/null; }
as_root() { if [ "$(id -u)" = 0 ]; then "$@"; else sudo -n "$@"; fi; }
num() { tr -dc '0-9'; }
# Every database question goes through db(). The box's Mysql wrapper first waits, with
# no time limit, until no other query on its database is running. A connection stuck
# in the "Killed" state makes that wait endless, and every caller piles up behind it:
# on the box in Dec 2026 that reached a load of 388, and the box's command server
# (20 workers), the home screen and the Control4 driver all stopped answering.
# -f skips that wait (the database handles our few small queries alongside others);
# the timeout caps a slow answer, so the helper always finishes.
DB_SECS=${CHEWBOX_DB_SECS:-5}
db_t() { local t=$1; shift; timeout -k 1 "$t" Mysql -f "$@"; }
db() { db_t "$DB_SECS" "$@"; }

# ---------------------------------------------------------------- upscaler
# MythTV picks its video scaler from the playback profiles in the database
# (displayprofiles, value 'pref_upscale'). The box ships them all as
# 'bilinear'; 'bicubic' is MythTV's sharper GPU-shader upscaler. It only acts
# when the video is smaller than the screen (DVDs, 720p, 1080p on a 4K output)
# and is read when a video starts. Streaming apps play in Chrome and are not
# affected; the TV upscales those.
upscale_state() {
  local total other
  total=$(db -N "select count(*) from displayprofiles where value='pref_upscale'" 2>/dev/null | num)
  other=$(db -N "select count(*) from displayprofiles where value='pref_upscale' and data<>'bicubic'" 2>/dev/null | num)
  if [ -z "$total" ] || [ "$total" = 0 ]; then echo n/a
  elif [ "$other" = 0 ]; then echo on
  else echo off; fi
}

upscale_set() {
  case "$1" in
    on)
      # remember the box's own values once, so "off" can put them back exactly
      if [ ! -s "$STATE/upscale.backup" ]; then
        db -N "select profileid, data from displayprofiles where value='pref_upscale'" \
          >"$STATE/upscale.backup" 2>/dev/null
      fi
      db "update displayprofiles set data='bicubic' where value='pref_upscale'" >/dev/null 2>&1
      ;;
    off)
      # profiles the backup doesn't know (e.g. re-created by a box update) go to the stock value...
      db "update displayprofiles set data='bilinear' where value='pref_upscale' and data='bicubic'" >/dev/null 2>&1
      # ...and the ones it does know get their original value back
      if [ -s "$STATE/upscale.backup" ]; then
        while read -r id data; do
          [[ "$id" =~ ^[0-9]+$ && "$data" =~ ^[a-z0-9]+$ ]] || continue
          db "update displayprofiles set data='$data' where value='pref_upscale' and profileid=$id" >/dev/null 2>&1
        done <"$STATE/upscale.backup"
      fi
      ;;
  esac
  save upscale "$1"
}

# The box drops and re-creates the playback profiles (all 'bilinear') every
# time the MythTV frontend starts (mythconverg-vpp.sh -init, run in the
# background by modulus-startup.sh), so a saved "on" is put back whenever it
# has been lost. Cheap when the upscaler is off: no database query at all.
upscale_heal() {
  [ "$(saved upscale)" = on ] || return 0
  pgrep -f 'mythconverg-vpp.sh' >/dev/null 2>&1 && return 0   # the box is rebuilding them right now
  [ "$(upscale_state)" = off ] && upscale_set on
  return 0
}

# ------------------------------------------------------- performance mode
perf_state() {
  local f="$SYSCPU/cpu0/cpufreq/scaling_governor"
  [ -r "$f" ] || { echo n/a; return; }
  [ "$(cat "$f")" = performance ] && echo on || echo off
}

perf_set() {
  local f="$SYSCPU/cpu0/cpufreq/scaling_governor" want cur avail g ok=1
  [ -r "$f" ] || return 1
  if [ "$1" = on ]; then
    cur=$(cat "$f")
    [ "$cur" != performance ] && echo "$cur" >"$STATE/governor.prev"
    want=performance
  else
    want=$(cat "$STATE/governor.prev" 2>/dev/null)
    if [ -z "$want" ]; then
      avail=" $(cat "$SYSCPU/cpu0/cpufreq/scaling_available_governors" 2>/dev/null) "
      for g in schedutil ondemand powersave; do
        case "$avail" in *" $g "*) want=$g; break ;; esac
      done
    fi
    [ -z "$want" ] && want=powersave
  fi
  [[ "$want" =~ ^[a-z]+$ ]] || return 1
  for g in "$SYSCPU"/cpu[0-9]*/cpufreq/scaling_governor; do
    echo "$want" | as_root tee "$g" >/dev/null 2>&1 || ok=0
  done
  save perf "$1"
  [ "$ok" = 1 ] || echo "perf_error=needs-root"
}

# ------------------------------------------------------ poster thumbnails
# 360-px-wide copies of the cover art, served at /braun/thumbs/<file with / -> __>.jpg.
# The UI asks for these first and falls back to the full image.
thumbs_count() { ls "$THUMBS" 2>/dev/null | grep -c '\.jpg$'; }

thumbs_run() {
  exec 9>"$STATE/thumbs.lock"
  flock -n 9 || exit 0
  [ -n "$ARTDIR" ] && [ -d "$ARTDIR" ] || exit 0
  command -v ffmpeg >/dev/null 2>&1 || exit 0
  mkdir -p "$THUMBS" || exit 0
  find -L "$ARTDIR" -type f \( -iname '*.jpg' -o -iname '*.jpeg' -o -iname '*.png' -o -iname '*.webp' \) |
  while read -r src; do
    rel=${src#"$ARTDIR"/}
    dst="$THUMBS/${rel//\//__}.jpg"
    [ -s "$dst" ] && [ "$dst" -nt "$src" ] && continue
    ffmpeg -nostdin -loglevel error -y -i "$src" -vf "scale='min(360,iw)':-2" -q:v 5 "$dst.tmp.jpg" \
      && mv -f "$dst.tmp.jpg" "$dst"
    rm -f "$dst.tmp.jpg"
  done
}

thumbs_start() {
  nohup nice -n 19 ionice -c3 "$0" thumbs-run >/dev/null 2>&1 &
}

# ---------------------------------------------------------------- library
# The box's library rows with season/episode/subtitle, running time and the
# saved resume point, in one query, so the UI needs no per-episode requests.
# Left out: trailers (category 6, replaced by the box every month) and the
# box's "bookmark objects" (a copy of a disc's row named <disc>.bookmark:N.bm,
# made by manage-videos.sh ab). Each row also carries its category, content
# type and hash (the box's stable id; intid changes when the box rebuilds
# its database).
# Resume points live in the box's bookmarkdb table (bookmark-manage.sh), keyed
# by videometadata.hash; data is '@@@'-separated with the frame mark first and
# the frame rate seventh. The box starts 240 frames (10 s of film) before the
# mark (bookmark-manage.sh -r), so that is where "Continue from" points.
LIB_COLS="intid, ifnull(title,''), ifnull(subtitle,''), ifnull(season,0), ifnull(episode,0), ifnull(year,0), ifnull(coverfile,''), ifnull(fanart,''), ifnull(length,0), ifnull(category,0), ifnull(contenttype,''), ifnull(hash,'')"
LIB_FROM="from videometadata where ifnull(category,0)<>6 and ifnull(filename,'') not like '%.bookmark:%.bm' order by intid desc limit 3000"
LIB_BM="ifnull((select data from bookmarkdb b where b.signature=videometadata.hash and b.type='Video' limit 1),'')"

library() {
  local rows
  # the home screen waits 12 s for this answer: up to 9 s for the full list, 3 s for the plain one
  rows=$(db_t "${CHEWBOX_LIB_DB_SECS:-9}" -N "select concat_ws(char(31), $LIB_COLS, $LIB_BM) $LIB_FROM" 2>/dev/null)
  # no bookmark table yet (or other trouble): same list without resume points
  [ -n "$rows" ] || rows=$(db_t 3 -N "select concat_ws(char(31), $LIB_COLS, '') $LIB_FROM" 2>/dev/null)
  printf '%s\n' "$rows" | python3 -c '
import json, sys
def num(v):
    try:
        return float(v)
    except ValueError:
        return 0.0
# "no picture" markers of the box (manage-videos.sh): the UI draws its own tile
NOART = ("", "default", "fail1", "fail2", "fail3", "fail1fa", "fail2fa", "fail3fa")
def art(v):
    return "" if v.lower() in NOART or v.lower().startswith("no cover") else v
items = []
for line in sys.stdin:
    p = line.rstrip("\n").split("\x1f")
    if len(p) != 13 or not p[0].isdigit():
        continue
    bm = p[12].split("@@@")
    resume = 0
    if len(bm) >= 7 and num(bm[6]) > 0:
        resume = int((num(bm[0]) - 240) / num(bm[6]))
    items.append({"intid": p[0], "title": p[1], "subtitle": p[2],
                  "season": int(num(p[3])), "episode": int(num(p[4])),
                  "year": p[5], "coverfile": art(p[6]), "fanart": art(p[7]),
                  "length": int(num(p[8])), "resume": max(resume, 0),
                  "category": int(num(p[9])), "contenttype": p[10], "hash": p[11]})
json.dump({"items": items, "full": True}, sys.stdout, separators=(",", ":"))
'
}

# Start over: clear the item's saved position, then play it the way
# api://play.movies does.
# The position MythTV itself resumes from is a second copy in filemarkup
# (type 2 = bookmark), keyed by file name; bookmark-manage.sh -c leaves that
# one behind for library items, so it is removed here first. The file names
# are matched inside SQL (never pasted into the command). No table alias
# may be a lone 'v': the box's Mysql wrapper rewrites ' v ' to ' videometadata '.
# Items that match a MythTV TV recording (same title, season, episode) keep
# their position with that recording instead (movie-play syncbookmark): only
# its bookmark mark (type 2) is removed. bookmark-manage.sh -c is not used for
# them, because it deletes every mark of the recording (cut list, commercial
# flags, seek table).
# Every play by the box's player (movie-play) starts with "app -k", which closes
# the open app window. During a stream recording that is the window being
# recorded, and the recorder would go on with a closed window: so no library
# play while a recording runs. (The home screen is not an app window: it stays.)
recording_now() { pgrep -f '/tmp/gsr-record' >/dev/null 2>&1; }

startover() {
  local id="$1" hash recid
  [[ "$id" =~ ^[0-9]{1,9}$ ]] || { echo "startover=bad-id"; return 2; }
  recording_now && { echo "startover=recording"; return 0; }
  db "delete from filemarkup where type='2' and filename in (select filename from videometadata where intid=$id)" >/dev/null 2>&1
  db "delete from filemarkup where type='2' and filename in (select substring_index(substring_index(b.data,'@@@',4),'@@@',-1) from bookmarkdb b, videometadata vm where vm.intid=$id and b.signature=vm.hash and b.type='Video')" >/dev/null 2>&1
  recid=$(db -N "select recordedid from recorded where (title,season,episode) in (select title,season,episode from videometadata where intid=$id) limit 1" 2>/dev/null | head -1 | num)
  if [ -n "$recid" ]; then
    db "delete from recordedmarkup where type='2' and (chanid,starttime) in (select chanid,starttime from recorded where recordedid=$recid)" >/dev/null 2>&1
  else
    hash=$(db -N "select hash from videometadata where intid=$id" 2>/dev/null | head -1 | tr -dc 'A-Za-z0-9')
    [ -n "$hash" ] && bookmark-manage.sh -c "$hash" >/dev/null 2>&1
  fi
  nohup movie-play -i "$id" >/dev/null 2>&1 &
  player_front_start
  echo "startover=$id"
}

# Play one item and stop there. The box normally rolls on to the next episode
# of a series by itself, which would fight a playlist.
play_one() {
  local id="$1"
  [[ "$id" =~ ^[0-9]{1,9}$ ]] || { echo "play=bad-id"; return 2; }
  recording_now && { echo "play=recording"; return 0; }
  nohup movie-play -i "$id" -noautonext >/dev/null 2>&1 &
  player_front_start
  echo "play=$id"
}
# Play one item the box's usual way (a series episode rolls on to the next one,
# as the box is set up to do).
open_item() {
  local id="$1"
  [[ "$id" =~ ^[0-9]{1,9}$ ]] || { echo "open=bad-id"; return 2; }
  recording_now && { echo "open=recording"; return 0; }
  nohup movie-play -i "$id" >/dev/null 2>&1 &
  player_front_start
  echo "open=$id"
}

# After a video ends the box leaves the MythTV menu on top. -F: the exact
# title (the box has other windows with "Modulus" in their names). Never over a
# video that is still playing in its own window (see player_wid): the home
# screen would hide it and take the remote's keys ("front=player").
front() {
  export DISPLAY=${DISPLAY:-:0}
  [ -n "$(player_wid)" ] && { flog "front: asked, a video plays: left it"; echo "front=player"; return 0; }
  flog "front: asked, home screen brought in front"
  wmctrl -F -a "Modulus" >/dev/null 2>&1 && echo "front=ok" || echo "front=failed"
}

# ------------------------------------------- a library video's own window
# movie-play plays a library video in MythTV's own player only when it is a TV
# recording (.ts) or an episode in the Series or Stream Recordings folders
# (.mkv), and brings MythTV in front itself for those. Everything else (films,
# and shows kept in other folders, such as Twin Peaks) plays in mythavtest, or in
# Mpv, in a window of its own: movie-play shows that window ("unhiding playback
# window") but never gives it the keyboard. The home screen is a full-screen
# window, and the box's window manager keeps the full-screen window that has the
# keyboard above all others. Seen on the box with Twin Peaks: the sound played,
# the home screen stayed in front, and the remote's keys went to the home screen.
# Giving the player's window the keyboard (wmctrl -a) brings it in front and
# sends the keys to it. Only taken from the home screen, MythTV's menu or the
# bare desktop: one of the box's dialogs that has the keyboard keeps it.
PF_TRIES=${CHEWBOX_PF_TRIES:-240}     # looks, one every PF_SECS: 2 minutes
PF_SECS=${CHEWBOX_PF_SECS:-0.5}
PF_HOLD=${CHEWBOX_PF_HOLD:-20}        # done once the player has kept the keyboard this many looks
PF_MAX=${CHEWBOX_PF_MAX:-10}          # brought forward at most this often per play
# mythavtest, or Mpv started for a video (not the box's animations, sounds or a
# background encode: see altplay_now)
player_pids() {
  ps -ww -eo pid=,args= 2>/dev/null | awk '
    $2 ~ /(^|\/)mythavtest$/ { print $1; next }
    $2 ~ /(^|\/)mpv$/ && $0 !~ /\/opt\/System\/animations|\/opt\/System\/sounds\/|h264_qsv/ { print $1 }'
}
# its window (wmctrl -lp: id, desktop, process, host, title); by title when the
# window names no process: the box itself finds mythavtest's window by its title
player_wid() {
  local pids
  pids=$(player_pids | tr '\n' ' ')
  [ -n "$pids" ] || return 0
  timeout 3 wmctrl -lp 2>/dev/null | awk -v pids=" $pids" '
    { t = $0; sub(/^[^ ]+ +[^ ]+ +[^ ]+ +[^ ]+ +/, "", t) }
    index(pids, " " $3 " ") { print $1; found = 1; exit }
    t == "mythavtest" && m == "" { m = $1 }
    END { if (!found && m != "") print m }'
}
# Started with every library play (open, play, startover); one copy runs, and a
# new play while it runs starts its count again.
player_front_start() {
  touch "$STATE/playerfront.again" 2>/dev/null
  (setsid nohup bash "$(readlink -f "$0")" player-front 8>&- 9>&- >/dev/null 2>&1 &)
}
# What the window fixes saw and did, for when a video still plays behind the
# home screen: $STATE/front.log, a line per change, the last 300 kept.
FRONT_LOG="$STATE/front.log"
flog() {
  printf '%s %s\n' "$(date +%H:%M:%S.%N | cut -c1-10)" "$*" >>"$FRONT_LOG" 2>/dev/null
  if [ "$(wc -l <"$FRONT_LOG" 2>/dev/null || echo 0)" -gt 400 ]; then
    tail -n 300 "$FRONT_LOG" >"$FRONT_LOG.tmp" 2>/dev/null && mv -f "$FRONT_LOG.tmp" "$FRONT_LOG"
  fi
}
player_front_watch() {
  exec 9>"$STATE/playerfront.lock"
  flock -n 9 || exit 0
  export DISPLAY=${DISPLAY:-:0}
  local i=0 acts=0 held=0 seen=0 w a an last="" now rc
  flog "player-front: watching (players: $(player_pids | tr '\n' ' '))"
  while [ "$i" -lt "$PF_TRIES" ]; do
    sleep "$PF_SECS"; i=$((i + 1))
    if [ -e "$STATE/playerfront.again" ]; then
      rm -f "$STATE/playerfront.again"; i=0 acts=0 held=0 seen=0
      flog "player-front: another play, watching again"
    fi
    w=$(player_wid)
    if [[ ! "$w" =~ ^0x[0-9a-fA-F]+$ ]]; then
      if [ "$seen" = 1 ] && [ -z "$(player_pids)" ]; then flog "player-front: the video ended"; break; fi
      now="no player window (players: $(player_pids | tr '\n' ' '))"
      [ "$now" != "$last" ] && flog "player-front: $now"; last=$now
      continue
    fi
    seen=1
    a=$(timeout 3 xdotool getactivewindow 2>/dev/null)
    an=$(timeout 3 xdotool getactivewindow getwindowname 2>/dev/null)
    now="player $w; keyboard: ${a:-?} \"$an\""
    [ "$now" != "$last" ] && flog "player-front: $now"; last=$now
    if [ -n "$a" ] && [ "$((w))" = "$a" ]; then
      held=$((held + 1)); [ "$held" -ge "$PF_HOLD" ] && { flog "player-front: the player has the keyboard, done"; break; }
      continue
    fi
    held=0
    case "$an" in ""|Modulus|"MythTV Frontend"|Desktop) ;; *) continue ;; esac
    [ "$acts" -lt "$PF_MAX" ] || continue
    timeout 3 wmctrl -i -a "$w" >/dev/null 2>&1; rc=$?; acts=$((acts + 1))
    flog "player-front: gave $w the keyboard (try $acts, wmctrl rc $rc)"
  done
  [ "$i" -ge "$PF_TRIES" ] && flog "player-front: stopped looking"
  rm -f "$STATE/playerfront.again"
}
# The keep-alive loop's look (plays the helper didn't start: the driver's, the
# box's own): the home screen over a player's window gives it the keyboard back,
# once per window, so a home screen brought up on purpose stays.
player_cover_fix() {
  local w
  w=$(player_wid)
  [[ "$w" =~ ^0x[0-9a-fA-F]+$ ]] || { PLAYER_LAST=""; return 0; }
  [ "$w" = "${PLAYER_LAST:-}" ] && return 0
  [ "$(timeout 3 xdotool getactivewindow getwindowname 2>/dev/null)" = Modulus ] || return 0
  PLAYER_LAST=$w
  timeout 3 wmctrl -i -a "$w" >/dev/null 2>&1
  flog "watch: home screen over player $w, gave it the keyboard"
  return 0
}
# ------------------------------------------------------------ Mouse Mode glide
# A held arrow in the driver's Mouse Mode. The box's own pointer requests
# (mouse.up4x and the like) jump 10 to 80 px each, one web request at a time, so
# a held arrow moved the pointer in visible hops. "glide <direction>" starts one
# xdotool that moves the pointer a few pixels every 16 ms (about 60 times a
# second), slowly at first so a short hold stays precise, then up to about
# 1400 px a second; "glide stop" (the arrow let go) ends it at once. It ends by
# itself after GLIDE_FRAMES steps (6 s) should the "stop" never come. X keeps
# the pointer on the screen.
GLIDE_FRAMES=${CHEWBOX_GLIDE_FRAMES:-375}
GLIDE_FRAME=${CHEWBOX_GLIDE_FRAME:-0.016}
GLIDE_PID="$STATE/glide.pid"
glide_stop() {
  local p
  p=$(cat "$GLIDE_PID" 2>/dev/null)
  rm -f "$GLIDE_PID"
  [[ "$p" =~ ^[0-9]+$ ]] || return 0
  # only our own xdotool: the number may belong to another program by now
  [ "$(cat "/proc/$p/comm" 2>/dev/null)" = xdotool ] && kill "$p" 2>/dev/null
  return 0
}
glide() {
  local dx=0 dy=0 i step args=()
  case "$1" in
    up) dy=-1 ;;
    down) dy=1 ;;
    left) dx=-1 ;;
    right) dx=1 ;;
    stop) glide_stop; echo "glide=stop"; return 0 ;;
    *) echo "glide=bad-direction"; return 2 ;;
  esac
  glide_stop
  # 3 px a step for the first 10 (160 ms), then faster over a second, to 22
  for ((i = 0; i < GLIDE_FRAMES; i++)); do
    if [ "$i" -lt 10 ]; then step=3
    elif [ "$i" -lt 70 ]; then step=$((3 + (i - 10) * 19 / 60))
    else step=22
    fi
    args+=(mousemove_relative -- $((dx * step)) $((dy * step)) sleep "$GLIDE_FRAME")
  done
  DISPLAY=${DISPLAY:-:0} setsid xdotool "${args[@]}" 8>&- 9>&- </dev/null >/dev/null 2>&1 &
  echo $! >"$GLIDE_PID"
  echo "glide=$1"
}

mythtv_front() {
  DISPLAY=${DISPLAY:-:0} wmctrl -F -a "MythTV Frontend" >/dev/null 2>&1 && echo "mythtv=ok" || echo "mythtv=failed"
}

# ------------------------------------------------------ stream recordings
# A stream recording is one process pair started by the box's modbrowser:
#   timeout <minutes>m /tmp/gsr-record.<App><n> -w <window> ... -o <file> -a SRecord<App><n>.monitor
# The box's own status line (state.playback "App Recording:") is not reliable
# (it remembers apps that recorded earlier, names only one app, and forgets a
# recording whose app window was closed), so the process list is the answer.
#   recording=<App>:<n>[,<App>:<n>...]   empty when nothing records
#   rec=<App>:<n>|<seconds running>|<length>|<file name without .mkv>   one per recording
#   appopen=1   an app window (or the web browser) is open. The box's status line
#               says so too, until MythTV's music player has played: from then on
#               it reports every "stopped" line as "Playback is stopped (MFE)",
#               an app that is open (and recording) included.
#   front=...   which window has the keyboard (see front_now). When a recording
#               starts, the box puts MythTV in front and the recorded app behind
#               it, so "appopen=1" alone doesn't mean the app is on screen.
rec_lines() {
  local et a1 dur prog rest name app idx file list=""
  while read -r et a1 dur prog rest; do
    case "$a1" in timeout|*/timeout) ;; *) continue ;; esac
    case "$prog" in /tmp/gsr-record.?*) ;; *) continue ;; esac
    name=${prog#/tmp/gsr-record.}
    [[ "$name" =~ ^(.*[^0-9])([0-9]+)$ ]] || continue
    app=${BASH_REMATCH[1]}; idx=${BASH_REMATCH[2]}
    [[ "$app" =~ ^[A-Za-z0-9+_.-]+$ ]] || continue
    file=""
    case "$rest" in *" -o "*" -a SRecord"*) file=${rest#* -o }; file=${file% -a SRecord*} ;; esac
    file=${file##*/}; file=${file%.mkv}
    list="$list${list:+,}$app:$idx"
    echo "rec=$app:$idx|${et//[^0-9]/}|${dur//[^0-9.a-z]/}|$file"
  done < <(ps -ww -eo etimes=,args= 2>/dev/null)
  echo "recording=$list"
  if altplay_now; then echo "altplay=1"; else echo "altplay=0"; fi
  if pgrep -f '/tmp/chrome\.' >/dev/null 2>&1; then echo "appopen=1"; else echo "appopen=0"; fi
  echo "front=$(front_now)"
}

# The window that has the keyboard now. The box's server sends every remote key
# with xdotool, so keys reach this window. When a stream recording starts (its
# Record dialogs), the box brings MythTV to the front, moves the recorded app
# behind it, and its app launcher exits: from then on keys reach MythTV, not
# the app being recorded (seen on the box: "MythTV Frontend" in front, at its
# list of apps, while the "Netflix0 - Google Chrome" window recorded).
#   app      a streaming app or the web browser: "<name> - Google Chrome"
#   mythtv   "MythTV Frontend"
#   home     the Chew Box home screen: "Modulus"
#   player   MythTV's video player (mythavtest) or the box's Mpv
#   other    anything else (the box's dialogs and messages)
#   (empty)  no answer from the X server
front_now() {
  local w
  w=$(DISPLAY=${DISPLAY:-:0} timeout 3 xdotool getactivewindow getwindowname 2>/dev/null) || return 0
  case "$w" in
    "") ;;
    "MythTV Frontend") echo mythtv ;;
    Modulus) echo home ;;
    *" - Google Chrome") echo app ;;
    mythavtest|mpv|*" - mpv") echo player ;;
    *) echo other ;;
  esac
}

# ------------------------------------------------- the box's other player
# movie-play hands an .mkv file with no index ("Non-indexed MKV file") to the
# box's other player, Mpv, instead of its main player (mythavtest). Stream
# recordings are such files while they are still being written, until the box
# has indexed them in the background after their timer ended (seen on the box:
# done within 5 minutes, the finished one then played in mythavtest), and for good
# when the recorder was cut off (a MythTV restart, a closed window). The box's
# status line can report an Mpv playback as stopped, and its Stop request
# (key.stop) only ends MythTV and mythavtest. "movie-play -k" is the box's own
# stop for both.
#   altplay=1   (in "rec") a library video plays in Mpv now, movie-play waiting on it
# Left out: the box's animations and an Mpv encoding in the background (h264_qsv),
# as the box's own status script does, the short sound Mpv plays before the box
# speaks a title (movie-play does that before its main player starts), and Mpv
# not started by movie-play (trailers).
altplay_now() {
  local et a1 a2 rest mp=0 mpv=0 mav=0
  while read -r et a1 a2 rest; do
    case "$a1" in
      */mythavtest|mythavtest) mav=1 ;;
      */mpv|mpv) case "$a2 $rest" in */opt/System/animations*|*/opt/System/sounds/*|*h264_qsv*) ;; *) mpv=1 ;; esac ;;
      */movie-play|movie-play) case "$a2" in -k|stop|0) ;; *) mp=1 ;; esac ;;
      *bash|*/sh|sh) case "$a2" in */movie-play|movie-play) case "${rest%% *}" in -k|stop|0) ;; *) mp=1 ;; esac ;; esac ;;
    esac
  done < <(ps -ww -eo etimes=,args= 2>/dev/null)
  [ "$mp$mpv$mav" = 110 ]
}
# The driver sends this with every Stop (next to the box's key.stop): it ends a
# library video playing in Mpv, and does nothing otherwise. movie-play's exit
# then brings the MythTV menu in front (after switching back to 1080p, in the
# background); the box's status line never showed this video playing, so
# nothing would notice it ended: once movie-play and that switch are done, the
# home screen comes back in front, as after any other video. If they are still
# running after the wait, it is left alone (something else is going on).
STOP_WAIT=${CHEWBOX_STOP_WAIT:-30}    # half-seconds
stop_alt() {
  if altplay_now; then
    ( trap '' HUP
      movie-play -k
      i=0
      while [ "$i" -lt "$STOP_WAIT" ] && pgrep -f '/movie-play|/xres -lock' >/dev/null 2>&1; do
        sleep 0.5; i=$((i + 1))
      done
      sleep 1
      pgrep -f '/movie-play|/xres -lock' >/dev/null 2>&1 || front ) >/dev/null 2>&1 &
    echo "stop=alt"
  else
    echo "stop=none"
  fi
}

# key.home / play.stop run the box's mainmenu.sh. Stock, that script closes
# every Chrome window, the home screen included (older version, "chrome -k"),
# or leaves MythTV in front of it (newer, "chrome -k live"); it needs the
# Braun hook (apply-braun-hook.sh knows both).
homehook_state() {
  [ -r "$MAINMENU" ] || { echo n/a; return; }
  grep -qi 'braun' "$MAINMENU" && echo yes || echo no
}
# The arrow keys move a highlight between links and buttons in the streaming apps once
# apply-appnav.sh has added Chrome's spatial navigation to the box's app launcher (modbrowser).
appnav_state() {
  [ -r "$MODBROWSER" ] || { echo n/a; return; }
  grep -q 'CHEWBOX-APPNAV' "$MODBROWSER" && echo yes || echo no
}

# ---------------------------------------------------------------- audioshare
# Sound for library films and shows outside the Series folder. The box's film player
# (the mythavtest wrapper) opens the HDMI sound device "hdmi:CARD=PCH,DEV=0" directly,
# the way it did with PulseAudio (which it paused first). This box runs PipeWire, which
# keeps that device open, so the direct open fails ("Device or resource busy") and the
# player shows "audio not configured" and plays mute. Everything else (the apps,
# MythTV's own player) goes through PipeWire. "audioshare on" writes a block to
# ~/.asoundrc that sends that device name through PipeWire too (the pipewire ALSA
# plugin, present on the box). Passthrough is off in the box's database and the Just Add
# Power link takes 2-channel PCM only, so nothing is lost. Nothing of the box is edited;
# any other content of ~/.asoundrc is kept (a copy goes to the backup folder first).
AS_BEGIN='# CHEWBOX-AUDIOSHARE begin (chewbox-ctl.sh audioshare on; remove with: audioshare off)'
AS_END='# CHEWBOX-AUDIOSHARE end'
audioshare_block() {
  cat <<EOF2
$AS_BEGIN
# The box's film player opens "hdmi:CARD=PCH,DEV=0" directly, but PipeWire holds that
# HDMI device, so the open fails and the player plays mute. This sends that device
# name through PipeWire instead, as Netflix and MythTV's own player already go.
pcm.!hdmi {
  @args [ CARD DEV AES0 AES1 AES2 AES3 ]
  @args.CARD { type string default "PCH" }
  @args.DEV { type integer default 0 }
  @args.AES0 { type string default "" }
  @args.AES1 { type string default "" }
  @args.AES2 { type string default "" }
  @args.AES3 { type string default "" }
  type pipewire
  hint { show on description "HDMI through PipeWire (Chew Box)" }
}
$AS_END
EOF2
}
audioshare_state() {
  [ -e "$ASOUNDRC" ] || { echo no; return; }
  grep -q 'CHEWBOX-AUDIOSHARE begin' "$ASOUNDRC" 2>/dev/null && echo yes || echo no
}
audioshare_strip() {   # the file without our block, on stdout
  [ -e "$ASOUNDRC" ] || return 0
  awk '/CHEWBOX-AUDIOSHARE begin/ { skip = 1 } !skip { print } /CHEWBOX-AUDIOSHARE end/ { skip = 0 }' "$ASOUNDRC"
}
audioshare() {
  local tmp rest
  case "$1" in
    on)
      # Withdrawn (6 Dec 2026): PipeWire itself opens its HDMI sink by the name "hdmi:...",
      # reads this same ~/.asoundrc and is sent back to itself; the sound server then hangs
      # (pactl and every player with sound stall). Only "off" remains, to remove the block.
      echo "audioshare=withdrawn"; return 1
      if [ -e "$ASOUNDRC" ] && [ "$(audioshare_state)" = no ]; then
        mkdir -p "$BACKUP" 2>/dev/null
        cp -p "$ASOUNDRC" "$BACKUP/asoundrc.$(date +%Y%m%d-%H%M%S)" 2>/dev/null || { echo "audioshare=failed"; return 1; }
      fi
      tmp=$(mktemp "${ASOUNDRC}.XXXXXX") || { echo "audioshare=failed"; return 1; }
      { audioshare_strip; audioshare_block; } >"$tmp" && mv -f "$tmp" "$ASOUNDRC" || { rm -f "$tmp"; echo "audioshare=failed"; return 1; }
      ;;
    off)
      if [ -e "$ASOUNDRC" ]; then
        rest=$(audioshare_strip)
        if [ -z "$(printf '%s' "$rest" | tr -d '[:space:]')" ]; then rm -f "$ASOUNDRC"
        else printf '%s\n' "$rest" >"$ASOUNDRC"; fi
      fi
      ;;
    ""|status) ;;
    *) echo "audioshare=bad-argument"; return 2 ;;
  esac
  echo "audioshare=$(audioshare_state)"
}

# ---------------------------------------------------------------- health
# A quick look at what took the box down in Dec 2026, safe to run while the box is
# overloaded: it reads only /proc, asks the database one question without the
# wrapper's wait (3 s at most) and asks X for the screen mode (3 s at most).
#   load=<1-minute load>  dbwaiting=<Mysql calls waiting>  dbkilled=<connections stuck
#   as "Killed" (? = no answer)>  screen=<mode@rate now, ? = no answer>
# A healthy box: a load of a few, dbwaiting 0-2, dbkilled 0, screen 1920x1080@60.00.
health() {
  local l1 rest n=0 f c k r
  read -r l1 rest </proc/loadavg
  echo "load=${l1:-?}"
  for f in /proc/[0-9]*/comm; do
    { read -r c <"$f"; } 2>/dev/null || continue
    [ "$c" = Mysql ] && n=$((n + 1))
  done
  echo "dbwaiting=$n"
  k=$(db_t 3 -N "select count(*) from information_schema.processlist where command='Killed'" 2>/dev/null | num)
  echo "dbkilled=${k:-?}"
  r=$(DISPLAY=${DISPLAY:-:0} timeout -k 1 3 xrandr 2>/dev/null |
      awk '/\*/ { for (i = 2; i <= NF; i++) if ($i ~ /\*/) { gsub(/[*+]/, "", $i); print $1 "@" $i; exit } }')
  echo "screen=${r:-?}"
}

print_status() {
  echo "version=$VERSION"
  echo "upscale=$(upscale_state)"
  echo "perf=$(perf_state)"
  echo "thumbs=$(thumbs_count)"
  echo "homehook=$(homehook_state)"
  echo "appnav=$(appnav_state)"
  echo "audioshare=$(audioshare_state)"
  rec_lines | grep '^recording='
}

# --------------------------------------------------------- keep-alive loop
# Started (once) by braun-launch.sh. Every 10 s:
#  - re-creates the /braun link: the box's web server empties its folder
#    (/.t/htsrv) every time it restarts, which happens outside boot too
#    (network reconnect, Alt+8, service restarts);
#  - when a new MythTV window appears (late at boot, or MythTV restarted by
#    itself or from Control4) and covers the home screen while nothing plays
#    (see idle: MythTV at its main menu), brings the home screen back in
#    front, once;
#  - if the home screen (its Chrome) was closed by something (Home on a box
#    without the hook, one of the box's tools that closes every Chrome, a
#    crash) and nothing plays (idle), starts it again: at most once in 5 minutes, not
#    before it ever ran (braun-launch.sh starts it at login), and never while
#    ~/.chewbox/kiosk-off exists (touch that file to keep it closed on purpose);
#  - every minute, removes a screen-mode lock a finished recording left behind (see xlock_fix);
#  - every 2 minutes, puts a saved upscaler "on" back after the box reset it;
#  - every 10 minutes, if the Home hook was added with apply-braun-hook.sh and a
#    box update has since brought back a stock mainmenu.sh, adds it again (that
#    script only edits a stock copy it recognises, and saves it first); the same for the
#    arrow-key highlight in apps (apply-appnav.sh, the box's modbrowser).
link_ok() { [ "$(readlink "$HTSRV/braun" 2>/dev/null)" = "$UI" ]; }
link_fix() { [ -d "$HTSRV" ] && [ -d "$UI" ] && ! link_ok && ln -sfn "$UI" "$HTSRV/braun" 2>/dev/null; return 0; }
mfe_wid() { wmctrl -l 2>/dev/null | awk '{ t=$0; sub(/^[^ ]+ +[^ ]+ +[^ ]+ +/, "", t) } t == "MythTV Frontend" { print $1; exit }'; }
playing() { pgrep -f '/tmp/chrome\.|/tmp/gsr-record|/usr/bin/mythavtest|/usr/bin/mpv' >/dev/null 2>&1; }
mfe_cover_fix() {
  local w
  w=$(mfe_wid)
  if [ -n "$w" ] && [ "$w" != "$MFE_LAST" ]; then
    # a MythTV window that was there when the loop started is not news
    [ "$MFE_LAST" != "(start)" ] && MFE_PENDING=8      # look for ~80 s: MythTV draws its menu late
  fi
  MFE_LAST=$w
  [ "${MFE_PENDING:-0}" -gt 0 ] || return 0
  MFE_PENDING=$((MFE_PENDING - 1))
  [ "$(xdotool getactivewindow getwindowname 2>/dev/null)" = "MythTV Frontend" ] || return 0
  playing && { MFE_PENDING=0; return 0; }
  pgrep -f 'user-data-dir=.*braun-kiosk' >/dev/null 2>&1 || return 0
  # not over MythTV's own player, its music, or one of its screens in use
  # (asked again on the next round while the window is new)
  idle || return 0
  wmctrl -F -a "Modulus" >/dev/null 2>&1 && MFE_PENDING=0
  flog "watch: new MythTV window $w at its menu, nothing playing: home screen brought in front"
  return 0
}
kiosk_up() { pgrep -f 'user-data-dir=.*braun-kiosk' >/dev/null 2>&1; }
# Nothing the home screen would cover: no app, recording or video player, the
# box itself says nothing plays (MythTV's own player, music), and MythTV is at
# its main menu (where Home leaves it), not in one of its screens being used.
idle() {
  playing && return 1
  case "$(timeout 4 playback-stat.sh 2>/dev/null)" in
    "Playback is stopped"|"Playback is stopped (MFE)") ;;
    *) return 1 ;;
  esac
  pgrep -f '^/usr/bin/mythfrontend' >/dev/null 2>&1 || return 0
  [ "$(timeout 4 MFElocation 2>/dev/null | tr -d '[:space:]')" = mainmenu ]
}
kiosk_fix() {
  if kiosk_up; then KIOSK_SEEN=1 KIOSK_MISS=0; return 0; fi
  [ "$KIOSK_SEEN" = 1 ] || return 0
  [ -e "$STATE/kiosk-off" ] && return 0
  KIOSK_MISS=$((KIOSK_MISS + 1))
  [ "$KIOSK_MISS" -ge 2 ] || return 0
  local now; now=$(date +%s)
  [ $((now - KIOSK_LAST)) -ge 300 ] || return 0
  idle || return 0
  KIOSK_LAST=$now KIOSK_MISS=0
  # fd 8 is this loop's lock: the new Chrome must not hold it
  (setsid nohup "$LAUNCH" 8>&- >/dev/null 2>&1 &)
  return 0
}

# The box locks the screen mode when a stream recording starts (modbrowser runs
# "xres -lock 1": /tmp/.xrandrlock.<display>), so a video can't change it while
# the recorder runs. The app's launcher removes it when it closes, if no recorder
# runs then. But a recording started with the box's Record dialogs outlives its
# launcher, and one that ends on its timer leaves the lock behind for good: the
# box's own clean-up of an old lock (xres) only acts when no Chrome runs at all,
# and the home screen always is one. Library videos would then no longer switch
# to 4K or to their frame rate. Same rule as the launcher here: a lock older than
# a minute goes once no recorder runs.
xlock_fix() {
  local f
  for f in "$XLOCKDIR"/.xrandrlock.*; do
    [ -f "$f" ] || continue
    [ -n "$(find "$f" -mmin +1 2>/dev/null)" ] || continue
    recording_now && return 0
    rm -f "$f" 2>/dev/null || as_root rm -f "$f" >/dev/null 2>&1
  done
  return 0
}

watch_loop() {
  exec 8>"$STATE/watch.lock"
  flock -n 8 || exit 0
  export DISPLAY=${DISPLAY:-:0}
  local n=0
  MFE_LAST=${CHEWBOX_MFE_LAST-"(start)"} MFE_PENDING=0
  KIOSK_SEEN=${CHEWBOX_KIOSK_SEEN:-0} KIOSK_MISS=0 KIOSK_LAST=0
  while :; do
    link_fix
    mfe_cover_fix
    player_cover_fix
    kiosk_fix
    [ $((n % 6)) = 0 ] && xlock_fix
    [ $((n % 12)) = 0 ] && upscale_heal
    if [ $((n % 60)) = 0 ] && [ "$(saved homehook)" = on ] && [ "$(homehook_state)" = no ]; then
      bash "$HERE/apply-braun-hook.sh" --quiet "$MAINMENU" >/dev/null 2>&1
    fi
    if [ $((n % 60)) = 0 ] && [ "$(saved appnav)" = on ] && [ "$(appnav_state)" = no ]; then
      bash "$HERE/apply-appnav.sh" --quiet "$MODBROWSER" >/dev/null 2>&1
    fi
    n=$((n + 1))
    sleep "${CHEWBOX_WATCH_SECS:-10}"
  done
}

toggle_of() { [ "$1" = on ] && echo off || echo on; }

case "$1 $2" in
  "status ")         [ -n "${CHEWBOX_READONLY:-}" ] || { upscale_heal; xlock_fix; }; print_status ;;
  "upscale on"|"upscale off")   upscale_set "$2"; print_status ;;
  "upscale toggle")  upscale_set "$(toggle_of "$(upscale_state)")"; print_status ;;
  "perf on"|"perf off")         perf_set "$2"; print_status ;;
  "perf toggle")     perf_set "$(toggle_of "$(perf_state)")"; print_status ;;
  "thumbs ")         thumbs_start; echo "thumbs_build=started"; print_status ;;
  "thumbs-run ")     thumbs_run ;;
  "library ")        library ;;
  "startover "*)     startover "$2" ;;
  "play "*)          play_one "$2" ;;
  "open "*)          open_item "$2" ;;
  "front ")          front ;;
  "player-front ")   player_front_watch ;;
  "mythtv ")         mythtv_front ;;
  "rec ")            rec_lines ;;
  "stop ")           stop_alt ;;
  "watch ")          watch_loop ;;
  "health ")         health ;;
  "audioshare "*)    audioshare "$2" ;;
  "glide "*)         glide "$2" ;;
  "boot ")
    link_fix
    xlock_fix
    [ "$(saved upscale)" = on ] && upscale_set on
    [ "$(saved perf)" = on ] && perf_set on
    thumbs_start
    print_status ;;
  *)
    echo "usage: $(basename "$0") status | upscale on|off|toggle | perf on|off|toggle | thumbs | library | startover <id> | play <id> | open <id> | front | mythtv | rec | stop | boot | watch | health | audioshare on|off|status | glide up|down|left|right|stop" >&2
    exit 2 ;;
esac
