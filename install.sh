#!/bin/bash
# Installs the latest Harbor release:
#   curl -fsSL https://raw.githubusercontent.com/imoukhs/harbor/main/install.sh | bash
set -euo pipefail

REPO="imoukhs/harbor"
URL="https://github.com/$REPO/releases/latest/download/Harbor.zip"
DEST="/Applications"
[ -w "$DEST" ] || DEST="$HOME/Applications"
mkdir -p "$DEST"

if [ "$(sw_vers -productVersion | cut -d. -f1)" -lt 14 ]; then
  echo "Harbor needs macOS 14 Sonoma or later." >&2; exit 1
fi

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

echo "→ Downloading Harbor…"
curl -fL --progress-bar "$URL" -o "$TMP/Harbor.zip"
/usr/bin/ditto -x -k "$TMP/Harbor.zip" "$TMP"

if pgrep -x Harbor >/dev/null; then
  echo "→ Quitting the running Harbor…"
  osascript -e 'quit app "Harbor"' 2>/dev/null || pkill -x Harbor || true
  sleep 1
fi

echo "→ Installing to $DEST…"
rm -rf "$DEST/Harbor.app"
/usr/bin/ditto "$TMP/Harbor.app" "$DEST/Harbor.app"
/usr/bin/xattr -dr com.apple.quarantine "$DEST/Harbor.app" 2>/dev/null || true

open "$DEST/Harbor.app"
echo "✓ Harbor is installed. Look for the sailboat in your menu bar."
echo "  First run: allow Accessibility and Screen Recording when asked (Harbor → Permissions)."
