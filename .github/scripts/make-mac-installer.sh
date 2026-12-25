#!/usr/bin/env bash
# Puts the Mac app in a disk image, next to a link to the Applications folder.
# Then installs it from there and checks that it starts.
#
# Usage: make-mac-installer.sh <app> <disk image>
set -euo pipefail

app=$1
image=$2
work=$(mktemp -d)
trap 'pkill -f FerryDrop.app/Contents/MacOS || true; hdiutil detach "$work/mounted" -quiet || true' EXIT

mkdir "$work/contents"
ditto "$app" "$work/contents/FerryDrop.app"
ln -s /Applications "$work/contents/Applications"
# Fails now and then while the system still scans the files.
for attempt in 1 2 3; do
  hdiutil create -volname FerryDrop -srcfolder "$work/contents" -format UDZO \
    -ov "$image" && break
  [ "$attempt" = 3 ] && exit 1
  sleep 10
done

hdiutil attach "$image" -mountpoint "$work/mounted" -nobrowse -readonly
ditto "$work/mounted/FerryDrop.app" /Applications/FerryDrop.app
codesign --verify --deep --strict --verbose=2 /Applications/FerryDrop.app
lipo -archs /Applications/FerryDrop.app/Contents/MacOS/*
open /Applications/FerryDrop.app
for _ in $(seq 30); do
  sleep 1
  if lsof -nP -iTCP:47653 -sTCP:LISTEN; then
    echo 'FerryDrop is open and ready to receive.'
    exit 0
  fi
done
pgrep -fl FerryDrop || echo 'FerryDrop closed itself.'
echo 'FerryDrop is not ready to receive.'
exit 1
