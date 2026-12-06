#!/bin/bash
# Builds the Release app and packages it as dist/Cue-<version>-arm64.dmg.
# Needs Vendor/libvlc to be staged first (see README, "Rebuilding the VLC engine").
#
# The app is ad-hoc signed, not notarised. See README, "Installing", for what that
# means for people who download it.
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION=$(awk -F'"' '/MARKETING_VERSION/ {print $2}' project.yml)
APP="build/DerivedData/Build/Products/Release/Cue.app"
DMG="dist/Cue-$VERSION-arm64.dmg"

xcodegen generate >/dev/null
xcodebuild -project MacMediaPlayer.xcodeproj -scheme MacMediaPlayer -configuration Release \
    -derivedDataPath build/DerivedData build | grep -E "error|warning: VLC|BUILD" || true

# The embed step rewrites the VLC plugin cache on every build, which breaks the app's
# seal on incremental builds. Re-seal the bundle last. No --deep: the embedded dylibs are
# already signed, and re-signing them would make the plugin cache stale.
codesign --force --sign - "$APP"
codesign --verify --deep --strict "$APP"

STAGE=$(mktemp -d)
trap 'rm -rf "$STAGE"' EXIT
cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"
mkdir -p dist
rm -f "$DMG"
hdiutil create -quiet -volname "Cue $VERSION" -srcfolder "$STAGE" -format UDZO \
    -imagekey zlib-level=9 "$DMG"

echo "$DMG"
shasum -a 256 "$DMG"
