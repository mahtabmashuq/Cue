# Mac Media Player

A native macOS player that looks and behaves like QuickTime Player, built on libvlc
(VLC 4.0) compiled from the [VideoLAN VLC source](https://github.com/videolan/vlc).

## Build and run

```bash
xcodegen generate
open MacMediaPlayer.xcodeproj   # then Cmd-R
```

The Xcode build embeds `Vendor/libvlc` (libvlc, ~370 VLC plugins, plugin cache) into
`Contents/Frameworks`, the same layout VLC.app uses.

## Rebuilding the VLC engine

`Vendor/libvlc` is generated, not committed. To rebuild it from source:

```bash
cd ~/Developer/vlc/build
PYENV_VERSION=3.11.9 \
VLC_CONFIGURE_ARGS="--disable-sparkle --disable-macosx --disable-macosx-ui-shaders" \
  ../extras/package/macosx/build.sh -d -j 10
cd "<this project>" && ./Scripts/stage-libvlc.sh
```

Things that break the VLC build on this machine, and why the command looks like that:

- **No spaces in the path.** VLC's makefiles fail on paths like `Ai Projects/`, so the
  source lives in `~/Developer/vlc` (`vendor/vlc` here is a symlink to it).
- **Python 3.10+** is required by Meson; macOS's built-in 3.9 fails (librist, freetype2).
- **No prebuilt contribs** exist for darwin27, so every dependency (FFmpeg etc.) is built
  from source on the first run (about an hour).
- **Sparkle** (VLC.app's updater) does not build with Xcode 27 and is not needed. The
  local `extras/package/macosx/build.sh` passes `--disable-sparkle --disable-breakpad` to contribs.
- **VLC's own macOS UI** needs the Metal toolchain; this app has its own UI, so it is disabled.
  The "make VLC.app" step at the end of build.sh then fails, which is expected.

## libvlc 4 notes

- All times (`get_time`, `set_time`, `jump_time`, delays) are in **microseconds**.
- `libvlc_media_player_get_media` can return the previous item while switching files;
  the engine keeps its own reference to the current media instead.
- VLC opens a video output for audio files too, so "has video" means a real video track.

## Self-test hooks (Debug builds only)

`MacMediaPlayer/Support/UITestHooks.swift` is compiled only into Debug builds and does nothing unless
the app is launched with `MMP_TEST_DIR` set:

```bash
open --env MMP_TEST_DIR=/path/to/out -a "Mac Media Player" movie.mkv
```

Commands are sent as the distributed notification `com.mahtabmashuq.MMP.test` (object = command):
`snap <name>` (window PNGs + state JSON), `state <name>`, `menus <name>`, `ctxmenu <name>`,
`key <keycode> <chars> [shift|option]` (runs the real keyboard router), and `mouse` (reveals controls).
Window snapshots cannot include the live video layer, so the video area renders blank.
