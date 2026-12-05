#! /bin/bash
## Stand-in for the box's /opt/System/bin/modbrowser, written for the apply-appnav.sh tests: only
## the stock flags line it edits, with the same indentation, and a launch line that uses it.
## (The box's own file is not part of this project.)

function runapp() {
    # optimized chrome options (see also 'chrome' script)
    copts="--no-default-browser-check --no-first-run"
    copts="$copts --remote-debugging-port=9222"
    echo "$chromerun $kiosk $copts --user-data-dir=$udd $urlstr"
}
chromerun=/tmp/chrome.Netflix0 kiosk=--kiosk udd=/home/mythtv/.streamaccts/Netflix urlstr=https://www.netflix.com
runapp
