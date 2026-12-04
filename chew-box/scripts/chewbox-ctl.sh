#!/bin/bash
# chewbox-ctl.sh — Chew Box settings helper. Lives in /home/mythtv/bin.
#
# Called by the Chew Box UI (Settings tab) and the Control4 driver, always
# with one of the fixed argument lists below. Every setting it changes can be
# switched back with the same command, and "boot" re-applies saved choices
# after a reboot (braun-launch.sh runs it).
#
#   chewbox-ctl.sh status                  key=value lines (see print_status)
#   chewbox-ctl.sh upscale on|off|toggle   MythTV playback upscaler: bicubic (on) / box default (off)
#   chewbox-ctl.sh perf on|off|toggle      CPU governor: performance (on) / what it was before (off)
#   chewbox-ctl.sh thumbs                  build small poster copies in the background
#   chewbox-ctl.sh library                 whole video library as JSON (season/episode, length, resume point)
#   chewbox-ctl.sh startover <id>          forget the saved position of library item <id>, then play it
#   chewbox-ctl.sh play <id>               play library item <id> alone (no auto-play of the next episode)
#   chewbox-ctl.sh front                   bring the Chew Box home screen in front of the MythTV menu
#   chewbox-ctl.sh boot                    re-apply saved settings, then build thumbnails
#
# Every set command prints the full status afterwards, so callers need one request.

export PATH=/opt/System/bin:/usr/local/bin:/usr/bin:/bin:$PATH
VERSION=1.3.0
STATE=${CHEWBOX_STATE:-/home/mythtv/.chewbox}
SYSCPU=${CHEWBOX_SYSCPU:-/sys/devices/system/cpu}
THUMBS=${CHEWBOX_THUMBS:-/home/mythtv/braun/thumbs}
ARTDIR=${CHEWBOX_ARTDIR:-$(readlink -f /.t/htsrv/video-metadata 2>/dev/null)}
mkdir -p "$STATE" 2>/dev/null

saved() { cat "$STATE/$1" 2>/dev/null || echo off; }
save()  { echo "$2" >"$STATE/$1" 2>/dev/null; }
as_root() { if [ "$(id -u)" = 0 ]; then "$@"; else sudo -n "$@"; fi; }
num() { tr -dc '0-9'; }

# ---------------------------------------------------------------- upscaler
# MythTV picks its video scaler from the playback profiles in the database
# (displayprofiles, value 'pref_upscale'). The box ships them all as
# 'bilinear'; 'bicubic' is MythTV's sharper GPU-shader upscaler. It only acts
# when the video is smaller than the screen (DVDs, 720p, 1080p on a 4K output)
# and is read when a video starts. Streaming apps play in Chrome and are not
# affected; the TV upscales those.
upscale_state() {
  local total other
  total=$(Mysql -N "select count(*) from displayprofiles where value='pref_upscale'" 2>/dev/null | num)
  other=$(Mysql -N "select count(*) from displayprofiles where value='pref_upscale' and data<>'bicubic'" 2>/dev/null | num)
  if [ -z "$total" ] || [ "$total" = 0 ]; then echo n/a
  elif [ "$other" = 0 ]; then echo on
  else echo off; fi
}

upscale_set() {
  case "$1" in
    on)
      # remember the box's own values once, so "off" can put them back exactly
      if [ ! -s "$STATE/upscale.backup" ]; then
        Mysql -N "select profileid, data from displayprofiles where value='pref_upscale'" \
          >"$STATE/upscale.backup" 2>/dev/null
      fi
      Mysql "update displayprofiles set data='bicubic' where value='pref_upscale'" >/dev/null 2>&1
      ;;
    off)
      # profiles the backup doesn't know (e.g. re-created by a box update) go to the stock value...
      Mysql "update displayprofiles set data='bilinear' where value='pref_upscale' and data='bicubic'" >/dev/null 2>&1
      # ...and the ones it does know get their original value back
      if [ -s "$STATE/upscale.backup" ]; then
        while read -r id data; do
          [[ "$id" =~ ^[0-9]+$ && "$data" =~ ^[a-z0-9]+$ ]] || continue
          Mysql "update displayprofiles set data='$data' where value='pref_upscale' and profileid=$id" >/dev/null 2>&1
        done <"$STATE/upscale.backup"
      fi
      ;;
  esac
  save upscale "$1"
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
# Same rows the box's get.movies list returns, plus season/episode/subtitle,
# running time and the saved resume point, in one query, so the UI needs no
# per-episode requests. Resume points live in the box's bookmarkdb table
# (bookmark-manage.sh), keyed by videometadata.hash; data is '@@@'-separated
# with the frame mark first and the frame rate seventh.
LIB_COLS="intid, ifnull(title,''), ifnull(subtitle,''), ifnull(season,0), ifnull(episode,0), ifnull(year,0), ifnull(coverfile,''), ifnull(fanart,''), ifnull(length,0)"
LIB_FROM="from videometadata where browse in (0,1) order by intid desc limit 3000"
LIB_BM="ifnull((select data from bookmarkdb b where b.signature=videometadata.hash and b.type='Video' limit 1),'')"

library() {
  local rows
  rows=$(Mysql -N "select concat_ws(char(31), $LIB_COLS, $LIB_BM) $LIB_FROM" 2>/dev/null)
  # no bookmark table yet (or other trouble): same list without resume points
  [ -n "$rows" ] || rows=$(Mysql -N "select concat_ws(char(31), $LIB_COLS, '') $LIB_FROM" 2>/dev/null)
  printf '%s\n' "$rows" | python3 -c '
import json, sys
def num(v):
    try:
        return float(v)
    except ValueError:
        return 0.0
def art(v):
    return "" if v.lower().startswith("no cover") else v
items = []
for line in sys.stdin:
    p = line.rstrip("\n").split("\x1f")
    if len(p) != 10 or not p[0].isdigit():
        continue
    bm = p[9].split("@@@")
    resume = 0
    if len(bm) >= 7 and num(bm[6]) > 0:
        resume = int(num(bm[0]) / num(bm[6]))
    items.append({"intid": p[0], "title": p[1], "subtitle": p[2],
                  "season": int(num(p[3])), "episode": int(num(p[4])),
                  "year": p[5], "coverfile": art(p[6]), "fanart": art(p[7]),
                  "length": int(num(p[8])), "resume": max(resume, 0)})
json.dump({"items": items, "full": True}, sys.stdout, separators=(",", ":"))
'
}

# Start over: clear the item's saved position with the box's own tool, then
# play it the way api://play.movies does.
# The position MythTV itself resumes from is a second copy in filemarkup
# (type 2 = bookmark), keyed by file name; bookmark-manage.sh -c leaves that
# one behind for library items, so it is removed here first. The file names
# are matched inside SQL (never pasted into the command). No table alias
# may be a lone 'v': the box's Mysql wrapper rewrites ' v ' to ' videometadata '.
startover() {
  local id="$1" hash
  [[ "$id" =~ ^[0-9]{1,9}$ ]] || { echo "startover=bad-id"; return 2; }
  Mysql "delete from filemarkup where type='2' and filename in (select filename from videometadata where intid=$id)" >/dev/null 2>&1
  Mysql "delete from filemarkup where type='2' and filename in (select substring_index(substring_index(b.data,'@@@',4),'@@@',-1) from bookmarkdb b, videometadata vm where vm.intid=$id and b.signature=vm.hash and b.type='Video')" >/dev/null 2>&1
  hash=$(Mysql -N "select hash from videometadata where intid=$id" 2>/dev/null | head -1 | tr -dc 'A-Za-z0-9')
  [ -n "$hash" ] && bookmark-manage.sh -c "$hash" >/dev/null 2>&1
  nohup movie-play -i "$id" >/dev/null 2>&1 &
  echo "startover=$id"
}

# Play one item and stop there. The box normally rolls on to the next episode
# of a series by itself, which would fight a playlist.
play_one() {
  local id="$1"
  [[ "$id" =~ ^[0-9]{1,9}$ ]] || { echo "play=bad-id"; return 2; }
  nohup movie-play -i "$id" -noautonext >/dev/null 2>&1 &
  echo "play=$id"
}

# After a video ends the box leaves the MythTV menu on top.
front() {
  DISPLAY=${DISPLAY:-:0} wmctrl -a "Modulus" >/dev/null 2>&1 && echo "front=ok" || echo "front=failed"
}

# key.home / play.stop run the box's mainmenu.sh. Stock, that script closes
# every Chrome window, the home screen included; it needs the Braun hook.
homehook_state() {
  local f=${CHEWBOX_MAINMENU:-/opt/System/bin/mainmenu.sh}
  [ -r "$f" ] || { echo n/a; return; }
  grep -qi 'braun' "$f" && echo yes || echo no
}

print_status() {
  echo "version=$VERSION"
  echo "upscale=$(upscale_state)"
  echo "perf=$(perf_state)"
  echo "thumbs=$(thumbs_count)"
  echo "homehook=$(homehook_state)"
}

toggle_of() { [ "$1" = on ] && echo off || echo on; }

case "$1 $2" in
  "status ")         print_status ;;
  "upscale on"|"upscale off")   upscale_set "$2"; print_status ;;
  "upscale toggle")  upscale_set "$(toggle_of "$(upscale_state)")"; print_status ;;
  "perf on"|"perf off")         perf_set "$2"; print_status ;;
  "perf toggle")     perf_set "$(toggle_of "$(perf_state)")"; print_status ;;
  "thumbs ")         thumbs_start; echo "thumbs_build=started"; print_status ;;
  "thumbs-run ")     thumbs_run ;;
  "library ")        library ;;
  "startover "*)     startover "$2" ;;
  "play "*)          play_one "$2" ;;
  "front ")          front ;;
  "boot ")
    [ "$(saved upscale)" = on ] && upscale_set on
    [ "$(saved perf)" = on ] && perf_set on
    thumbs_start
    print_status ;;
  *)
    echo "usage: $(basename "$0") status | upscale on|off|toggle | perf on|off|toggle | thumbs | library | startover <id> | play <id> | front | boot" >&2
    exit 2 ;;
esac
