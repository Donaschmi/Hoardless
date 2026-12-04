#!/bin/bash
# Builds Hoardless.app into ./build (needs Xcode or the Command Line Tools, macOS 13+).
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release
BIN="$(swift build -c release --show-bin-path)/Hoardless"

APP="build/Hoardless.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Hoardless"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

# Ad-hoc signature so macOS will run it locally.
codesign --force --deep --sign - "$APP"

echo "Built $APP"
echo "Run it with: open $APP"
