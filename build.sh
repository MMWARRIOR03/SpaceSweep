#!/bin/bash
# Builds SpaceSweep.app next to this script and opens it.
#   bash build.sh            build and open
#   bash build.sh install    also copy it to Applications
#   bash build.sh test       run the safety tests
set -euo pipefail
cd "$(dirname "$0")"

if ! xcrun --find swift >/dev/null 2>&1; then
    echo "Swift is missing. Install Xcode, or run: xcode-select --install"
    exit 1
fi
if [ "${1:-}" = "test" ]; then exec swift test; fi

echo "Building (the first time takes a minute or two)…"
swift build -c release --product SpaceSweep
binary="$(swift build -c release --show-bin-path)/SpaceSweep"

# Assemble and sign outside this folder: iCloud can add file tags that break signing.
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
app="$work/SpaceSweep.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$binary" "$app/Contents/MacOS/SpaceSweep"
cp Packaging/Info.plist "$app/Contents/Info.plist"
cp Packaging/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
xattr -cr "$app"
codesign --force --sign - "$app"

if [ "${1:-}" = "install" ]; then target="/Applications/SpaceSweep.app"; else target="$PWD/SpaceSweep.app"; fi
osascript -e 'quit app id "com.mrinalmohit.spacesweep"' >/dev/null 2>&1 || true
rm -rf "$target"
ditto "$app" "$target"
echo "Done: $target"
open "$target"
