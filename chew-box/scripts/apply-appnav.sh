#!/bin/bash
## apply-appnav.sh — Chew Box: arrow keys highlight and press links and buttons in the streaming apps.
## Run as mythtv.
##   bash apply-appnav.sh            add Chrome's spatial navigation to the box's app launcher
##   bash apply-appnav.sh --check    say what it would do; change nothing
##   bash apply-appnav.sh --undo     put back the box's own copy it saved
##   (a file name after the option works on that file instead; for tests)
##
## Many app pages are built for a mouse: the arrows only scroll them. Chrome's spatial navigation
## (--enable-spatial-navigation) makes the arrows move a highlight between the page's links and
## buttons and OK press the highlighted one. Pages that use the arrows themselves (the video
## players, TV-style app pages) keep them: Chrome only moves the highlight when a page leaves an
## arrow alone. The home screen is not affected (braun-launch.sh starts it with its own flags).
##
## Every app window (and the box's web browser) is started by the box's modbrowser script, which
## builds its Chrome flags in one stock line:
##       copts="--no-default-browser-check --no-first-run"
## This adds the flag to that line, nothing else. It only edits a file it recognises: that line
## must be there exactly once, and the file must not have the flag already (a hand-made change is
## never overwritten). Before editing it saves the box's file as
## ~/chewbox/backup/modbrowser.stock-<md5>; --undo puts that back. Apps opened after the change
## have it; one already open keeps its flags until it is opened again. A box update that brings
## back a stock modbrowser gets the flag again from the Chew Box keep-alive loop
## (chewbox-ctl.sh watch), once it was added here once.
VERSION=1
STATE=${CHEWBOX_STATE:-/home/mythtv/.chewbox}
BACKUP=${CHEWBOX_BACKUP:-/home/mythtv/chewbox/backup}
FLAG=--enable-spatial-navigation
mode=apply quiet=n
while [ $# -gt 0 ]; do
  case "$1" in
    --check) mode=check ;;
    --undo)  mode=undo ;;
    --quiet) quiet=y ;;
    -*) echo "usage: $(basename "$0") [--check|--undo] [--quiet] [modbrowser path]"; exit 2 ;;
    *) break ;;
  esac
  shift
done
f=${1:-/opt/System/bin/modbrowser}
# a link is edited where it points (the link itself stays)
[ -L "$f" ] && f=$(readlink -f "$f")
say() { [ "$quiet" = y ] || echo "appnav: $*"; }

# replace $2 with the content of $1, keeping $2's owner and mode; as mythtv when allowed, else sudo -n
putfile() {
  local src=$1 dst=$2
  if [ -w "$dst" ] && [ -w "$(dirname "$dst")" ]; then
    cp "$src" "$dst.chewbox-new" && chmod --reference="$dst" "$dst.chewbox-new" && mv -f "$dst.chewbox-new" "$dst"
  else
    sudo -n sh -c 'cp "$1" "$2.chewbox-new" && chmod --reference="$2" "$2.chewbox-new" && chown --reference="$2" "$2.chewbox-new" && mv -f "$2.chewbox-new" "$2"' sh "$src" "$dst"
  fi
}

if [ "$mode" = undo ]; then
  b=$(cat "$STATE/appnav.backup" 2>/dev/null)
  [ -s "$b" ] || { say "no saved copy recorded in $STATE/appnav.backup"; exit 3; }
  grep -q 'CHEWBOX-APPNAV' "$f" 2>/dev/null || { say "$f has no Chew Box change; left alone"; exit 0; }
  putfile "$b" "$f" || { say "cannot write $f"; exit 7; }
  echo off >"$STATE/appnav"
  say "box's own copy put back from $b (apps opened from now on start without it)"
  exit 0
fi

[ -r "$f" ] || { say "$f not readable"; exit 2; }
if grep -q "CHEWBOX-APPNAV v$VERSION" "$f"; then say "already present in $f"; exit 0; fi
if grep -q 'CHEWBOX-APPNAV' "$f"; then
  say "an older Chew Box change is in $f: run with --undo first, then again"; exit 4
fi
if grep -q -- "$FLAG" "$f"; then
  say "$f already has $FLAG (a change made by hand, or the box's own): not touched"; exit 4
fi
n=$(grep -c '^    copts="--no-default-browser-check --no-first-run"$' "$f")
if [ "$n" != 1 ]; then
  say "$f is not the stock script we know ($n): not touched"; exit 3
fi
[ "$mode" = check ] && { say "$f is a stock copy: the flag can be added"; exit 0; }

tmp=$(mktemp) || exit 5
trap 'rm -f "$tmp"' EXIT
awk -v ver="$VERSION" -v flag="$FLAG" '
/^    copts="--no-default-browser-check --no-first-run"$/ {
  print "    copts=\"--no-default-browser-check --no-first-run " flag "\"   # CHEWBOX-APPNAV v" ver " (stock: no " flag "); undo: bash ~/chewbox/bin/apply-appnav.sh --undo"
  next
}
{ print }
' "$f" >"$tmp" || { say "could not build the new file; $f not touched"; exit 5; }
bash -n "$tmp" || { say "result does not parse; $f not touched"; exit 5; }
[ "$(grep -c 'CHEWBOX-APPNAV' "$tmp")" = 1 ] || { say "could not build the new file; $f not touched"; exit 5; }

mkdir -p "$BACKUP" "$STATE" 2>/dev/null
b="$BACKUP/modbrowser.stock-$(md5sum <"$f" | cut -c1-12)"
[ -s "$b" ] || cp -p "$f" "$b" 2>/dev/null || { say "cannot save a copy to $b; $f not touched"; exit 6; }
putfile "$tmp" "$f" || { say "cannot write $f (needs mythtv write access or sudo); not touched"; exit 7; }
echo on >"$STATE/appnav"; echo "$b" >"$STATE/appnav.backup"
say "added to $f (box's own copy saved as $b); apps opened from now on have it"
exit 0
