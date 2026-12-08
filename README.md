# Cue

_Cue: in film and theatre, the moment playback begins._

A native macOS player that looks and behaves like QuickTime Player, built on libvlc
(VLC 4.0) compiled from the [VideoLAN VLC source](https://github.com/videolan/vlc).

![Cue playing a video, with the floating playback controls visible](docs/screenshots/player.png)

It plays what VLC plays (MKV, AVI, WebM, DVDs, almost any subtitle format) in a window that
gets out of the way: no sidebars, no playlists, controls that fade when you stop moving.

| Playback settings | Subtitle settings |
| --- | --- |
| ![Playback settings](docs/screenshots/settings-playback.png) | ![Subtitle settings](docs/screenshots/settings-subtitles.png) |

<sub>Screenshots show [Big Buck Bunny](https://peach.blender.org), (c) Blender Foundation, licensed
under [CC BY 3.0](https://creativecommons.org/licenses/by/3.0/).</sub>

## Installing

Download the latest `Cue-<version>-arm64.dmg` from the Releases page, open it, and drag Cue
into Applications. Cue needs an Apple Silicon Mac running macOS 14 or later.

Cue is not notarised by Apple yet, so macOS blocks it the first time. To open it:

1. Double-click Cue once and dismiss the warning.
2. Open System Settings > Privacy & Security, scroll down, and click **Open Anyway**.

Or, in Terminal:

```bash
xattr -dr com.apple.quarantine /Applications/Cue.app
```

To build the DMG yourself, stage the VLC engine (see below) and run `./Scripts/make-dmg.sh`.

## Build and run

New here? [CONTRIBUTING.md](CONTRIBUTING.md) has the five-minute setup, which downloads a
prebuilt VLC engine with `./Scripts/fetch-libvlc.sh` so you do not have to compile VLC.

```bash
xcodegen generate
open MacMediaPlayer.xcodeproj   # then Cmd-R
```

The app is named Cue (bundle ID `com.mahtabmashuq.Cue`); the source folder and Xcode
target keep the internal name `MacMediaPlayer`.

The Xcode build embeds `Vendor/libvlc` (libvlc, ~370 VLC plugins, plugin cache) into
`Contents/Frameworks`, the same layout VLC.app uses.

## Settings and memory

Cue > Settings (⌘,) has General, Playback, Audio, Subtitles, Video and Advanced tabs, including
VLC engine tuning (hardware decoding, caching, subtitle rendering, ReplayGain, decoder options).
What Cue remembers between launches, and why some things are deliberately forgotten, is set out
in [docs/settings-and-memory.md](docs/settings-and-memory.md).

## Rebuilding the VLC engine

`Vendor/libvlc` is generated, not committed. It was last built from VLC commit
`5e2c7454ecd71b69369ec5d2b06a5d87eb981ffb` (7 Nov 2026) with one local change, saved as
[Scripts/vlc-build.patch](Scripts/vlc-build.patch). Apply it in the VLC checkout with
`git apply "<this project>/Scripts/vlc-build.patch"`. To rebuild from source:

```bash
cd ~/Developer/vlc/build
VLC_PATH="$HOME/Developer/vlc-python/bin" \
VLC_CONFIGURE_ARGS="--disable-sparkle --disable-macosx --disable-macosx-ui-shaders" \
  ../extras/package/macosx/build.sh -d -j 10
cd "<this project>" && ./Scripts/stage-libvlc.sh
```

Things that break the VLC build on this machine, and why the command looks like that:

- **No spaces in the path.** VLC's makefiles fail on paths like `Ai Projects/`, so the
  source lives in `~/Developer/vlc` (`vendor/vlc` here is a symlink to it).
- **Python 3.10+** is required by Meson; macOS's built-in 3.9 fails. build.sh replaces `PATH`, so
  pyenv is ignored: put a `python3` (3.10+) in a folder and pass it as `VLC_PATH`.
- **Use `-c` after any failed dependency.** build.sh only builds dependencies on its first run;
  later runs silently skip anything that failed (this once left Cue without subtitles or DVD support).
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
open --env MMP_TEST_DIR=/path/to/out -a "Cue" movie.mkv
```

Commands are sent as the distributed notification `com.mahtabmashuq.MMP.test` (object = command):
`snap <name>` (window PNGs + state JSON), `state <name>`, `menus <name>`, `ctxmenu <name>`,
`key <keycode> <chars> [shift|option]` (runs the real keyboard router), and `mouse` (reveals controls).
Window snapshots cannot include the live video layer, so the video area renders blank.

## App icon

The icon is an Icon Composer bundle, `Icon/AppIcon.icon` (macOS 26 Liquid Glass): a white play
with two outline echoes on orange, built from flat SVG layers. macOS renders the glass, the
squircle, the shadow and the Dark, Clear and Tinted variants itself; Xcode also compiles an
`.icns` fallback for macOS 14 and 15. Regenerate it with:

```bash
python3 Scripts/make-icon.py echo Icon/AppIcon.icon
```

The script also keeps the other explored concepts (`prism`, `aperture`).

Geometry rules for `echo`: the echoes grow by one constant ratio toward the viewer, stroke and
corner radius scale with each shape, the three tips are evenly spaced, and the group is centred.

Refraction is drawn into the artwork: where the far slab passes behind the near slab's glass it
is magnified (`ECHO_LENS`, default 1.22), so its edges bend like a rod seen through glass. The
`.icon` format's own refraction setting is a legacy option that macOS's app-icon renderer ignores.

## Contact

Questions, ideas or press: open an issue, or email contact@mahtabmashuq.com.

## Licence

Cue is free software, licensed under the GNU General Public License, version 2 or (at your
option) any later version. See [LICENSE](LICENSE).

Cue is built on [libVLC](https://www.videolan.org/vlc/libvlc.html) by VideoLAN. The libVLC
engine is LGPL 2.1 or later, and a full build bundles VLC plugins that are GPL (for example
x264, x265 and DVD support), which is why the app as a whole is GPL. Cue is not affiliated
with or endorsed by VideoLAN or Apple. VLC is a trademark of VideoLAN; QuickTime is a
trademark of Apple Inc.
