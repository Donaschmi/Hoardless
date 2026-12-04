#!/bin/bash
# Builds StorageCleaner.app into ./build (needs Xcode or the Command Line Tools, macOS 13+).
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release
BIN="$(swift build -c release --show-bin-path)/StorageCleaner"

APP="build/StorageCleaner.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/StorageCleaner"
cp Resources/Info.plist "$APP/Contents/Info.plist"

# Ad-hoc signature so macOS will run it locally.
codesign --force --deep --sign - "$APP"

echo "Built $APP"
echo "Run it with: open $APP"
