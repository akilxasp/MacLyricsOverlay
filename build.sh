#!/bin/bash
# Builds LyricsOverlay.app into ./build. Needs Xcode or Command Line Tools (swift).
set -euo pipefail
cd "$(dirname "$0")"
swift build -c release
APP=build/LyricsOverlay.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp "$(swift build -c release --show-bin-path)/LyricsOverlay" "$APP/Contents/MacOS/"
cp Resources/Info.plist "$APP/Contents/"
codesign --force --sign - "$APP"
echo "Built $APP. Run: open $APP"
