#!/bin/bash
# Prints the CHANGELOG.md section for a version, e.g. ./scripts/release-notes.sh 0.3.0
# Exits with an error when there is no such section.
set -euo pipefail
cd "$(dirname "$0")/.."
VERSION="${1:?Usage: $0 <version>}"
[ -f CHANGELOG.md ] || exit 1

notes=$(awk -v v="$VERSION" '
    $0 ~ "^## \\[" v "\\]" { found = 1; next }
    found && /^## \[/ { exit }
    found { print }
' CHANGELOG.md)

# Trim leading and trailing blank lines.
notes=$(printf '%s\n' "$notes" | sed -e '/./,$!d' | sed -e ':a' -e '/^\n*$/{$d;N;ba' -e '}')
[ -n "$notes" ] || exit 1
printf '%s\n' "$notes"
