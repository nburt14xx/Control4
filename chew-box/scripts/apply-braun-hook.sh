#!/bin/bash
## apply-braun-hook.sh — Chew Box (Braun) hook for the box's Home script. Run as mythtv.
##   bash apply-braun-hook.sh            add the hook to /opt/System/bin/mainmenu.sh
##   bash apply-braun-hook.sh --check    say what it would do; change nothing
##   bash apply-braun-hook.sh --undo     put back the box's own copy it saved
##   (a file name after the option works on that file instead; for tests)
##
## The box's mainmenu.sh runs on every Home press (remote, Control4 key.home, play.stop). Two stock
## versions are known. The older one runs "chrome -k", which closes every Chrome window, the Chew
## Box home screen included. The newer one (mms-scripts 5.0.257) runs "chrome -k live", which closes
## only app windows that are not recording and the box's own browser (/tmp/.chrome); the home
## screen (/opt/google/chrome) survives it, but MythTV is left in front. With the hook:
##   - every other Chrome (streaming apps, the box's browser and help pages) is closed as before
##     (the newer version: by the box's own "chrome -k live");
##     the home-screen kiosk (Chrome profile .../braun-kiosk) is left running;
##   - a plain Home then brings the home screen to the front. When one of the box's own flows calls
##     mainmenu.sh and then types into MythTV (app menu, voice commands, settings and disc menus),
##     MythTV is brought to the front instead, as on a stock box;
##   - the stock click at screen position 50,50 (it resets MythTV's menu) goes to MythTV, never to
##     the home screen's menu button;
##   - while a stream recording runs nothing changes (stock: Chrome is left alone then).
## It only edits a file it recognises: the three stock lines it attaches to must each be there once,
## and no other Chew Box / Braun hook may be in it (a hand-made one is never overwritten).
## Before editing it saves the box's file as ~/chewbox/backup/mainmenu.sh.stock-<md5>; --undo puts
## that back. A box update that brings back a stock mainmenu.sh is hooked again the same way by the
## Chew Box keep-alive loop (chewbox-ctl.sh watch), once the hook was applied here once.
VERSION=2
STATE=${CHEWBOX_STATE:-/home/mythtv/.chewbox}
BACKUP=${CHEWBOX_BACKUP:-/home/mythtv/chewbox/backup}
mode=apply quiet=n
while [ $# -gt 0 ]; do
  case "$1" in
    --check) mode=check ;;
    --undo)  mode=undo ;;
    --quiet) quiet=y ;;
    -*) echo "usage: $(basename "$0") [--check|--undo] [--quiet] [mainmenu.sh path]"; exit 2 ;;
    *) break ;;
  esac
  shift
done
f=${1:-/opt/System/bin/mainmenu.sh}
say() { [ "$quiet" = y ] || echo "hook: $*"; }

# replace $2 with the content of $1, keeping $2's owner and mode; as mythtv when allowed, else sudo -n
putfile() {
  local src=$1 dst=$2
  if [ -w "$dst" ] && [ -w "$(dirname "$dst")" ]; then
    cp "$src" "$dst.braun-new" && chmod --reference="$dst" "$dst.braun-new" && mv -f "$dst.braun-new" "$dst"
  else
    sudo -n sh -c 'cp "$1" "$2.braun-new" && chmod --reference="$2" "$2.braun-new" && chown --reference="$2" "$2.braun-new" && mv -f "$2.braun-new" "$2"' sh "$src" "$dst"
  fi
}

if [ "$mode" = undo ]; then
  b=$(cat "$STATE/homehook.backup" 2>/dev/null)
  [ -s "$b" ] || { say "no saved copy recorded in $STATE/homehook.backup"; exit 3; }
  grep -q 'BRAUN-HOOK' "$f" 2>/dev/null || { say "$f has no Chew Box hook; left alone"; exit 0; }
  putfile "$b" "$f" || { say "cannot write $f"; exit 7; }
  echo off >"$STATE/homehook"
  say "box's own copy put back from $b"
  exit 0
fi

[ -r "$f" ] || { say "$f not readable"; exit 2; }
if grep -q "BRAUN-HOOK v$VERSION" "$f"; then say "already present in $f"; exit 0; fi
if grep -q 'BRAUN-HOOK' "$f"; then
  say "an older Chew Box hook is in $f: run with --undo first, then again"; exit 4
fi
if grep -qi 'braun\|chewbox\|chew box' "$f"; then
  say "$f already has a hand-made Chew Box/Braun change: not touched. To use this hook instead,"
  say "put the box's own copy back first (the backup you made), then run this again."; exit 4
fi
# the three stock lines we attach to must each be there exactly once, else leave the file alone
# (the second one in either version: "chrome -k" or the newer "chrome -k live")
n1=$(grep -c '^        xdotool mousemove 50 50 click 1 mousemove 0 0 >/dev/null 2>&1$' "$f")
n2old=$(grep -c '^  1) chrome -k >/dev/null;;$' "$f")
n2live=$(grep -c '^  1) chrome -k live >/dev/null;;$' "$f")
n2=$((n2old + n2live)); live=$n2live
n3=$(grep -c '^key p 110 Home$' "$f")
if [ "$n1" != 1 ] || [ "$n2" != 1 ] || [ "$n3" != 1 ]; then
  say "$f is not the stock script we know ($n1/$n2/$n3): not touched"; exit 3
fi
[ "$mode" = check ] && { say "$f is a stock copy: the hook can be added"; exit 0; }

tmp=$(mktemp) || exit 5
trap 'rm -f "$tmp"' EXIT
awk -v ver="$VERSION" -v live="$live" '
/^key p 110 Home$/ {
  print "## BRAUN-HOOK v" ver " begin: Chew Box home screen (Chrome kiosk, profile .../braun-kiosk)."
  print "## Added by chew-box apply-braun-hook.sh; undo: bash ~/chewbox/bin/apply-braun-hook.sh --undo"
  print "function braunfront() {"
  print "# 0 = a plain Home (remote, Control4, voice \"go home\"...): show the home screen afterwards."
  print "# 1 = a box flow that calls this script and then types into MythTV: MythTV must be in front."
  print "case \"`ps -o args= -p $PPID 2>/dev/null`\" in"
  print "  *xdotool*|*\"bin/app \"*|*\"bin/app\"|*vrec.sh*|*movie-play*|*discmenu.sh*|*videocollections.sh*|*livetv.sh*|*videomgr-view*|*demo-ctl.sh*) return 1;;"
  print "  esac"
  print "return 0"
  print "}"
  print "function braunchromekill() {"
  if (live) {
  print "# the stock \"chrome -k live\" (app windows that are not recording, and the box browser in"
  print "# /tmp/.chrome; the kiosk runs from /opt/google/chrome and survives it), then the home screen or"
  print "# MythTV to the front. The snapshot finds the kiosk processes and so its window."
  } else {
  print "# like \"chrome -k\" (same process match, same lock cleanup) but the kiosk and its children survive."
  print "# One process snapshot decides both lists, so nothing the kiosk starts meanwhile is caught."
  }
  print "local snap keep kill wid"
  print "snap=`ps -ww -eo pid=,ppid=,args= 2>/dev/null`"
  print "keep=\" `echo \"$snap\" | awk '"'"'{ pid[NR]=$1; par[NR]=$2; if ($0 ~ /user-data-dir=[^ ]*braun-kiosk|braun-kiosk\\/Crash Reports/) keep[$1]=1 }"
  print "  END { do { n=0; for (i=1;i<=NR;i++) if (!(pid[i] in keep) && (par[i] in keep)) { keep[pid[i]]=1; n++ } } while (n>0); for (p in keep) print p }'"'"' | tr \"\\n\" \" \"`\""
  stockkill = live ? "chrome -k live >/dev/null" : "chrome -k >/dev/null"
  print "case \"$keep\" in"
  print "  \" \") " stockkill "; return;;   # no home screen running: stock behaviour"
  print "  esac"
  if (live) {
  print "chrome -k live >/dev/null"
  } else {
  print "kill=`echo \"$snap\" | awk -v keep=\"$keep\" '"'"'{ c=$0; sub(/^ *[0-9]+ +[0-9]+ +/, \"\", c); c=substr(c,1,60) }"
  print "  c ~ /chrome/ && c !~ /grep|kwrite|edit/ && index(keep, \" \" $1 \" \")==0 { printf \"%s \", $1 }'"'"'`"
  print "case \"$kill\" in \"\") ;; *) (sleep 0.1; sudo kill $kill >/dev/null 2>&1) & ;; esac"
  print "/bin/rm /tmp/.chrome.*.lck /tmp/chrun01 2>/dev/null"
  }
  print "if braunfront; then"
  print "  wid=`wmctrl -l -p 2>/dev/null | while read w d p rest; do case \"$keep\" in *\" $p \"*) echo $w;; esac; done | tail -1`"
  print "  case \"$wid\" in"
  print "    \"\") wmctrl -F -a Modulus >/dev/null 2>&1;;"
  print "    *) wmctrl -i -a $wid >/dev/null 2>&1;;"
  print "    esac"
  print "else"
  print "  wmctrl -F -a \"MythTV Frontend\" >/dev/null 2>&1"
  print "fi"
  print "}"
  print "## BRAUN-HOOK end"
  print ""
  print; next
}
/^        xdotool mousemove 50 50 click 1 mousemove 0 0 >\/dev\/null 2>&1$/ {
  print "        # BRAUN-HOOK: the click is meant for MythTV; when the home screen is in front, bring MythTV"
  print "        # forward for it (or skip it on a plain Home: the home screen comes back right after)"
  print "        case \"`xdotool getactivewindow getwindowname 2>/dev/null`\" in"
  print "          Modulus) braunfront || { wmctrl -F -a \"MythTV Frontend\" >/dev/null 2>&1; sleep 0.2; xdotool mousemove 50 50 click 1 mousemove 0 0 >/dev/null 2>&1; };;"
  print "          *) xdotool mousemove 50 50 click 1 mousemove 0 0 >/dev/null 2>&1;;"
  print "          esac"
  next
}
/^  1\) chrome -k( live)? >\/dev\/null;;$/ { st=$0; sub(/^  1\) /, "", st); sub(/;;$/, "", st)
  print "  1) braunchromekill;;   # BRAUN-HOOK (stock: " st ")"; next }
{ print }
' "$f" >"$tmp" || { say "could not build the new file; $f not touched"; exit 5; }
bash -n "$tmp" || { say "result does not parse; $f not touched"; exit 5; }

mkdir -p "$BACKUP" "$STATE" 2>/dev/null
b="$BACKUP/mainmenu.sh.stock-$(md5sum <"$f" | cut -c1-12)"
[ -s "$b" ] || cp -p "$f" "$b" 2>/dev/null || { say "cannot save a copy to $b; $f not touched"; exit 6; }
putfile "$tmp" "$f" || { say "cannot write $f (needs mythtv write access or sudo); not touched"; exit 7; }
echo on >"$STATE/homehook"; echo "$b" >"$STATE/homehook.backup"
say "added to $f (box's own copy saved as $b)"
exit 0
