#! /bin/bash
## Stand-in for the box's /opt/System/bin/mainmenu.sh, written for the hook tests: only the three
## stock lines the hook attaches to, in the same places and with the same indentation.
## (The box's own file is not part of this project.)

key p 110 Home

case `cat "$FAKE/mmready" 2>/dev/null` in
  0)
    ;;
  *)
        # click on the 'M' icon in left panel to reset screen
        xdotool mousemove 50 50 click 1 mousemove 0 0 >/dev/null 2>&1
    ;;
  esac

case `cat "$FAKE/killok" 2>/dev/null` in
  1) chrome -k >/dev/null;;
  esac
exit 0
