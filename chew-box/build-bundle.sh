#!/bin/bash
# Build dist/chewbox-bundle.tgz: the UI, the box scripts and install.sh.
set -e
cd "$(dirname "$0")/.."
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
mkdir -p "$T/braun" "$T/bin" dist
cp chew-box/braun/index.html chew-box/braun/app.css chew-box/braun/app.js "$T/braun/"
cp chew-box/scripts/chewbox-ctl.sh chew-box/scripts/braun-launch.sh chew-box/scripts/diagnostics.sh chew-box/scripts/chewbox-investigate.sh chew-box/scripts/apply-braun-hook.sh chew-box/scripts/apply-appnav.sh chew-box/scripts/chewbox-backup.sh "$T/bin/"
cp chew-box/scripts/install.sh "$T/install.sh"
chmod +x "$T"/bin/*.sh "$T/install.sh"
tar czf dist/chewbox-bundle.tgz -C "$T" .
echo "wrote dist/chewbox-bundle.tgz"; tar tzf dist/chewbox-bundle.tgz
