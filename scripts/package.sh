#!/bin/bash
# Packages build/Hoardless.app into build/Hoardless.zip and build/Hoardless.dmg (drag-to-Applications),
# and writes build/SHA256SUMS.txt.
set -euo pipefail
cd "$(dirname "$0")/.."

APP="build/Hoardless.app"
[ -d "$APP" ] || { echo "Build the app first: ./scripts/build-app.sh" >&2; exit 1; }

rm -f build/Hoardless.zip build/Hoardless.dmg
# sign-and-notarize.sh may already have made a stapled zip; keep it if so.
ditto -c -k --keepParent "$APP" build/Hoardless.zip

STAGE=$(mktemp -d)
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
hdiutil create -volname "Hoardless" -srcfolder "$STAGE" -ov -format UDZO build/Hoardless.dmg >/dev/null
rm -rf "$STAGE"

(cd build && shasum -a 256 Hoardless.dmg Hoardless.zip > SHA256SUMS.txt)
echo "Packaged:"
ls -lh build/Hoardless.zip build/Hoardless.dmg
