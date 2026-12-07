#!/bin/bash
# Builds Harbor.app into ./build
set -euo pipefail
cd "$(dirname "$0")"
swift build -c release
BIN="$(swift build -c release --show-bin-path)/Harbor"
APP=build/Harbor.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Harbor"
cp Resources/Info.plist "$APP/Contents/Info.plist"
[ -f Resources/AppIcon.icns ] && cp Resources/AppIcon.icns "$APP/Contents/Resources/"
# A stable signing identity keeps macOS permissions across rebuilds; fall back to ad-hoc.
# Public releases (HARBOR_ADHOC=1) are signed ad-hoc so no personal certificate details ship in the app.
if [ "${HARBOR_ADHOC:-0}" = 1 ]; then
  IDENTITY=""
else
  IDENTITY=$(security find-identity -v -p codesigning 2>/dev/null | grep -m1 -o '"Apple Development[^"]*"' | tr -d '"' || true)
fi
codesign --force --deep --sign "${IDENTITY:--}" "$APP" >/dev/null
if [ -n "$IDENTITY" ]; then SIGNED="development certificate"; else SIGNED="ad-hoc"; fi
echo "Built $APP (signed: $SIGNED)"
