#!/bin/bash
# Installs the libvlc build from the VLC source tree into Vendor/libvlc, laid out for the app:
#   include/   libvlc C headers
#   lib/       libvlc.dylib + libvlccore.dylib (linked by the app, embedded in Contents/Frameworks)
#   plugins/   every VLC module (codecs, demuxers, outputs, filters...)
#   share/     lua scripts, hrtfs and other runtime data
set -euo pipefail
VLC_BUILD="${VLC_BUILD:-$HOME/Developer/vlc/build}"
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/Vendor/libvlc"
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT

make -C "$VLC_BUILD" install DESTDIR="$STAGE" >/dev/null
PREFIX="$(find "$STAGE" -type d -name include -maxdepth 4 | head -1 | xargs dirname)"

rm -rf "$OUT"
mkdir -p "$OUT/lib" "$OUT/plugins" "$OUT/share"
cp -R "$PREFIX/include" "$OUT/include"
cp -a "$PREFIX"/lib/libvlc*.dylib "$OUT/lib/"
find "$PREFIX/lib/vlc/plugins" -name 'lib*_plugin.dylib' -exec cp -a {} "$OUT/plugins/" \;
[ -d "$PREFIX/lib/vlc/lua" ] && cp -R "$PREFIX/lib/vlc/lua" "$OUT/libexec-lua"
[ -d "$PREFIX/share/vlc/lua" ] && cp -R "$PREFIX/share/vlc/lua" "$OUT/share/lua"
[ -d "$ROOT/vendor/vlc/share/hrtfs" ] && cp -R "$ROOT/vendor/vlc/share/hrtfs" "$OUT/share/hrtfs"

# Point libvlc's install names at @rpath so the app finds them in Contents/Frameworks.
for lib in "$OUT"/lib/libvlc*.dylib; do
    [ -L "$lib" ] && continue
    install_name_tool -id "@rpath/$(basename "$lib")" "$lib" 2>/dev/null || true
done
for f in "$OUT"/lib/libvlc*.dylib "$OUT"/plugins/*.dylib; do
    [ -L "$f" ] && continue
    otool -L "$f" | awk 'NR>1 {print $1}' | grep -E '/libvlc(core)?\.[0-9.]*dylib$' | while read -r dep; do
        install_name_tool -change "$dep" "@rpath/$(basename "$dep")" "$f" 2>/dev/null || true
    done
    install_name_tool -add_rpath "@loader_path/.." "$f" 2>/dev/null || true
    install_name_tool -add_rpath "@loader_path" "$f" 2>/dev/null || true
done

# Plugin cache generator (VLC's vlc-cache-gen), used at build time by embed-libvlc.sh.
mkdir -p "$OUT/bin"
cp "$VLC_BUILD/bin/.libs/vlc-cache-gen" "$OUT/bin/"
install_name_tool -add_rpath "@executable_path/../lib" "$OUT/bin/vlc-cache-gen"
codesign --force -s - "$OUT/bin/vlc-cache-gen"

echo "Staged $(ls "$OUT/plugins" | wc -l | tr -d ' ') VLC plugins into $OUT"
