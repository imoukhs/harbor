#!/bin/bash
# Packages build/Harbor.app into build/Harbor.dmg: open it, drag Harbor onto Applications.
set -euo pipefail
cd "$(dirname "$0")/.."

APP=build/Harbor.app
DMG=build/Harbor.dmg
[ -d "$APP" ] || HARBOR_ADHOC=1 ./build.sh

STAGE="$(mktemp -d)"
RW="$(mktemp -u).dmg"
trap 'rm -rf "$STAGE" "$RW"' EXIT

/usr/bin/ditto "$APP" "$STAGE/Harbor.app"
ln -s /Applications "$STAGE/Applications"
mkdir "$STAGE/.background"
swift scripts/dmg-background.swift "$STAGE/.background/background.png"

hdiutil create -quiet -volname "Harbor" -srcfolder "$STAGE" -fs HFS+ -format UDRW -size 200m "$RW"
DEV=$(hdiutil attach -readwrite -noverify -noautoopen "$RW" | awk '/Apple_HFS/ {print $1}')
VOL="/Volumes/Harbor"

# Lay out the window (icon left, Applications right). Skipped quietly if Finder can't be scripted.
osascript <<OSA || echo "  (window layout skipped)"
tell application "Finder"
  tell disk "Harbor"
    open
    set current view of container window to icon view
    set toolbar visible of container window to false
    set statusbar visible of container window to false
    set bounds of container window to {200, 120, 1100, 540}
    set opts to the icon view options of container window
    set arrangement of opts to not arranged
    set icon size of opts to 128
    set text size of opts to 13
    set background picture of opts to file ".background:background.png"
    set position of item "Harbor.app" of container window to {290, 195}
    set position of item "Applications" of container window to {610, 195}
    update without registering applications
    delay 1
    close
  end tell
end tell
OSA

sync
hdiutil detach -quiet "$DEV"
rm -f "$DMG"
hdiutil convert -quiet "$RW" -format UDZO -imagekey zlib-level=9 -o "$DMG"
echo "Built $DMG"
