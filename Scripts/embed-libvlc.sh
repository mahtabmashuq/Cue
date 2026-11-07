#!/bin/bash
# Copies libvlc, libvlccore, the VLC plugin modules and shared data into the app bundle,
# using the same layout as VLC.app (Contents/Frameworks/plugins, Contents/Resources/share).
set -euo pipefail
SRC="$SRCROOT/Vendor/libvlc"
APP="$TARGET_BUILD_DIR/$WRAPPER_NAME"
FW="$APP/Contents/Frameworks"
mkdir -p "$FW" "$APP/Contents/Resources/share"
rsync -a --delete "$SRC/lib/" "$FW/" --exclude '*.la' --exclude pkgconfig --exclude 'vlc'
rsync -a --delete "$SRC/plugins/" "$FW/plugins/"
[ -d "$SRC/libexec-lua" ] && rsync -a "$SRC/libexec-lua/" "$FW/lua/"
[ -d "$SRC/share" ] && rsync -a "$SRC/share/" "$APP/Contents/Resources/share/"
# Ad-hoc sign every embedded binary so arm64 macOS will load it.
find "$FW" -name '*.dylib' -type f -print0 | xargs -0 -n 50 codesign --force --sign - --timestamp=none 2>/dev/null || true
# Build VLC's plugin cache (plugins.dat) after signing, so cached sizes and dates match.
# Without it libvlc scans all ~370 plugins on every launch.
if [ -x "$SRC/bin/vlc-cache-gen" ]; then
    rm -f "$FW/plugins/plugins.dat"
    # vlc-cache-gen can crash while tearing down after it has written the cache; only the file matters.
    VLC_LIB_PATH="$FW" "$SRC/bin/vlc-cache-gen" "$FW/plugins" >/dev/null 2>&1 || true
    if [ -s "$FW/plugins/plugins.dat" ]; then
        # Like VLC.app's codesign.sh: the cache sits in Frameworks, so it must be signed itself.
        codesign --force --sign - --timestamp=none "$FW/plugins/plugins.dat"
    else
        echo "warning: VLC plugin cache was not generated; startup will be slower"
    fi
fi
