#!/bin/bash
# Signs build/Hoardless.app with a Developer ID certificate, notarizes it with Apple and staples the ticket,
# then writes build/Hoardless.zip, ready to publish.
#
# Needs a paid Apple Developer account. Required environment variables:
#   DEVELOPER_ID      e.g. "Developer ID Application: Your Name (TEAMID1234)"
#   APPLE_ID          the Apple ID email used for notarization
#   APPLE_TEAM_ID     your 10-character team ID
#   APPLE_APP_PASSWORD an app-specific password from appleid.apple.com
set -euo pipefail
cd "$(dirname "$0")/.."

APP="build/Hoardless.app"
ZIP="build/Hoardless.zip"
: "${DEVELOPER_ID:?Set DEVELOPER_ID}" "${APPLE_ID:?Set APPLE_ID}" "${APPLE_TEAM_ID:?Set APPLE_TEAM_ID}" "${APPLE_APP_PASSWORD:?Set APPLE_APP_PASSWORD}"

codesign --force --deep --options runtime --timestamp --sign "$DEVELOPER_ID" "$APP"
codesign --verify --strict --verbose=2 "$APP"

ditto -c -k --keepParent "$APP" "$ZIP"
xcrun notarytool submit "$ZIP" --apple-id "$APPLE_ID" --team-id "$APPLE_TEAM_ID" \
    --password "$APPLE_APP_PASSWORD" --wait
xcrun stapler staple "$APP"

# Re-zip so the download contains the stapled app.
rm -f "$ZIP"
ditto -c -k --keepParent "$APP" "$ZIP"
spctl --assess --type execute --verbose "$APP"
echo "Signed and notarized: $ZIP"
