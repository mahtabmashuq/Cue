# Contributing to Cue

Thanks for wanting to help. Cue is a small project, so contributions of any size matter:
a typo fix, a bug report with clear steps, or a whole feature.

## Get it building in five minutes

You do not need to compile VLC. A prebuilt engine is published with the project.

```bash
git clone https://github.com/mahtabmashuq/Cue.git
cd Cue
./Scripts/fetch-libvlc.sh        # downloads the prebuilt VLC engine (about 40 MB)
brew install xcodegen            # once
xcodegen generate
open MacMediaPlayer.xcodeproj    # then Cmd-R
```

Requirements: an Apple Silicon Mac, macOS 14 or later, and a recent Xcode.

If you want to change the VLC engine itself, see "Rebuilding the VLC engine" in the README.

## Where things live

| Folder | What is in it |
| --- | --- |
| `MacMediaPlayer/Engine` | `PlayerEngine.swift`, the only code that talks to libVLC |
| `MacMediaPlayer/Views` | The player window, floating controls (HUD), panels and playlist |
| `MacMediaPlayer/Settings` | The Settings window and stored preferences |
| `MacMediaPlayer/App` | App entry point, menus and keyboard shortcuts |
| `MacMediaPlayer/Support` | Info.plist, bridging header and the debug test hooks |
| `Scripts` | Engine staging, embedding, icon and DMG scripts |

`project.yml` is the source of truth for the Xcode project. Edit that and run
`xcodegen generate`; do not edit the `.xcodeproj` by hand.

## Finding something to work on

- Issues labelled **good first issue** are small and self-contained.
- Issues labelled **help wanted** are larger, and a comment saying you are taking one is
  appreciated so two people do not do the same work.
- Bugs you hit yourself are the best contributions. Open an issue first if the fix is not
  obvious, so we can agree on the approach.

## Making a change

1. Fork the repo and create a branch from `main`.
2. Keep each pull request to one change. Small pull requests get reviewed quickly.
3. Run the app and try your change with a real file. If you touched playback, test at least
   one MKV with subtitles and one audio-only file.
4. Describe what you changed and how you tested it. A screenshot helps for anything visual.

## Design principles

Cue aims to feel like QuickTime Player and play what VLC plays. When in doubt:

- **The video comes first.** No sidebars, toolbars or permanent chrome on the player window.
- **Mac conventions win.** Standard menus, standard shortcuts, standard Settings window.
- **Sensible defaults over options.** A new setting needs a clear reason to exist.

## Reporting bugs

Please include the Cue version, your macOS version, what you did, what you expected and what
happened. For playback problems, the file's format matters most: the output of
`ffprobe yourfile.mkv` or VLC's "Media Information" is ideal. Never upload copyrighted media.

## Licence

By contributing you agree that your contribution is licensed under GPL-2.0-or-later, the same
licence as the project.
