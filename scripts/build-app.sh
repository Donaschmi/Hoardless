#!/bin/bash
# Builds Hoardless.app into ./build (needs Xcode or the Command Line Tools, macOS 13+).
#   UNIVERSAL=1 ./scripts/build-app.sh   builds for Apple silicon and Intel (needs Xcode)
set -euo pipefail
cd "$(dirname "$0")/.."

BIN=""
SWIFT_ARGS=(-c release)
if [ "${UNIVERSAL:-0}" = "1" ]; then
    SWIFT_ARGS+=(--arch arm64 --arch x86_64)
fi

if swift build "${SWIFT_ARGS[@]}"; then
    BIN="$(swift build "${SWIFT_ARGS[@]}" --show-bin-path)/Hoardless"
else
    # Fallback for broken or partial Command Line Tools installs (SwiftPM can't read Package.swift,
    # or the newest SDK needs SwiftUI macros that only ship with Xcode): compile directly with swiftc,
    # trying each installed SDK from newest to oldest.
    echo "swift build failed, compiling directly with swiftc instead…" >&2
    mkdir -p .build/manual
    SDKS=()
    if SDK=$(xcrun --show-sdk-path 2>/dev/null); then SDKS+=("$SDK"); fi
    for SDK in $(ls -d /Library/Developer/CommandLineTools/SDKs/MacOSX[0-9]*.sdk 2>/dev/null | sort -r); do
        # Older SDKs don't work with current Swift compilers (and can hang the compiler), so skip them.
        MAJOR=$(basename "$SDK" | sed -E 's/^MacOSX([0-9]+).*/\1/')
        if [ "$MAJOR" -ge 15 ]; then SDKS+=("$SDK"); fi
    done
    for SDK in "${SDKS[@]}"; do
        echo "Trying SDK $SDK" >&2
        if swiftc -O -swift-version 5 -sdk "$SDK" -target "$(uname -m)-apple-macosx13.0" \
            -parse-as-library -module-name Hoardless Sources/Hoardless/*.swift \
            -o .build/manual/Hoardless; then
            BIN=".build/manual/Hoardless"
            break
        fi
    done
    if [ -z "$BIN" ]; then
        echo "Build failed with every SDK. Reinstalling the Command Line Tools or installing Xcode usually fixes this." >&2
        exit 1
    fi
fi

APP="build/Hoardless.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Hoardless"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cp -R Resources/*.lproj "$APP/Contents/Resources/"

# Ad-hoc signature so macOS will run it locally. Release builds are re-signed by sign-and-notarize.sh.
codesign --force --deep --sign - "$APP"

echo "Built $APP"
echo "Run it with: open $APP"
