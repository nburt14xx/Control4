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
#   chewbox-ctl.sh open <id>               play library item <id> the usual way (a show's next episodes follow)
#                                          (play, open, startover use the Chew Box player, mpv: see
#                                          "the Chew Box player"; the box's player with "player off")
#                                          (play, open, startover answer <verb>=recording and do
#                                          nothing while a stream recording runs; each starts
#                                          player-front, which brings a video playing in a window
#                                          of its own in front of the home screen: see player_wid)
#   chewbox-ctl.sh front                   bring the Chew Box home screen in front of the MythTV menu
#                                          (front=player, and nothing raised, while such a video plays)
#   chewbox-ctl.sh mythtv                  bring MythTV's own window to the front (MythTV screens from Control4)
#   chewbox-ctl.sh rec                     stream recordings running now (recording= and rec= lines),
#                                          altplay= (a library video playing in the Chew Box player or
#                                          the box's Mpv), cbplay= (the Chew Box player: playing, paused,
#                                          busy while it gets ready or saves, empty when not running),
#                                          appopen= (an app window is open) and front= (which
#                                          window has the keyboard: app, mythtv, home, player, other)
#   chewbox-ctl.sh stop                    end a library video playing in the Chew Box player or the box's
#                                          Mpv (the box's key.stop ends neither); does nothing otherwise
#   chewbox-ctl.sh player on|off|toggle|status   the Chew Box player for library plays (on, the default),
#                                          or the box's player (off): cbplayer=on|off|n/a (n/a: no mpv)
#   chewbox-ctl.sh player stop             end the Chew Box player only (stop=chewbox|none); the driver
#                                          sends it before opening an app or a MythTV screen, so the
#                                          home screen is not brought back over that
#   chewbox-ctl.sh player play|pause       set the Chew Box player playing or paused, whatever it was
#                                          (play=chewbox|none, pause=chewbox|none): Control4's Play and
#                                          Pause (the box's own key is one toggle)
#   chewbox-ctl.sh player check            what the box has for it (mpv, sound, screen) and its last log lines
#   chewbox-ctl.sh boot                    re-apply saved settings, then build thumbnails
#   chewbox-ctl.sh watch                   keep-alive loop started by braun-launch.sh (see watch_loop)
#   chewbox-ctl.sh health                  load, database pile-up and screen mode (see health); safe
#                                          while the box is overloaded
#   chewbox-ctl.sh audioshare off|status   removes the withdrawn sound fix of 1.4.4 (see audioshare)
#   chewbox-ctl.sh glide up|down|left|right|stop   Mouse Mode: glide the pointer while an arrow is
#                                          held, until "stop" (the driver sends both; see glide)
#
# Every set command prints the full status afterwards, so callers need one request.

export PATH=/opt/System/bin:$PATH:/usr/local/bin:/usr/bin:/bin
VERSION=1.5.0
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
# A saved position is in up to three places, each cleared here:
#  - the box's bookmark rows (bookmarkdb, keyed by the item's hash), every type;
#  - MythTV's own copy for the file (filemarkup, type 2 = bookmark), keyed by the
#    file's name: by videometadata.filename and by the name the box's row gives;
#  - for a show that is a MythTV TV recording, the recording's bookmark mark
#    (recordedmarkup type 2; never its other marks: cut list, commercial flags, seek
#    table). The recording is the one whose file this is (recorded.basename: the
#    library's copy is a link to it, as the box's manage-recordings.sh finds it), and
#    the one the box's player takes it for (movie-play syncbookmark: same title,
#    season and episode) when that is numbered and only one recording matches.
# The box's own clear (bookmark-manage.sh -c) is not used: it takes the bookmark type
# from the file's folder and gives up outside the folders it knows (leaving the row,
# and the item in Continue Watching), and it deletes every mark of a recording it
# matches by title alone. Names reach SQL only from the database or as hex. No table
# alias may be a lone 'v': the box's Mysql wrapper rewrites ' v ' to ' videometadata '.
# Every play by the box's player (movie-play) starts with "app -k", which closes
# the open app window. During a stream recording that is the window being
# recorded, and the recorder would go on with a closed window: so no library
# play while a recording runs. (The home screen is not an app window: it stays.)
recording_now() { pgrep -f '/tmp/gsr-record' >/dev/null 2>&1; }

# (forget_position is also how the Chew Box player clears a video watched to its end;
# $2: the file played, when known. Not 0: the database did not take every step.)
forget_position() {
  local id="$1" path=${2:-} f hb rc=0
  db "delete from filemarkup where type='2' and filename in (select filename from videometadata where intid=$id)" >/dev/null 2>&1 || rc=1
  db "delete from filemarkup where type='2' and filename in (select substring_index(substring_index(b.data,'@@@',4),'@@@',-1) from bookmarkdb b, videometadata vm where vm.intid=$id and b.signature=vm.hash and b.type='Video')" >/dev/null 2>&1 || rc=1
  if [ -z "$path" ]; then
    f=$(db -N "select ifnull(filename,'') from videometadata where intid=$id" 2>/dev/null | head -1)
    path=$(item_path "$f")
  fi
  if [ -n "$path" ]; then
    hb=$(hexof "${path##*/}")
    db "delete from recordedmarkup where type='2' and (chanid,starttime) in (select chanid,starttime from recorded where basename=x'$hb')" >/dev/null 2>&1 || rc=1
  fi
  db "delete from recordedmarkup where type='2' and (chanid,starttime) in (select chanid,starttime from recorded where recordedid=(select min(rr.recordedid) from recorded rr, videometadata vm where vm.intid=$id and (vm.season>0 or vm.episode>0) and rr.title=vm.title and rr.season=vm.season and rr.episode=vm.episode having count(*)=1))" >/dev/null 2>&1 || rc=1
  db "delete from bookmarkdb where signature in (select hash from videometadata where intid=$id)" >/dev/null 2>&1 || rc=1
  return "$rc"
}
startover() {
  local id="$1"
  [[ "$id" =~ ^[0-9]{1,9}$ ]] || { echo "startover=bad-id"; return 2; }
  recording_now && { echo "startover=recording"; return 0; }
  forget_position "$id"
  if cb_use; then player_start startover "$id" next start; return 0; fi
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
  if cb_use; then player_start play "$id" one resume; return 0; fi
  nohup movie-play -i "$id" -noautonext >/dev/null 2>&1 &
  player_front_start
  echo "play=$id"
}
# Play one item the usual way (a series episode rolls on to the next one, as the
# box is set up to do; the Chew Box player queues the show's following episodes).
open_item() {
  local id="$1"
  [[ "$id" =~ ^[0-9]{1,9}$ ]] || { echo "open=bad-id"; return 2; }
  recording_now && { echo "open=recording"; return 0; }
  if cb_use; then player_start open "$id" next resume; return 0; fi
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
  if altplay_now || cbplay_now; then echo "altplay=1"; else echo "altplay=0"; fi
  echo "cbplay=$(cbplay_state)"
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
#   player   MythTV's video player (mythavtest), the box's Mpv or the Chew Box player (mpv)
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
  if cbplay_now; then
    player_stop
    echo "stop=chewbox"
  elif altplay_now; then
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

# ------------------------------------------------------------ the Chew Box player
# Library films and shows started from this screen (open, play, startover) or from
# Control4 play in mpv, run from here, not in the box's player (movie-play, then
# mythavtest: MythTV's video player). On this box that player opens the HDMI sound
# device directly while PipeWire holds it ("audio not configured", no sound), and it
# picks the screen rate from the folder a file sits in, not from the file (a 30 fps
# recording kept under Movies played at 23.98 Hz, dropping frames). This player:
#  - sends its sound through PipeWire, as the apps and MythTV's own player do (mpv's
#    pulse output, downmixed to 2 channels: the Just Add Power link takes stereo PCM);
#  - decodes on the graphics chip (VAAPI) and stays in front of the home screen;
#  - puts the screen on the file's own rate (23.976 fps: 23.98 Hz, 24: 24, 29.97 and
#    30: 59.94 and 60, 25: 25) with the box's own screen tool (xres), and back after;
#  - starts from, and saves to, the box's own bookmarks (bookmarkdb, as bookmark-manage.sh
#    writes them), so "Continue from" stays right on this screen and in the box's menus;
#    a video watched to its end has its mark cleared;
#  - queues the show's following episodes (open, startover; "play" plays one alone);
#  - takes the remote's keys, which the box's server types into the window in front
#    (player_keys).
# Nothing of the box is changed: MythTV still records and plays live TV, and the box's
# own menus still use its own player. "player off" sends this screen's plays back to the
# box's player. Files mpv is not given (disc images and folders, which need the box's disc
# support, and the box's small link files) go to the box's player as before.
#
# One player runs at a time. "player-run" (started in the background, its own session)
# does the work: it waits for the last one to finish saving, sets the screen, starts mpv,
# and once mpv ends saves the positions and puts the screen and the home screen back. The
# box's Home (mainmenu.sh) ends mpv with a signal, at once: so a watcher on mpv's control
# socket (player_watch) keeps the last position in $PDIR/pos all along, and a player
# that died with the box is saved at the next start or boot (player_recover).
#   $PDIR/want   the run that should be playing: a new play replaces the token, Stop
#                writes "stop"; a run that finds another token stops (a hand-over:
#                the screen and the home screen are left to the new one). "handoff"
#                ("player stop": Control4 opens an app or a MythTV screen next): the
#                run puts the screen's rate back, and leaves the front to that.
#   $PDIR/list   idx, id, start (s), fps, y if a TV recording, the marks the play
#                found ("bookmark/recording's", see kept_fresh), file: what mpv was given
#   $PDIR/pos    idx, position (s), length (s), why it ended: what mpv played
#   $PDIR/keep   places the database did not take yet (see player_keep)
# What it did: $STATE/player.log; mpv's own messages: $PDIR/mpv.log.
STORAGE=${CHEWBOX_STORAGE:-/home/mythtv/storage}
PDIR="$STATE/player"
PSOCK="$PDIR/ipc.sock"
PLOG="$STATE/player.log"
MPV=${CHEWBOX_MPV:-/usr/bin/mpv}
PLAYER_EXT=" mkv mp4 m4v mov avi ts m2ts mts mpg mpeg vob wmv webm flv ogv divx "
PLAYER_MIN_BYTES=${CHEWBOX_PLAYER_MIN_BYTES:-1048576}
PLAYER_QUEUE=${CHEWBOX_PLAYER_QUEUE:-60}     # following episodes queued at most
plog() {
  printf '%s %s\n' "$(date '+%m-%d %H:%M:%S')" "$*" >>"$PLOG" 2>/dev/null
  if [ "$(wc -l <"$PLOG" 2>/dev/null || echo 0)" -gt 400 ]; then
    tail -n 300 "$PLOG" >"$PLOG.tmp" 2>/dev/null && mv -f "$PLOG.tmp" "$PLOG"
  fi
}
mpv_ok() { [ -x "$MPV" ] && command -v python3 >/dev/null 2>&1; }
#   cbplayer=on    this screen's and Control4's plays use the Chew Box player (the default)
#   cbplayer=off   they use the box's player ("player off")
#   cbplayer=n/a   no mpv (or no python3) on the box: the box's player
cbplayer_state() {
  mpv_ok || { echo n/a; return; }
  [ "$(cat "$STATE/cbplayer" 2>/dev/null)" = off ] && echo off || echo on
}
cb_use() { [ "$(cbplayer_state)" = on ]; }
# the run in charge, from the moment a play asks for it until its positions are saved
cbplay_pid() {
  local p
  p=$(cat "$PDIR/run.pid" 2>/dev/null)
  [[ "$p" =~ ^[0-9]+$ ]] || return 1
  tr '\0' ' ' <"/proc/$p/cmdline" 2>/dev/null | grep -q ' player-run ' || return 1
  echo "$p"
}
# our mpv, by the number its run saved, while it is still an mpv
cbmpv_pid() {
  local p
  p=$(cat "$PDIR/mpv.pid" 2>/dev/null)
  [[ "$p" =~ ^[0-9]+$ ]] && [ "$(cat "/proc/$p/comm" 2>/dev/null)" = mpv ] || return 1
  echo "$p"
}
cbplay_now() { cbplay_pid >/dev/null || cbmpv_pid >/dev/null; }
# for Control4 (the box's status line leaves mpv out): playing | paused (player_watch
# keeps $PDIR/paused while mpv is paused) | busy (the run gets ready, or saves after) | ""
cbplay_state() {
  if cbmpv_pid >/dev/null; then
    if [ -e "$PDIR/paused" ]; then echo paused; else echo playing; fi
  elif cbplay_pid >/dev/null; then echo busy
  fi
}
# Commands to our mpv through its control socket (JSON, mpv's IPC), in order, each
# answered before the next; 0 = it answered.
mpv_send() {
  [ -S "$PSOCK" ] || return 1
  timeout -k 1 3 python3 - "$PSOCK" "$@" >/dev/null 2>&1 <<'PY'
import socket, sys
s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
s.settimeout(2)
s.connect(sys.argv[1])
for c in sys.argv[2:]:
    s.sendall(c.encode() + b"\n")
    s.recv(4096)
PY
}
# Stop: our mpv ends (its watcher keeps the position, the run saves it); a run still
# getting ready sees "stop" and starts nothing. "handoff": see $PDIR/want.
player_stop() {
  echo "${1:-stop}" >"$PDIR/want" 2>/dev/null
  mpv_send '{"command":["quit"]}' || player_kill TERM
  return 0
}
# A short message on the TV, the box's own way (modmsg, as its player does for a file it
# can't play), when a play gives up: else the home screen just comes back. Told once the
# screen is back at the box's rate: the TV is dark for a few seconds while it changes.
player_tell() {
  command -v modmsg >/dev/null 2>&1 || return 0
  ( DISPLAY=${DISPLAY:-:0} timeout -k 2 30 modmsg -subsys "Chew Box player" -head "$1" -to 8 \
      </dev/null >/dev/null 2>&1 & ) 2>/dev/null
  return 0
}

# videometadata.filename -> the file mpv is given (absolute), as movie-play finds it
# (resolvepath: relative to the storage's Top folder, its links followed); nothing for
# a file the box's player keeps
item_path() {
  local f=$1 p="" d rest ext
  case "$f" in
    */../*|../*|*/..) return 1 ;;
    "") return 1 ;;
    myth://*) rest=${f#myth://}; p="$STORAGE/Top/${rest#*/}" ;;
    "By App/"*)
      # the box's by-app view: By App/<App>/<file> is kept under Stream Recordings or Series
      rest=${f#By App/}; rest=${rest#*/}
      for d in "Stream Recordings" Series; do
        [ -e "$STORAGE/$d/$rest" ] && { p="$STORAGE/$d/$rest"; break; }
      done ;;
    /*) p=$f ;;
    *) p="$STORAGE/Top/$f" ;;
  esac
  [ -n "$p" ] || return 1
  p=$(readlink -f -- "$p" 2>/dev/null) || return 1
  [ -f "$p" ] && [ -r "$p" ] || return 1
  ext=${p##*.}; ext=${ext,,}
  case "$PLAYER_EXT" in *" $ext "*) ;; *) return 1 ;; esac
  [ "$(stat -c %s -- "$p" 2>/dev/null || echo 0)" -ge "$PLAYER_MIN_BYTES" ] || return 1
  printf '%s\n' "$p"
}
# "<frames a second> <field order>" of a file's first picture stream, e.g. "23.976 progressive"
probe_video() {
  timeout -k 1 15 ffprobe -v error -select_streams v:0 \
      -show_entries stream=avg_frame_rate,r_frame_rate,field_order -of default=nw=1 -i "$1" 2>/dev/null |
    awk -F= '
      function val(s,  a) { if (split(s, a, "/") == 2) return a[2] > 0 ? a[1] / a[2] : 0; return s + 0 }
      $1 == "avg_frame_rate" && avg == "" { avg = val($2) }
      $1 == "r_frame_rate" && rr == "" { rr = val($2) }
      $1 == "field_order" && fo == "" { fo = $2 }
      END { f = (avg > 1 && avg < 200) ? avg : rr + 0; if (fo == "") fo = "unknown"; printf "%.3f %s\n", f, fo }'
}
# the screen rate for a video's frame rate, from those the box's screen tool takes; ""
# keeps the screen as it is (50 fps and anything unusual)
rate_for() {
  awk -v f="$1" 'BEGIN {
    r = ""
    if (f >= 23.95 && f < 23.99) r = "23.98"
    else if (f >= 23.99 && f < 24.05) r = "24"
    else if (f >= 24.95 && f < 25.05) r = "25"
    else if (f >= 29.95 && f < 29.99) r = "59.94"
    else if (f >= 29.99 && f < 30.05) r = "60"
    else if (f >= 59.9 && f < 59.96) r = "59.94"
    else if (f >= 59.96 && f < 60.05) r = "60"
    print r }'
}
# the screen's mode now: "1920x1080 60.00"
screen_now() {
  DISPLAY=${DISPLAY:-:0} timeout -k 1 3 xrandr 2>/dev/null |
    awk '/\*/ { for (i = 2; i <= NF; i++) if ($i ~ /\*/) { gsub(/[*+]/, "", $i); print $1 " " $i; exit } }'
}
# where to start from a bookmarkdb record: the box's own rule (bookmark-manage.sh -r),
# 240 frames before the mark
bm_secs() {
  awk -F'@@@' '{ s = 0; if ($1 ~ /^[0-9]+$/ && $7 ~ /^[0-9]+(\.[0-9]+)?$/ && $7 > 0) s = int(($1 - 240) / $7); print (s > 0 ? s : 0); exit }' <<<"$1"
}
hexof() { printf '%s' "$1" | od -An -v -tx1 | tr -d ' \n'; }
# a bookmark's frame rate (one that makes no sense: 29.97), and a position's frame mark
bm_fps() {
  [[ "$1" =~ ^[0-9]+(\.[0-9]+)?$ ]] && awk -v f="$1" 'BEGIN { exit !(f > 1) }' && { echo "$1"; return; }
  echo 29.97
}
bm_mark() { awk -v p="$1" -v f="$2" 'BEGIN { printf "%d", p * f }'; }
# a bookmark record's mark, as the marks a play found: digits, "-" none, "?" not known
mark_of() {
  local m=${1%%@@@*}
  if [ -z "$1" ] || [ "$m" = - ]; then echo -
  elif [[ "$m" =~ ^[0-9]{1,12}$ ]]; then echo "$m"
  else echo "?"
  fi
}
# Save a position the way bookmark-manage.sh does for a Video: one bookmarkdb row,
#   <frame mark>@@@<offset>@@@<type>@@@<file>@@@devhostname@@@<time>@@@<fps>@@@<path>@@@
# keyed by the item's hash, host 'devhostname'. Fields 2-4 (MythTV's own bookmark row:
# offset, type, and the file by MythTV's name for it, videometadata.filename, which the
# box's player restores from) are kept from the box's last record when there is one.
# The new row goes in first and only then the older ones go, so a write that fails
# leaves the last mark in place. The path (field 8, for show only) goes in only when the
# database's utf8 (3 bytes a character) can hold it, else MythTV's own name: an
# insert of a name it can't hold fails outright.
# A show that is a MythTV TV recording ($5 = y: its file is the recording's) gets the
# recording's own mark as well (recordedmarkup type 2, as movie-play's syncDVRbookmark
# vid2dvr writes it), so MythTV's recordings screen and the box's player continue there.
# "?" (the question at the start got no answer): the same, should the file be one.
# A row equal to the new one (the same mark, minute and rate: a save that went partly
# through, tried again) is not added twice.
# Text from the database or the disk reaches SQL only as hex. Not 0: not saved.
bm_save() {
  local id=$1 pos=$2 fps=$3 path=$4 dvr=${5:-} mark prev mid dt p8 hb rc
  fps=$(bm_fps "$fps")
  mark=$(bm_mark "$pos" "$fps")
  [[ "$mark" =~ ^[0-9]+$ ]] || return 1
  prev=$(db -N "select hex(substring_index(substring_index(b.data,'@@@',4),'@@@',-3)) from bookmarkdb b, videometadata vm where vm.intid=$id and b.signature=vm.hash and b.type='Video' limit 1" 2>/dev/null | head -1 | tr -dc '0-9A-Fa-f')
  if [ -n "$prev" ] && [ $((${#prev} % 2)) = 0 ]; then mid="convert(x'$prev' using utf8)"
  else mid="concat('NULL@@@2@@@', ifnull(filename,''))"
  fi
  if printf '%s' "$path" | iconv -f UTF-8 -t UTF-8 >/dev/null 2>&1 && ! printf '%s' "$path" | LC_ALL=C grep -q $'[\xf0-\xf7]'; then
    p8="convert(x'$(hexof "$path")' using utf8)"
  else
    p8="ifnull(filename,'')"
  fi
  dt=$(date '+%H:%M %b %d %Y' | tr -dc '0-9A-Za-z: ')
  db "insert into bookmarkdb select 'Video', hash, concat('$mark@@@', $mid, '@@@devhostname@@@$dt@@@$fps@@@', $p8, '@@@'), 'devhostname' from videometadata where intid=$id and ifnull(hash,'')<>'' and not exists (select 1 from bookmarkdb x where x.type='Video' and x.hostname='devhostname' and x.signature=videometadata.hash and x.data like '$mark@@@%@@@devhostname@@@$dt@@@$fps@@@%'); delete from bookmarkdb where type='Video' and hostname='devhostname' and signature=(select hash from videometadata where intid=$id) and data not like '$mark@@@%@@@devhostname@@@$dt@@@$fps@@@%'" >/dev/null 2>&1
  rc=$?
  # (recordedmarkup.mark is a mediumint: a mark past it would be cut down, then deleted)
  { [ "$dvr" = y ] || [ "$dvr" = "?" ]; } && [ "$mark" -le 16777215 ] || return "$rc"
  hb=$(hexof "${path##*/}")
  db "insert ignore into recordedmarkup (chanid,starttime,mark,type,data) select chanid,starttime,$mark,2,NULL from recorded where basename=x'$hb' order by recordedid limit 1; delete from recordedmarkup where type='2' and mark<>$mark and (chanid,starttime) in (select chanid,starttime from recorded where basename=x'$hb')" >/dev/null 2>&1 || rc=1
  return "$rc"
}
# The positions mpv played (player_watch's $PDIR/pos) into the box's bookmarks.
# Watched to the end (mpv says so, or stopped in the last 5 %, at least the last minute,
# at most the last quarter): the mark is cleared. Stopped after 30 s: saved. Earlier:
# left as it was. (mpv's own "why" is not always heard: it can quit before its last
# message is out, and a killed mpv says nothing. The position decides.)
# A position (s), the length (s) and mpv's why: end (the mark is cleared), save, left.
place_kind() {
  local secs=${1%.*} dsecs=${2%.*} why=$3 tail
  tail=$((dsecs / 20)); [ "$tail" -ge 60 ] || tail=60; [ "$tail" -le $((dsecs / 4)) ] || tail=$((dsecs / 4))
  if [ "$why" = eof ] || { [ "$dsecs" -gt 0 ] && [ "$secs" -ge $((dsecs - tail)) ]; }; then echo end
  elif [ "$secs" -ge 30 ]; then echo save
  else echo left
  fi
}
# One entry: 0 saved or cleared, 1 the database did not take it (or, "later", would have
# been asked), 2 left as it was.
player_entry() {
  local id=$1 pos=$2 dur=$3 why=$4 fps=$5 dvr=$6 path=$7 mode=${8:-} secs=${2%.*} dsecs=${3%.*}
  case "$(place_kind "$pos" "$dur" "$why")" in
    end)
      [ "$mode" = later ] && return 1
      if forget_position "$id" "$path"; then plog "$id: watched to the end ($secs of $dsecs s): mark cleared"; return 0; fi
      plog "$id: watched to the end: the database did not answer, mark not cleared"
      return 1 ;;
    save)
      [ "$mode" = later ] && return 1
      [ -n "$fps" ] || fps=$(probe_video "$path" | awk '{ print $1 }')
      if bm_save "$id" "$pos" "$fps" "$path" "$dvr"; then plog "$id: stopped at $secs of $dsecs s: position saved"; return 0; fi
      plog "$id: stopped at $secs s: the database did not answer, not saved"
      return 1 ;;
  esac
  plog "$id: stopped at $secs s: mark left as it was"
  return 2
}
# What the database did not take waits in $PDIR/keep, one line each (tries, id, position,
# length, why, fps, recording, the marks its play found, file: the file last), the newest
# of an item only. It is where the item's next play starts (player_kept_start), and goes
# in once the database answers again: at the end of a later play, and at boot
# (player_retry). At most the last 30.
player_keep() {
  player_kept_done "$2"
  printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$@" >>"$PDIR/keep" 2>/dev/null || return 0
  if [ "$(wc -l <"$PDIR/keep")" -gt 30 ]; then
    tail -n 30 "$PDIR/keep" >"$PDIR/keep.cut" && mv -f "$PDIR/keep.cut" "$PDIR/keep"
  fi
  return 0
}
# A newer place of the item went in (saved or cleared), or the kept one is no longer
# wanted: the item's kept ones go.
player_kept_done() {
  local f
  for f in "$PDIR/keep" "$PDIR/keep.new"; do
    [ -s "$f" ] || continue
    awk -F'\t' -v i="$1" '$2 != i' "$f" >"$f.cut" && mv -f "$f.cut" "$f"
    [ -s "$f" ] || rm -f "$f"
  done
  return 0
}
# The marks of an item, as a play finds them and a kept place is compared with them:
# "<bookmark>/<recording's>", each a mark, "-" none (a recording's own: "-" not a
# recording, 0 no mark), "?" not known; a kept place's are "+"-lists.
# Lists joined, each mark once ("?" when none is known).
marks_join() {
  local out="" m a
  IFS='+ ' read -r -a a <<<"$*"
  for m in "${a[@]}"; do
    case "$m" in ""|"?") continue ;; esac
    case "+$out+" in *"+$m+"*) ;; *) out=${out:+$out+}$m ;; esac
  done
  echo "${out:-?}"
}
marks_has() { case "+$1+" in *"+$2+"*) return 0 ;; esac; return 1; }
# The item's marks now (the same questions as a play's); 1: the database did not answer.
item_marks() {
  local id=$1 path=$2 dvr=$3 bm rec=- hb
  bm=$(db -N "select ifnull((select substring_index(b.data,'@@@',1) from bookmarkdb b where b.signature=vm.hash and b.type='Video' limit 1),'') from videometadata vm where vm.intid=$id" 2>/dev/null) || return 1
  bm=$(mark_of "$(head -1 <<<"$bm")")
  case "$dvr" in y|"?")
    hb=$(hexof "${path##*/}")
    rec=$(db -N "select concat_ws(' ', hex(rr.basename), ifnull(rm.mark,0)) from recorded rr left join recordedmarkup rm on rm.chanid=rr.chanid and rm.starttime=rr.starttime and rm.type=2 where rr.basename=x'$hb' order by rr.recordedid, rm.mark desc" 2>/dev/null) || return 1
    rec=$(awk -v h="$(tr 'a-f' 'A-F' <<<"$hb")" '$1 == h { print $2; exit }' <<<"$rec")
    [[ "$rec" =~ ^[0-9]+$ ]] || rec=- ;;
  esac
  echo "$bm/$rec"
}
# A kept place is still the item's latest while the item's marks ($5) are among those it
# was kept against ($1), or show the place itself (a save that went partly in). Else a
# newer mark went in since: the box's player saved one, or MythTV's (a recording's own
# mark: its Recordings screen), and the kept place must not go over it. "?": not known,
# not compared. $2 its kind (end, save), $3 its frame mark, $4 recording (y, ?).
kept_fresh() {
  local kb=$1 kind=$2 mark=$3 dvr=$4 now=$5 ours=-
  [[ "$kb" == */* && "$now" == */* ]] || return 0
  [ "$kind" = save ] && ours=$mark
  case "${kb%%/*}|${now%%/*}" in
    *"?"*) ;;
    *) marks_has "${kb%%/*}+$ours" "${now%%/*}" || return 1 ;;
  esac
  case "$dvr" in y|"?") ;; *) return 0 ;; esac
  [ "$kind" = save ] || ours=0
  case "${kb#*/}|${now#*/}" in *"?"*|-*|*"|-") return 0 ;; esac
  marks_has "${kb#*/}+$ours" "${now#*/}"
}
# what a kept place is compared with from now on: what it was kept against, the item's
# marks now, and its own (kept-marks now-marks kind mark recording)
# A part this play could not read ("?") stays not known: what the database held then
# may be older than the kept place, and must not count as a newer mark later.
kept_marks() {
  local kb=$1 nb=$2 ob=- orr=0 b r
  [[ "$kb" == */* ]] || kb="?/?"
  [[ "$nb" == */* ]] || nb="?/?"
  [ "$3" = save ] && ob=$4 orr=$4
  case "$5" in y|"?") ;; *) orr="" ;; esac
  case "${nb%%/*}" in *"?"*) b="?" ;; *) b=$(marks_join "${kb%%/*}" "${nb%%/*}" "$ob") ;; esac
  case "${nb#*/}" in *"?"*) r="?" ;; *) r=$(marks_join "${kb#*/}" "${nb#*/}" "$orr") ;; esac
  echo "$b/$r"
}
# where a kept place starts its item: the box's rule (240 frames before the mark), a
# recording's own mark as it is (as player_dvr); watched to the end: from the start
kept_secs() {  # kind mark fps recording
  [ "$1" = save ] || { echo 0; return; }
  awk -v m="$2" -v f="$3" -v d="$4" 'BEGIN { s = (d == "y") ? int(m / f) : int((m - 240) / f); print (s > 0 ? s : 0) }'
}
# The kept places of this play's items: where each starts, while it is the item's latest
# (kept_fresh; else dropped, as on Start Over). Its marks go on with the item, for the
# kept place this play may leave in its turn.
player_kept_start() {
  local from=$1 idx qid start qfps dvr base qpath k kpos kdur kwhy kfps kbase kind f mark=0
  [ -s "$PDIR/keep" ] || return 0
  : >"$PDIR/list.new" || return 0
  while IFS=$'\t' read -r idx qid start qfps dvr base qpath; do
    k=$(awk -F'\t' -v i="$qid" '$2 == i { l = $0 } END { print l }' "$PDIR/keep" 2>/dev/null)
    if [ -n "$k" ]; then
      IFS=$'\t' read -r _ _ kpos kdur kwhy kfps _ kbase _ <<<"$k"
      kind=left
      [[ "$kpos" =~ ^[0-9]+(\.[0-9]+)?$ && "$kdur" =~ ^[0-9]+(\.[0-9]+)?$ ]] && kind=$(place_kind "$kpos" "$kdur" "$kwhy")
      f=""
      if [ "$kind" = save ]; then
        f=$kfps; [ "$f" = - ] && f=$qfps; [ "$f" = - ] && f=$(probe_video "$qpath" | awk '{ print $1 }')
        f=$(bm_fps "$f"); mark=$(bm_mark "$kpos" "$f")
      fi
      if [ "$idx" = 0 ] && [ "$from" = start ]; then
        plog "$qid: start over: its kept place dropped"; player_kept_done "$qid"
      elif [ "$kind" = left ]; then
        player_kept_done "$qid"
      elif kept_fresh "$kbase" "$kind" "$mark" "$dvr" "$base"; then
        start=$(kept_secs "$kind" "$mark" "$f" "$dvr")
        base=$(kept_marks "$kbase" "$base" "$kind" "$mark" "$dvr")
        plog "$qid: from its kept place ($start s)"
      else
        plog "$qid: a newer mark went in since its place was kept: the kept place dropped"
        player_kept_done "$qid"
      fi
    fi
    printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$idx" "$qid" "$start" "$qfps" "$dvr" "$base" "$qpath" >>"$PDIR/list.new"
  done <"$PDIR/list"
  mv -f "$PDIR/list.new" "$PDIR/list"
}
# The database answers a short question (else nothing is tried now: no play waits on it).
db_up() { db_t 3 -N "select 1" >/dev/null 2>&1; }
# $PDIR/pos into the bookmarks ("later": nothing asked, all of it kept); 1 if any was kept.
player_apply() {
  local idx pos dur why id fps dvr base path _ rc kept=0
  if [ ! -s "$PDIR/pos" ] || [ ! -s "$PDIR/list" ]; then rm -f "$PDIR/pos"; return 0; fi
  while read -r -u 6 idx pos dur why; do
    [[ "$idx" =~ ^[0-9]+$ && "$pos" =~ ^[0-9]+(\.[0-9]+)?$ && "$dur" =~ ^[0-9]+(\.[0-9]+)?$ ]] || continue
    id="" fps="" dvr="" base="" path=""
    IFS=$'\t' read -r _ id _ fps dvr base path < <(awk -F'\t' -v i="$idx" '$1 == i { print; exit }' "$PDIR/list")
    [[ "$id" =~ ^[0-9]{1,9}$ ]] || continue
    [ "$fps" = - ] && fps=""
    player_entry "$id" "$pos" "$dur" "$why" "$fps" "$dvr" "$path" "${1:-}"; rc=$?
    case "$rc" in
      0) player_kept_done "$id" ;;
      1) player_keep 0 "$id" "$pos" "$dur" "${why:--}" "${fps:--}" "${dvr:--}" "${base:-?/?}" "$path"; kept=1 ;;
    esac
  done 6<"$PDIR/pos"
  rm -f "$PDIR/pos"
  return "$kept"
}
# The kept places, tried again once the database answers, each while it is still the
# item's latest (kept_fresh: else dropped). The first one the database does not take ends
# the round (it is tried twice more, later, then given up, in the log), and so does a play
# or a Stop asked for meanwhile (it waits for this run): the rest stay for the next time.
player_retry() {
  local line tries id pos dur why fps dvr base path rc w0 now kind f mark=0 rest=""
  [ -s "$PDIR/keep" ] || return 0
  w0=$(cat "$PDIR/want" 2>/dev/null)
  db_up || { plog "kept places: the database does not answer yet: kept"; return 0; }
  : >"$PDIR/keep.new" || return 0
  while IFS= read -r -u 6 line; do
    if [ -z "$rest" ] && [ "$(cat "$PDIR/want" 2>/dev/null)" != "$w0" ]; then
      plog "kept places: a play or a Stop came: the rest later"; rest=1
    fi
    [ -n "$rest" ] && { printf '%s\n' "$line" >>"$PDIR/keep.new"; continue; }
    IFS=$'\t' read -r tries id pos dur why fps dvr base path <<<"$line"
    [[ "$tries" =~ ^[0-9]+$ && "$id" =~ ^[0-9]{1,9}$ && "$pos" =~ ^[0-9]+(\.[0-9]+)?$ && "$dur" =~ ^[0-9]+(\.[0-9]+)?$ ]] || continue
    [ "$fps" = - ] && fps=""
    plog "$id: a kept place, tried again"
    kind=$(place_kind "$pos" "$dur" "$why") f=$fps
    if [ "$kind" = save ]; then
      [ -n "$f" ] || f=$(probe_video "$path" | awk '{ print $1 }')
      f=$(bm_fps "$f"); mark=$(bm_mark "$pos" "$f")
    fi
    if ! now=$(item_marks "$id" "$path" "$dvr"); then
      plog "$id: the database did not answer"; rc=1
    elif ! kept_fresh "$base" "$kind" "$mark" "$dvr" "$now"; then
      plog "$id: a newer mark went in since its place was kept: the kept place dropped"
      player_kept_done "$id"; continue
    else
      player_entry "$id" "$pos" "$dur" "$why" "$f" "$dvr" "$path"; rc=$?
    fi
    case "$rc" in
      0) player_kept_done "$id" ;;
      1) tries=$((tries + 1))
         if [ "$tries" -ge 3 ]; then plog "$id: a kept place, not taken after $tries tries: given up"
         else printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$tries" "$id" "$pos" "$dur" "$why" "${fps:--}" "$dvr" "$base" "$path" >>"$PDIR/keep.new"
         fi
         plog "kept places: the database does not take them yet: tried again later"; rest=1 ;;
    esac
  done 6<"$PDIR/keep"
  if [ -s "$PDIR/keep.new" ]; then mv -f "$PDIR/keep.new" "$PDIR/keep"; else rm -f "$PDIR/keep" "$PDIR/keep.new"; fi
  return 0
}
# A run that died with the box (power cut, crash) left its last positions in $PDIR/pos:
# saved now if the database answers, else kept for later (under the run lock, held by the
# caller). "all" (boot): the kept places are tried too.
player_recover() {
  if [ -s "$PDIR/pos" ]; then
    if db_up; then
      plog "positions left by an earlier run: saving them"; player_apply
    else
      plog "positions left by an earlier run: the database does not answer: kept for later"; player_apply later
    fi
  fi
  [ "${1:-}" = all ] && player_retry
  return 0
}

# The remote. The box's server types each key into the window in front (xdotool):
# Select/OK Return, Play/Pause ctrl+p, Exit Escape, arrows, FF/Rew Right/Left, Skip
# End/Home, Page Up/Down Prior/Next, Menu m, Info ctrl+i, Subtitles ctrl+m, digits.
# mpv's own key table is off: only these do anything (no stray "m" mutes, no "ESC"
# leaves full screen). Volume and mute stay with the box (its sound settings).
player_keys() {
  cat <<'EOF'
# Chew Box player keys (written by chewbox-ctl.sh at every play; edits are overwritten)
ENTER      cycle pause; show-progress
KP_ENTER   cycle pause; show-progress
SPACE      cycle pause; show-progress
Ctrl+p     cycle pause; show-progress
PLAYPAUSE  cycle pause; show-progress
PLAY       set pause no; show-progress
PAUSE      set pause yes; show-progress
MBTN_LEFT  cycle pause; show-progress
RIGHT      osd-msg-bar seek 30
LEFT       osd-msg-bar seek -10
FORWARD    osd-msg-bar seek 30
REWIND     osd-msg-bar seek -10
UP         osd-msg-bar seek 300
DOWN       osd-msg-bar seek -300
END        osd-msg-bar seek 600
HOME       osd-msg-bar seek -600
PGDWN      playlist-next
PGUP       playlist-prev
NEXT       playlist-next
PREV       playlist-prev
m          show-text "${media-title}\n${time-pos} / ${duration}  (${percent-pos} %)" 5000
Ctrl+i     show-text "${media-title}\n${time-pos} / ${duration}  (${percent-pos} %)" 5000
Ctrl+m     cycle sub
TAB        cycle audio
1          osd-msg-bar seek 10 absolute-percent
2          osd-msg-bar seek 20 absolute-percent
3          osd-msg-bar seek 30 absolute-percent
4          osd-msg-bar seek 40 absolute-percent
5          osd-msg-bar seek 50 absolute-percent
6          osd-msg-bar seek 60 absolute-percent
7          osd-msg-bar seek 70 absolute-percent
8          osd-msg-bar seek 80 absolute-percent
9          osd-msg-bar seek 90 absolute-percent
0          osd-msg-bar seek 0 absolute-percent
ESC        quit
q          quit
Ctrl+e     quit
STOP       quit
CLOSE_WIN  quit
EOF
}

# Keeps $PDIR/pos up to date from mpv's control socket while mpv plays: per playlist
# entry the last position and length, and why it ended (eof, stop: the next one was
# asked for, quit, error). $PDIR/paused is there while mpv is paused (for "rec"). Written every 2 s, at every change of entry, and when the
# socket closes, which is also how a killed mpv ends it. (No "mpv " in its command line:
# the box's Home kills every process whose line has one.)
# The entry followed is the one playing. mpv 0.33 and later name the entry in its
# start-file and end-file messages (playlist_entry_id: 1, 2, ... in the order given, a
# --{ }-- group being one): those decide. Page Down/Up report the new playlist-pos before
# the old entry's end-file, and two at once (keys bunched up) skip an entry that never
# starts: the playlist-pos is what was asked for, not what plays. Only an mpv that names
# no entries is followed by playlist-pos, the new one taken over at the old one's end-file.
player_watch() {
  exec python3 - "$PSOCK" "$PDIR/pos" "$PDIR/paused" <<'PY'
import json, os, socket, sys, time
path, out, pflag = sys.argv[1], sys.argv[2], sys.argv[3]
def paused(on):
    try:
        if on:
            open(pflag, "w").close()
        else:
            os.remove(pflag)
    except OSError:
        pass
paused(False)
s = None
for _ in range(300):        # up to 30 s for the player to open its socket
    c = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
    try:
        c.connect(path)
        s = c
        break
    except OSError:
        c.close()
        time.sleep(0.1)
if s is None:
    sys.exit(1)
for n, name in enumerate(("playlist-pos", "time-pos", "duration", "pause"), 1):
    s.sendall((json.dumps({"command": ["observe_property", n, name]}) + "\n").encode())
seen = {}
cur = None
nxt = None
ids = False                 # mpv names the entries (start-file, end-file)
last = 0.0
def take(i):
    # an entry starts (again): its position comes fresh, an old "eof" no longer holds
    seen.setdefault(i, [0.0, 0.0, ""])[2] = ""
    return i
def reason(m):
    return "".join(ch for ch in str(m.get("reason", "")) if ch.isalnum())[:12]
def write():
    tmp = "%s.%d.tmp" % (out, os.getpid())
    with open(tmp, "w") as f:
        for k in sorted(seen):
            p, d, r = seen[k]
            f.write("%d %.3f %.3f %s\n" % (k, p, d, r or "-"))
    os.replace(tmp, out)
buf = b""
while True:
    try:
        data = s.recv(65536)
    except OSError:
        data = b""
    if not data:
        break
    buf += data
    while b"\n" in buf:
        line, buf = buf.split(b"\n", 1)
        try:
            m = json.loads(line.decode("utf-8", "replace"))
        except ValueError:
            continue
        if not isinstance(m, dict):
            continue
        ev, now = m.get("event"), False
        if ev == "property-change":
            name, val = m.get("name"), m.get("data")
            num = isinstance(val, (int, float)) and not isinstance(val, bool)
            if name == "pause":
                paused(val is True)
            elif name == "playlist-pos":
                # (the first answer: the entry playing when the watcher got in, its
                # start-file perhaps already gone by)
                if num and val >= 0:
                    if cur is None and not ids:
                        cur = take(int(val))
                        now = True
                    elif not ids and int(val) != cur:
                        nxt = int(val)      # asked for; the one playing has not ended yet
            elif cur is not None and num and val >= 0:
                if name == "time-pos":
                    seen[cur][0] = float(val)
                elif name == "duration":
                    seen[cur][1] = float(val)
                    now = True
        elif ev in ("start-file", "end-file"):
            eid = m.get("playlist_entry_id")
            eid = eid - 1 if isinstance(eid, int) and not isinstance(eid, bool) and eid >= 1 else None
            if eid is not None:
                ids = True
                nxt = None
            if ev == "start-file":
                if eid is not None:
                    cur = take(eid)
                    now = True
            elif eid is not None:
                seen.setdefault(eid, [0.0, 0.0, ""])[2] = reason(m)
                if cur == eid:
                    cur = None
                now = True
            else:
                if cur is not None:
                    seen[cur][2] = reason(m)
                    now = True
                cur = take(nxt) if nxt is not None else None
                nxt = None
        if seen and (now or time.time() - last >= 2):
            write()
            last = time.time()
paused(False)
if seen:
    write()
PY
}

# This run is still the one wanted (no newer play, no Stop)
player_wanted() { [ "$(cat "$PDIR/want" 2>/dev/null)" = "$1" ]; }

# The request (open, play, startover): the work goes on in the background, so the box's
# server (one request at a time) answers at once.
player_start() {
  local verb=$1 id=$2 token
  mkdir -p "$PDIR" 2>/dev/null
  token="$(date +%s%N)-$id"
  echo "$token" >"$PDIR/want"
  cbplay_now && mpv_send '{"command":["quit"]}'
  ( setsid nohup bash "$(readlink -f "$0")" player-run "$verb" "$id" "$3" "$4" "$token" \
      6>&- 7>&- 8>&- 9>&- </dev/null >/dev/null 2>&1 &
    echo $! >"$PDIR/run.pid" )
  player_front_start
  echo "$verb=$id"
}

# The box's player, for what ours doesn't take (or when mpv is missing)
player_box() {
  local verb=$1 id=$2
  plog "$id: the box's player plays it ($3)"
  if [ "$verb" = play ]; then nohup movie-play -i "$id" -noautonext >/dev/null 2>&1 &
  else nohup movie-play -i "$id" >/dev/null 2>&1 &
  fi
}

# Anything else playing first: the box's own player, an open app (as movie-play does
# with "app -k"; never while a stream recording runs: refused before), and MythTV's.
# Each of them puts the screen back on its way out, in the background (movie-play:
# "xres -lock -d 0 hd 60" and MythTV in front; an app's launcher: "xres hd 60" with 4K
# on, the screen-mode lock off): that must be over before this run sets the screen,
# or it lands after it (a 23.976 film at 60 Hz).
# Nothing is closed once this run is no longer the one wanted: the Stop may have come
# from Control4 opening an app, and that app must stay open. 1: a player that saves its
# own place as it stops (the box's, MythTV's) was stopped; 2: and the wait for it gave up
# (it may still be saving). An app saves nothing.
player_clear_way() {
  local token=$1 st stopped="" saver=""
  if player_wanted "$token" && { [ -n "$(player_pids)" ] || pgrep -f '/movie-play' >/dev/null 2>&1; }; then
    plog "the box's player is playing: stopped first (movie-play -k)"
    timeout -k 2 20 movie-play -k >/dev/null 2>&1
    stopped=1 saver=1
  fi
  if player_wanted "$token" && pgrep -f '/tmp/chrome\.' >/dev/null 2>&1; then
    plog "an app is open: closed first (app -k)"
    timeout -k 2 15 app -k >/dev/null 2>&1
    stopped=1
  fi
  if player_wanted "$token"; then
    st=$(timeout -k 1 6 playback-stat.sh 2>/dev/null)
    case "$st" in
      *"active (MFE)"*|*"paused (MFE)"*)
        plog "MythTV is playing ($st): stopped first"
        timeout -k 1 10 modrc "mfe:play stop" >/dev/null 2>&1
        stopped=1 saver=1 ;;
    esac
  fi
  [ -n "$stopped" ] || return 0
  player_settle || { [ -n "$saver" ] && return 2; }
  [ -n "$saver" ] && return 1
  return 0
}
# up to STOP_WAIT half-seconds for the box's player (and its save), an app's launcher and
# the screen tool to finish
player_settle() {
  local i=0
  sleep 1
  while [ "$i" -lt "$STOP_WAIT" ] && pgrep -f '/movie-play|/mythavtest( |$)|/modbrowser( |$)|/xres( |$)|/bookmark-manage\.sh( |$)' >/dev/null 2>&1; do
    sleep 0.5; i=$((i + 1))
  done
  [ "$i" -ge "$STOP_WAIT" ] && { plog "the box is still busy after $((STOP_WAIT / 2)) s: going on"; return 1; }
  return 0
}

# The box's player or MythTV, stopped for this play, saved its own place on its way out
# (after the list was made): the list's bookmark marks are read again, and where each
# item starts (but an item's Start over). Not answered: not known ("?").
player_marks_now() {
  local from=$1 ids rows idx qid start qfps dvr base qpath qd
  ids=$(cut -f2 "$PDIR/list" | paste -sd, -)
  [[ "$ids" =~ ^[0-9]+(,[0-9]+)*$ ]] || return 0
  if [ "${2:-1}" = 2 ]; then plog "the box may still be saving: the marks not known"; rows="?"
  else rows=$(db -N "select concat_ws(char(31), vm.intid, ifnull((select data from bookmarkdb b where b.signature=vm.hash and b.type='Video' limit 1),'')) from videometadata vm where vm.intid in ($ids)" 2>/dev/null) || {
    plog "the marks did not answer after the stop: not known"; rows="?"; }
  fi
  : >"$PDIR/list.new" || return 0
  while IFS=$'\t' read -r idx qid start qfps dvr base qpath; do
    if [ "$rows" = "?" ]; then
      base="?/${base#*/}"
    else
      qd=$(awk -F'\037' -v i="$qid" '$1 == i { print $2; exit }' <<<"$rows")
      base="$(mark_of "$qd")/${base#*/}"
      { [ "$idx" = 0 ] && [ "$from" = start ]; } || start=$(bm_secs "$qd")
    fi
    printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$idx" "$qid" "$start" "$qfps" "$dvr" "$base" "$qpath" >>"$PDIR/list.new"
  done <"$PDIR/list"
  mv -f "$PDIR/list.new" "$PDIR/list"
}

player_run() {
  local id=$2 token=$5 n=0
  [[ "$id" =~ ^[0-9]{1,9}$ ]] || return 2
  mkdir -p "$PDIR/conf" 2>/dev/null
  # (player_start wrote $!; should setsid have forked, this is the run's own number)
  player_wanted "$token" && echo "$$" >"$PDIR/run.pid"
  # One run at a time: the last one may still be saving. One whose mpv hangs (the sound
  # server stuck) is ended: TERM after 10 s, KILL after 20 s. A run that is no longer the
  # one wanted leaves at once: it must never end the mpv of a newer play.
  exec 7>"$PDIR/run.lock"
  if ! flock -n 7; then
    plog "$id: the last player has not ended: waiting"
    until flock -w 1 7; do
      if ! player_wanted "$token"; then
        plog "$id: replaced or stopped while waiting"; player_left; return 0
      fi
      n=$((n + 1))
      case "$n" in
        10) plog "$id: the last player has not ended: stopping it"; player_kill TERM ;;
        20) player_kill KILL ;;
        60) plog "$id: the last player did not end: not started"
            # the stuck one puts the screen and the home screen back if it ever ends
            player_wanted "$token" && echo stop >"$PDIR/want" 2>/dev/null
            player_left; return 1 ;;
      esac
    done
  fi
  # The lock stays with this run (its own descriptor), never with what the run starts:
  # the box's player, xres and their helpers in the background would hold it for as long
  # as they live, and every later play would wait for them.
  player_session "$@" 7>&-
}
player_session() {
  local verb=$1 id=$2 queue=$3 from=$4 token=$5
  local row rows f path start first probe fps fo rate scr deint="" i=0 q
  local qid qf qs qe qd mpid wpid rc kept files=() opts=() eps=" " tell="" cw
  player_recover
  rm -f "$PDIR/list" "$PDIR/pos" "$PDIR/mpv.pid"
  # Start over (its mark already cleared): the item's kept place goes too, whether this
  # play starts or not
  if [ "$from" = start ] && awk -F'\t' -v i="$id" '$2 == i { f = 1 } END { exit !f }' "$PDIR/keep" 2>/dev/null; then
    plog "$id: start over: its kept place dropped"; player_kept_done "$id"
  fi
  player_wanted "$token" || { plog "$id: replaced or stopped before it started"; player_end_run "$token"; return 0; }
  export DISPLAY=${DISPLAY:-:0}
  if [ -z "${XDG_RUNTIME_DIR:-}" ] || [ ! -d "$XDG_RUNTIME_DIR" ]; then
    [ -d "/run/user/$(id -u)" ] && export XDG_RUNTIME_DIR="/run/user/$(id -u)"
  fi

  # what to play: the item, then (open, startover) the show's following episodes: the
  # same title and, when both have one, the same online id (inetref: two shows of one
  # name stay apart; only its number counts, the part after the last "_", as grabbers
  # write the one show as tvdb_78804, ttvdb.py_78804 or ttvdb4.py_78804); a special
  # (season 0) only with the other specials.
  # The list's fields are never empty ("-"): read with tabs would close up an empty one.
  # A database that does not answer (busy, or stuck: see db) gets one longer try; then the
  # play is given up, not handed to the box's player (mute here, and its own database
  # calls would only add to the queue).
  q="select concat_ws(char(31), vm.intid, ifnull(vm.filename,''), ifnull(vm.season,0), ifnull(vm.episode,0), ifnull((select data from bookmarkdb b where b.signature=vm.hash and b.type='Video' limit 1),'')) from videometadata vm where vm.intid=$id"
  # (the message only for a play still wanted, and once the screen is back)
  row=$(db -N "$q" 2>/dev/null) || row=$(db_t 12 -N "$q" 2>/dev/null) || {
    plog "$id: the database did not answer: not played"
    player_wanted "$token" && tell="Could not play: the library did not answer"
    player_end_run "$token"; [ -n "$tell" ] && player_tell "$tell"; return 0; }
  row=$(head -1 <<<"$row")
  [ -n "$row" ] || { plog "$id: no such item: not played"
    player_wanted "$token" && tell="Could not play: not in the library"
    player_end_run "$token"; [ -n "$tell" ] && player_tell "$tell"; return 0; }
  IFS=$'\x1f' read -r _ f qs qe qd <<<"$row"
  path=$(item_path "$f")
  if [ -z "$path" ]; then
    # (a Stop or another play while the item was looked up: the box's player not started)
    player_wanted "$token" || { plog "$id: replaced or stopped before it started"; player_end_run "$token"; return 0; }
    player_box "$verb" "$id" "not a file it plays: $f"
    player_end_run "$token" keep
    return 0
  fi
  if [ "$from" = start ]; then first=0; else first=$(bm_secs "$qd"); fi
  probe=$(probe_video "$path"); fps=${probe%% *}; fo=${probe#* }
  awk -v f="$fps" 'BEGIN { exit !(f > 1) }' || fps=-
  printf '0\t%s\t%s\t%s\t-\t%s/-\t%s\n' "$id" "$first" "$fps" "$(mark_of "$qd")" "$path" >"$PDIR/list"
  eps=" ${qs}x${qe} "
  if [ "$queue" = next ]; then
    rows=$(db -N "select concat_ws(char(31), vm.intid, ifnull(vm.filename,''), ifnull(vm.season,0), ifnull(vm.episode,0), ifnull((select data from bookmarkdb b where b.signature=vm.hash and b.type='Video' limit 1),'')) from videometadata vm, videometadata cur where cur.intid=$id and (ifnull(cur.season,0)>0 or ifnull(cur.episode,0)>0) and vm.title=cur.title and vm.intid<>cur.intid and (ifnull(cur.inetref,'') in ('','00000000') or ifnull(vm.inetref,'') in ('','00000000') or substring_index(vm.inetref,'_',-1)=substring_index(cur.inetref,'_',-1)) and (ifnull(cur.season,0)>0 or ifnull(vm.season,0)=0) and ifnull(vm.category,0)<>6 and ifnull(vm.filename,'') not like '%.bookmark:%.bm' and (ifnull(vm.season,0)>ifnull(cur.season,0) or (ifnull(vm.season,0)=ifnull(cur.season,0) and ifnull(vm.episode,0)>ifnull(cur.episode,0))) order by ifnull(vm.season,0), ifnull(vm.episode,0), vm.intid limit $PLAYER_QUEUE" 2>/dev/null)
    while IFS=$'\x1f' read -r qid qf qs qe qd; do
      [[ "$qid" =~ ^[0-9]{1,9}$ ]] || continue
      # each episode once (the box can list a show twice: its own folder and By App)
      case "$eps" in *" ${qs}x${qe} "*) continue ;; esac
      path=$(item_path "$qf") || continue
      eps="$eps${qs}x${qe} "
      i=$((i + 1))
      printf '%s\t%s\t%s\t-\t-\t%s/-\t%s\n' "$i" "$qid" "$(bm_secs "$qd")" "$(mark_of "$qd")" "$path" >>"$PDIR/list"
    done <<<"$rows"
  fi

  # the screen: this file's own rate; a de-interlacer for TV recorded interlaced
  case "$fo" in tt|bb|tb|bt) deint=--deinterlace=yes ;; esac
  rate=$(rate_for "$fps")
  # anything else playing stopped first (the box's player and MythTV save their own place
  # as they go: read again; not known if it may still be saving), then the recordings'
  # own marks and the kept places: where each item starts
  player_clear_way "$token"; cw=$?
  [ "$cw" = 0 ] || player_marks_now "$from" "$cw"
  player_wanted "$token" || { plog "$id: replaced or stopped before it started"; player_end_run "$token"; return 0; }
  player_dvr "$from"
  [ "$cw" = 2 ] && awk -F'\t' -v OFS='\t' '{ sub(/\/.*/, "/?", $6); print }' "$PDIR/list" >"$PDIR/list.new" && mv -f "$PDIR/list.new" "$PDIR/list"
  player_kept_start "$from"
  first=$(awk -F'\t' '$1 == 0 { print $3; exit }' "$PDIR/list")
  # (a Stop or another play during those questions: no screen change)
  player_wanted "$token" || { plog "$id: replaced or stopped before it started"; player_end_run "$token"; return 0; }
  scr=$(screen_now)
  if [ -n "$rate" ] && ! awk -v a="${scr#* }" -v b="$rate" 'BEGIN { d = a - b; exit !(d < 0.005 && d > -0.005) }'; then
    plog "$id: $fps fps: screen ${scr:-?} -> 1920x1080 at $rate Hz"
    # (a mark that outlives the run: a play that takes over at the same rate changes
    # nothing itself, and must still put the screen back at its end)
    : >"$PDIR/screen.changed"
    timeout -k 2 25 xres -nowallp hd "$rate" >>"$PDIR/xres.log" 2>&1
  else
    plog "$id: $fps fps: screen left at ${scr:-?}"
  fi

  # mpv: our keys only and our own settings folder (not the box's mpv settings); sound
  # through PipeWire (pulse, or ALSA's default, which is PipeWire's too), 2 channels
  player_keys >"$PDIR/conf/input.conf"
  : >"$PDIR/conf/mpv.conf"
  opts=(--config-dir="$PDIR/conf" --no-resume-playback --save-position-on-quit=no
        --input-ipc-server="$PSOCK" --input-default-bindings=no --input-terminal=no
        --fs --ontop --force-window=yes --cursor-autohide=always --keep-open=no --idle=no
        --hwdec=vaapi --ao=pulse,alsa --audio-device=auto --audio-channels=stereo
        --osd-duration=2500 '--osd-playing-msg=${media-title}' --quiet)
  [ -n "$deint" ] && opts+=("$deint")
  while IFS=$'\t' read -r _ qid start _ _ _ path; do
    if [[ "$start" =~ ^[0-9]+$ ]] && [ "$start" -gt 0 ]; then files+=('--{' "--start=$start" "$path" '--}')
    else files+=("$path")
    fi
  done <"$PDIR/list"
  rm -f "$PSOCK"
  player_wanted "$token" || { plog "$id: replaced or stopped before it started"; player_end_run "$token"; return 0; }
  plog "$id: playing ($verb; $(wc -l <"$PDIR/list") in the queue; from $first s)"
  "$MPV" "${opts[@]}" "${files[@]}" 6>&- 7>&- </dev/null >"$PDIR/mpv.log" 2>&1 &
  mpid=$!
  echo "$mpid" >"$PDIR/mpv.pid"
  player_watch 6>&- 7>&- </dev/null >/dev/null 2>"$PDIR/watch.err" &
  wpid=$!
  # a Stop or another play that came while mpv was starting
  for i in $(seq 1 40); do
    [ -S "$PSOCK" ] && break
    kill -0 "$mpid" 2>/dev/null || break
    sleep 0.25
  done
  player_wanted "$token" || mpv_send '{"command":["quit"]}' || kill "$mpid" 2>/dev/null
  wait "$mpid"; rc=$?
  for i in $(seq 1 30); do kill -0 "$wpid" 2>/dev/null || break; sleep 0.1; done
  kill "$wpid" 2>/dev/null
  plog "$id: mpv ended (exit $rc)"
  # mpv's own errors (1, 2: no file it was given played) while this play is still wanted
  # (not a Stop, not a signal from the box's Home), and nothing played
  case "$rc" in 1|2)
    if player_wanted "$token" && ! awk '$2 >= 1 { f = 1 } END { exit !f }' "$PDIR/pos" 2>/dev/null; then
      plog "$id: nothing played"; tell="Could not play this video"
    fi ;;
  esac
  player_apply; kept=$?
  rm -f "$PDIR/list" "$PDIR/mpv.pid" "$PSOCK" "$PDIR/paused"
  player_end_run "$token"
  [ -n "$tell" ] && player_tell "$tell"
  # places the database did not take earlier: now that it took this play's (the screen and
  # the home screen are back), unless a newer play waits for this run to end
  if [ "$kept" = 0 ]; then
    case "$(cat "$PDIR/want" 2>/dev/null)" in "$token"|stop|handoff) player_retry ;; esac
  fi
  return 0
}
# Shows that are MythTV TV recordings keep their place with the recording, as with the
# box's player (movie-play syncDVRbookmark). A show is one when the file played is the
# recording's own (recorded.basename: the library's copy is a link to it, which is how
# the box's manage-recordings.sh finds it); title, season and episode alone are not
# enough (unnumbered recordings, films of one name). The list marks them (bm_save saves
# there too), and the recording's own mark, when it has one, is where they start
# (MythTV's mark: no step back). One question for the whole list; names go as hex.
player_dvr() {
  local from=$1 hexes="" marks idx qid start qfps dvr base qpath h m f
  while IFS=$'\t' read -r _ _ _ _ _ _ qpath; do
    h=$(hexof "${qpath##*/}"); [ -n "$h" ] && hexes="${hexes:+$hexes,}x'$h'"
  done <"$PDIR/list"
  [ -n "$hexes" ] || return 0
  # (no answer: whether they are recordings is not known, "?": their saves ask by name)
  if ! marks=$(db -N "select concat_ws(' ', hex(rr.basename), ifnull(rm.mark,0)) from recorded rr left join recordedmarkup rm on rm.chanid=rr.chanid and rm.starttime=rr.starttime and rm.type=2 where rr.basename in ($hexes) order by rr.recordedid, rm.mark desc" 2>/dev/null); then
    plog "the recordings did not answer: each save asks by name"
    awk -F'\t' -v OFS='\t' '{ $5 = "?"; sub(/\/.*/, "/?", $6); print }' "$PDIR/list" >"$PDIR/list.new" && mv -f "$PDIR/list.new" "$PDIR/list"
    return 0
  fi
  [ -n "$marks" ] || return 0
  : >"$PDIR/list.new" || return 0
  while IFS=$'\t' read -r idx qid start qfps dvr base qpath; do
    h=$(hexof "${qpath##*/}" | tr 'a-f' 'A-F')
    m=$(awk -v h="$h" '$1 == h { print $2; exit }' <<<"$marks")
    if [[ "$m" =~ ^[0-9]+$ ]]; then
      dvr=y base="${base%%/*}/$m"
      if [ "$m" -gt 0 ] && ! { [ "$idx" = 0 ] && [ "$from" = start ]; }; then
        f=$qfps; [ "$f" = - ] && f=$(probe_video "$qpath" | awk '{ print $1 }')
        m=$(awk -v m="$m" -v f="$f" 'BEGIN { if (f > 1) printf "%d", m / f }')
        [ -n "$m" ] && start=$m
      fi
    fi
    printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$idx" "$qid" "$start" "$qfps" "$dvr" "$base" "$qpath" >>"$PDIR/list.new"
  done <"$PDIR/list"
  mv -f "$PDIR/list.new" "$PDIR/list"
}
# our mpv, by the number its run saved (only if that is still an mpv)
player_kill() {
  local p
  p=$(cbmpv_pid) && kill -"$1" "$p" 2>/dev/null
  return 0
}
# The end of a run. Unless a new play took over: the screen goes back to the box's own
# setting (xres with no size: its saved mode, 1080p) if any run of this player changed
# it, and the home screen comes in front. "keep": the box's player took over the play;
# it sets the screen itself, and its window is in front.
player_end_run() {
  local token=$1 mode=${2:-} want
  want=$(cat "$PDIR/want" 2>/dev/null)
  if [ "$want" = "$token" ] || [ "$want" = stop ] || [ "$want" = handoff ]; then
    if [ -e "$PDIR/screen.changed" ]; then
      rm -f "$PDIR/screen.changed"
      if [ "$mode" != keep ]; then
        plog "screen back to the box's setting"
        timeout -k 2 25 xres -nowallp >>"$PDIR/xres.log" 2>&1
      fi
    fi
    # Not over what Control4 ended this player for ("player stop": an app, MythTV's
    # Recordings or search), nor over an app opened meanwhile.
    [ "$mode" = keep ] || [ "$want" = handoff ] || [ "$(front_now)" = app ] || front >/dev/null 2>&1
  fi
  player_left
}
# this run no longer in charge
player_left() {
  [ "$(cat "$PDIR/run.pid" 2>/dev/null)" = "$$" ] && rm -f "$PDIR/run.pid"
  return 0
}

# What a box has for the player, and the last things it did: for a look over SSH
player_check() {
  local v s
  echo "cbplayer=$(cbplayer_state)"
  if [ -x "$MPV" ]; then v=$(timeout 5 "$MPV" --version 2>/dev/null | awk 'NR == 1 { print $2 }'); echo "mpv=${v:-?}"; else echo "mpv=missing"; fi
  command -v python3 >/dev/null 2>&1 && echo "python3=yes" || echo "python3=missing"
  command -v ffprobe >/dev/null 2>&1 && echo "ffprobe=yes" || echo "ffprobe=missing"
  s=$(timeout -k 1 3 pactl info 2>/dev/null | sed -n 's/^Default Sink: //p')
  echo "sound=${s:-no answer from PipeWire}"
  echo "screen=$(screen_now)"
  if cbplay_now; then echo "playing=yes"; else echo "playing=no"; fi
  tail -n 8 "$PLOG" 2>/dev/null | sed 's/^/log: /'
}

player_cmd() {
  case "$1" in
    on|off) mkdir -p "$STATE" 2>/dev/null; echo "$1" >"$STATE/cbplayer" ;;
    toggle) if [ "$(cbplayer_state)" = on ]; then echo off >"$STATE/cbplayer"; else echo on >"$STATE/cbplayer"; fi ;;
    check) player_check; return 0 ;;
    stop) if cbplay_now; then player_stop handoff; echo "stop=chewbox"; else echo "stop=none"; fi; return 0 ;;
    # (set, not toggled: Control4's Play stays Play whatever OK or the box's toggle did)
    play|pause)
      if cbmpv_pid >/dev/null && mpv_send "{\"command\":[\"set_property\",\"pause\",$([ "$1" = pause ] && echo true || echo false)]}" \
           '{"command":["show-progress"]}'; then
        echo "$1=chewbox"
      else
        echo "$1=none"
      fi
      return 0 ;;
    ""|status) ;;
    *) echo "player=bad-argument"; return 2 ;;
  esac
  echo "cbplayer=$(cbplayer_state)"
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
  echo "cbplayer=$(cbplayer_state)"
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
  "player "*)        player_cmd "$2" ;;
  "player-run "*)    player_run "$2" "$3" "$4" "$5" "$6" ;;
  "watch ")          watch_loop ;;
  "health ")         health ;;
  "audioshare "*)    audioshare "$2" ;;
  "glide "*)         glide "$2" ;;
  "boot ")
    link_fix
    xlock_fix
    [ "$(saved upscale)" = on ] && upscale_set on
    [ "$(saved perf)" = on ] && perf_set on
    # positions a player that died with the box left behind (none while one plays); the
    # box has just set the screen from its own setting
    ( exec 7>"$PDIR/run.lock"; flock -n 7 && { player_recover all 7>&-; rm -f "$PDIR/screen.changed"; } ) 2>/dev/null
    thumbs_start
    print_status ;;
  *)
    echo "usage: $(basename "$0") status | upscale on|off|toggle | perf on|off|toggle | thumbs | library | startover <id> | play <id> | open <id> | front | mythtv | rec | stop | boot | watch | health | audioshare on|off|status | glide up|down|left|right|stop | player on|off|toggle|status|check|stop|play|pause" >&2
    exit 2 ;;
esac
