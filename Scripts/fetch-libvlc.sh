#!/bin/bash
# Downloads a prebuilt VLC engine into Vendor/libvlc, so you can build Cue without
# compiling VLC yourself (which takes about an hour). Apple Silicon only.
#
# The archive is the output of Scripts/stage-libvlc.sh for the VLC commit below, built
# with Scripts/vlc-build.patch applied. See README, "Rebuilding the VLC engine".
set -euo pipefail
cd "$(dirname "$0")/.."

VLC_COMMIT="5e2c745"
SHA256="8625246ec13f6276d428efec4c950820a71f0b826d694f4ba995626ad093495f"
NAME="libvlc-$VLC_COMMIT-arm64.tar.gz"
URL="https://github.com/mahtabmashuq/Cue/releases/download/libvlc-$VLC_COMMIT/$NAME"

if [ "$(uname -m)" != "arm64" ]; then
    echo "The prebuilt engine is Apple Silicon only. Build VLC from source instead (see README)." >&2
    exit 1
fi

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
echo "Downloading $NAME..."
curl -fL --progress-bar -o "$TMP/$NAME" "$URL"
echo "$SHA256  $TMP/$NAME" | shasum -a 256 -c - >/dev/null || {
    echo "Checksum mismatch, not installing." >&2
    exit 1
}
mkdir -p Vendor
rm -rf Vendor/libvlc
tar -xzf "$TMP/$NAME" -C Vendor
echo "Installed Vendor/libvlc. Now run: xcodegen generate && open MacMediaPlayer.xcodeproj"
