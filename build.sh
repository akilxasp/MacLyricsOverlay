#!/bin/bash
# Builds "build/Lyrics Overlay.app" (universal: Apple silicon + Intel).
# Needs Xcode or Command Line Tools (swift).
#   ./build.sh            build and sign
#   ./build.sh --install  also copy to /Applications and open it
#   ./build.sh --dmg      also make build/LyricsOverlay-<version>.dmg and .zip
set -euo pipefail
cd "$(dirname "$0")"

INSTALL=0; DMG=0
for a in "$@"; do
    case "$a" in
        --install) INSTALL=1 ;;
        --dmg) DMG=1 ;;
        *) echo "Unknown option: $a"; exit 1 ;;
    esac
done

VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" Resources/Info.plist)
FLAGS=(-c release --arch arm64 --arch x86_64)
swift build "${FLAGS[@]}"
BIN="$(swift build "${FLAGS[@]}" --show-bin-path)/LyricsOverlay"

APP="build/Lyrics Overlay.app"
rm -rf "$APP" build/LyricsOverlay.app
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/LyricsOverlay"
# SwiftPM stamps the binary with "built with SDK 13.0", and macOS then runs it in the old-style
# compatibility mode. Record the real SDK so macOS 26+ uses its current (Liquid Glass) design.
SDKVER=$(xcrun --show-sdk-version)
vtool -set-build-version macos 13.0 "$SDKVER" -replace -output "$APP/Contents/MacOS/LyricsOverlay" "$APP/Contents/MacOS/LyricsOverlay"
cp Resources/Info.plist "$APP/Contents/"
cp Resources/AppIcon.icns "$APP/Contents/Resources/"
printf "APPL????" > "$APP/Contents/PkgInfo"

ENT=Resources/LyricsOverlay.entitlements
IDENTITY=$(security find-identity -v -p codesigning | sed -n 's/.*"\(Developer ID Application:[^"]*\)".*/\1/p' | head -1)
if [ -n "$IDENTITY" ]; then
    echo "Signing with $IDENTITY"
    codesign --force --options runtime --timestamp --entitlements "$ENT" --sign "$IDENTITY" "$APP"
else
    echo "No Developer ID found: signing ad-hoc"
    codesign --force --entitlements "$ENT" --sign - "$APP"
fi
codesign --verify --deep --strict "$APP"
echo "Built $APP ($(lipo -archs "$APP/Contents/MacOS/LyricsOverlay"))"

if [ $DMG = 1 ]; then
    DMGFILE="build/LyricsOverlay-$VERSION.dmg"
    ZIPFILE="build/LyricsOverlay-$VERSION.zip"
    STAGE=$(mktemp -d)
    cp -R "$APP" "$STAGE/"
    ln -s /Applications "$STAGE/Applications"
    rm -f "$DMGFILE" "$ZIPFILE"
    hdiutil create -volname "Lyrics Overlay" -srcfolder "$STAGE" -ov -format UDZO "$DMGFILE" >/dev/null
    rm -rf "$STAGE"
    ditto -c -k --keepParent "$APP" "$ZIPFILE"
    echo "Made $DMGFILE and $ZIPFILE"
fi

if [ $INSTALL = 1 ]; then
    pkill -x LyricsOverlay || true
    sleep 1
    rm -rf "/Applications/Lyrics Overlay.app"
    cp -R "$APP" /Applications/
    open "/Applications/Lyrics Overlay.app"
    echo "Installed to /Applications/Lyrics Overlay.app"
fi
