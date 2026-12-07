#!/bin/bash
# Publishes a new Harbor version to GitHub Releases. Installed copies pick it up
# through Harbor's built-in updater.
#   ./scripts/release.sh 1.1.0 "Short note about what changed"
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="${1:?usage: scripts/release.sh <version> [notes]}"
NOTES="${2:-}"
PLIST=Resources/Info.plist

[ -z "$(git status --porcelain)" ] || { echo "Commit or stash your changes first." >&2; exit 1; }
git rev-parse "v$VERSION" >/dev/null 2>&1 && { echo "v$VERSION already exists." >&2; exit 1; }

BUILD=$(( $(/usr/libexec/PlistBuddy -c "Print CFBundleVersion" "$PLIST") + 1 ))
/usr/libexec/PlistBuddy -c "Set CFBundleShortVersionString $VERSION" "$PLIST"
/usr/libexec/PlistBuddy -c "Set CFBundleVersion $BUILD" "$PLIST"

HARBOR_ADHOC=1 ./build.sh
rm -f build/Harbor.zip
/usr/bin/ditto -c -k --keepParent build/Harbor.app build/Harbor.zip
./scripts/make-dmg.sh

git add "$PLIST"
git commit -m "Release $VERSION"
git tag "v$VERSION"
git push origin HEAD "v$VERSION"

if [ -n "$NOTES" ]; then
  gh release create "v$VERSION" build/Harbor.dmg build/Harbor.zip --title "Harbor $VERSION" --notes "$NOTES"
else
  gh release create "v$VERSION" build/Harbor.dmg build/Harbor.zip --title "Harbor $VERSION" --generate-notes
fi
echo "✓ Released Harbor $VERSION"
