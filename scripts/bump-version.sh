#!/bin/bash
# Sets a new app version and starts its CHANGELOG section.
#   ./scripts/bump-version.sh 0.4.0
# Then open a PR; when it is merged into main, the Release workflow publishes v0.4.0 automatically.
set -euo pipefail
cd "$(dirname "$0")/.."

NEW="${1:?Usage: $0 <new version, e.g. 0.4.0>}"
if ! [[ "$NEW" =~ ^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.]+)?$ ]]; then
    echo "Version must look like 1.2.3 (optionally 1.2.3-beta.1)" >&2
    exit 1
fi

PLIST=Resources/Info.plist
OLD=$(sed -n 's:.*<key>CFBundleShortVersionString</key><string>\(.*\)</string>.*:\1:p' "$PLIST")
BUILD=$(sed -n 's:.*<key>CFBundleVersion</key><string>\(.*\)</string>.*:\1:p' "$PLIST")
NEXT_BUILD=$((BUILD + 1))

perl -pi -e "s:(<key>CFBundleShortVersionString</key><string>)[^<]*(</string>):\${1}$NEW\${2}:" "$PLIST"
perl -pi -e "s:(<key>CFBundleVersion</key><string>)[^<]*(</string>):\${1}$NEXT_BUILD\${2}:" "$PLIST"

if [ -f CHANGELOG.md ] && ! grep -q "^## \[$NEW\]" CHANGELOG.md; then
    TODAY=$(date +%Y-%m-%d)
    # Turn what was under "Unreleased" into the new version, and leave an empty Unreleased section on top.
    perl -0pi -e "s/## \[Unreleased\]\n/## [Unreleased]\n\n## [$NEW] - $TODAY\n/" CHANGELOG.md
fi

echo "Version $OLD → $NEW (build $NEXT_BUILD)."
echo "Review CHANGELOG.md, then commit, open a PR and merge it to publish v$NEW."
