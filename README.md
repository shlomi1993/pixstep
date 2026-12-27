<p align="center">
  <img src="App/Resources/Assets.xcassets/AppIcon.appiconset/icon_256x256.png" alt="Pixstep icon" width="96">
</p>

<h1 align="center">Pixstep</h1>

<p align="center">
  <b>Double-click one picture or video. Step through the whole folder.</b><br>
  A small, fast, native Mac viewer in the spirit of the classic Windows 7 one.
</p>

<p align="center">
  <a href="https://github.com/shlomi1993/pixstep/releases/latest/download/Pixstep.dmg">
    <img src="https://img.shields.io/badge/Download_for_macOS-Pixstep.dmg-0A84FF?style=for-the-badge" alt="Download Pixstep.dmg for macOS" height="48">
  </a>
</p>

<p align="center">
  <a href="https://github.com/shlomi1993/pixstep/releases/latest"><img src="https://img.shields.io/github/v/release/shlomi1993/pixstep?style=flat-square&label=latest&color=0A84FF" alt="Latest release"></a>
  <a href="https://github.com/shlomi1993/pixstep/actions/workflows/ci.yml"><img src="https://github.com/shlomi1993/pixstep/actions/workflows/ci.yml/badge.svg?branch=main" alt="CI status"></a>
  <a href="#requirements"><img src="https://img.shields.io/badge/macOS-14%2B-0A84FF?style=flat-square" alt="macOS 14 or later"></a>
  <a href="#build-and-run"><img src="https://img.shields.io/badge/Swift-5.9%2B-F05138?style=flat-square" alt="Swift 5.9 or later"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-555?style=flat-square" alt="MIT license"></a>
  <a href="docs/prompt.md"><img src="https://img.shields.io/badge/built_with-Claude_Code-D97757?style=flat-square" alt="Built with Claude Code"></a>
</p>

<table>
  <tr>
    <td width="50%" align="center"><img src="docs/images/viewer-light.png" alt="Pixstep in light mode showing picture 12 of 26, with the command bar above and the control bar below"><br><sub>Light mode</sub></td>
    <td width="50%" align="center"><img src="docs/images/viewer-dark.png" alt="The same picture in dark mode"><br><sub>Dark mode</sub></td>
  </tr>
  <tr>
    <td width="50%" align="center"><img src="docs/images/slideshow.png" alt="The slide show with its controls visible"><br><sub>Slide show</sub></td>
    <td width="50%" align="center"><img src="docs/images/video.png" alt="A video, with play, position and volume above the control bar"><br><sub>Video</sub></td>
  </tr>
</table>

Preview and QuickTime Player open the file you double-clicked and stop there. Pixstep also reads the folder around
it, so <kbd>←</kbd> and <kbd>→</kbd> take you to its neighbors. No import, no library, no setup.

## Features

- **Browse a folder from one file.** Arrow keys or buttons, wrapping at the ends. Open several files
  together to browse only those.
- **Pictures and videos together.** A video plays when you reach it and stops when you move on. Play,
  position and volume sit right below it.
- **The order you expect.** `img2` comes before `img10`, as in Finder. Sort by name, dates, date
  taken, size or kind; each folder remembers its own order.
- **Always up to date.** Files added, renamed or deleted elsewhere appear at once, without moving the
  picture you are looking at.
- **Fast.** The next picture is ready before you ask. See [Speed](#speed).
- **Zoom and pan** with the slider, wheel, pinch, ⌘+ and ⌘−, or by dragging. A 400-megapixel picture
  opens at full detail without filling your memory.
- **Rotate without loss.** Only the orientation stored in the file changes. See
  [What rotating does to your files](#what-rotating-does-to-your-files).
- **Delete to the Trash**, with undo.
- **Slide show** with three speeds, shuffle, loop and transitions. Videos play to their end.
- **The rest of the basics**: copy, print, share, export with format and quality, save as, open with,
  set as desktop picture, reveal in Finder, camera details, full screen, keep on top.
- **HDR pictures in full brightness**, on displays that can show it.
- **Private.** No network code, accounts or analytics.

**Pictures:** JPEG, PNG, GIF (animated), BMP, TIFF, HEIC, WebP, AVIF, JPEG XL, JPEG 2000, ICO, ICNS,
PSD, TGA, OpenEXR, SVG and camera RAW files that macOS supports.

**Videos:** MP4, MOV, M4V, AVI, MPEG, 3GP, DV and AVCHD (MTS, M2TS), if macOS can play what is inside.
Not MKV, WebM, WMV or FLV.

## Download

Get **[Pixstep.dmg](https://github.com/shlomi1993/pixstep/releases/latest/download/Pixstep.dmg)**,
open it and drag Pixstep into Applications. Older versions are on the
[Releases](https://github.com/shlomi1993/pixstep/releases) page.

Pixstep is not notarized by Apple, so macOS blocks it the first time:

1. Open Pixstep once and close the warning.
2. Go to **System Settings > Privacy & Security**, click **Open Anyway** next to the Pixstep message,
   and confirm.

Then [make it the default viewer](#make-it-the-default-viewer), so a double-click in Finder opens it.

## Requirements

- macOS 14 Sonoma or later, on Apple silicon or Intel.
- To build: Xcode 16 or later. [XcodeGen](https://github.com/yonaskolb/XcodeGen) is needed only after
  changing `project.yml` or adding files.

## Build and run

```sh
git clone https://github.com/shlomi1993/pixstep.git
cd pixstep
scripts/build-release.sh
open dist
```

This makes `dist/Pixstep-1.2.0.zip`. Unpack it and move Pixstep to Applications. Add `--dmg` to also
get a disk image. An app you built yourself opens without a warning. To work on the code, open
`Pixstep.xcodeproj` in Xcode and press ⌘R.

## Make it the default viewer

In Pixstep, choose **Pixstep > Settings > General**. **Make Default…** is there twice, for pictures and for
videos. macOS may ask you to confirm each file type.

For one type only: select a file in Finder, press ⌘I, choose Pixstep under **Open with**, and click
**Change All…**. The same steps with Preview or QuickTime Player switch back. Installing Pixstep changes nothing by itself.

From Terminal: `open -a Pixstep picture.jpg`, or `open -a Pixstep ~/Pictures/Holiday`.

## Keyboard shortcuts

| Browse | |
|---|---|
| <kbd>→</kbd> <kbd>Page Down</kbd> <kbd>Space</kbd> | Next. In a video, <kbd>Space</kbd> plays and pauses |
| <kbd>←</kbd> <kbd>Page Up</kbd> <kbd>⇧ Space</kbd> | Previous |
| <kbd>Home</kbd> <kbd>End</kbd> | First, last |
| <kbd>⌫</kbd> or <kbd>⌘ ⌫</kbd> | Move to Trash |
| <kbd>⌘ Z</kbd> <kbd>⇧ ⌘ Z</kbd> | Undo, redo a deletion or rotation |

| Video | |
|---|---|
| <kbd>Space</kbd> | Play, pause |
| <kbd>⌥ →</kbd> <kbd>⌥ ←</kbd> | 5 seconds forward, back |
| <kbd>↑</kbd> <kbd>↓</kbd> | Volume, unless the video is zoomed in |
| <kbd>M</kbd> | Mute |

| TIFF with several pages | |
|---|---|
| <kbd>⌥ →</kbd> <kbd>⌥ ←</kbd> | Next, previous page |

| View | |
|---|---|
| <kbd>⌘ +</kbd> <kbd>⌘ −</kbd> | Zoom in, out (also <kbd>+</kbd> <kbd>−</kbd>, the wheel, or ⌘-scroll) |
| <kbd>⌘ 0</kbd> | Actual size (also double-click) |
| <kbd>⌘ 9</kbd> | Best fit (also <kbd>⌃ 0</kbd>) |
| <kbd>↑</kbd> <kbd>↓</kbd> or drag | Move around a zoomed picture or video |
| <kbd>⌘ R</kbd> <kbd>⌘ L</kbd> | Rotate right, left (also <kbd>⌃ .</kbd> <kbd>⌃ ,</kbd>) |
| <kbd>⌃ ⌘ F</kbd> | Full screen |
| <kbd>⌥ ⌘ T</kbd> | Keep on top |

| File | |
|---|---|
| <kbd>⌘ O</kbd> <kbd>⌘ W</kbd> | Open, close |
| <kbd>⌘ C</kbd> <kbd>⌥ ⌘ C</kbd> | Copy the picture and file (of a video, the file), copy the path |
| <kbd>⌘ I</kbd> <kbd>⌘ P</kbd> | Get info, print |
| <kbd>⇧ ⌘ S</kbd> <kbd>⇧ ⌘ E</kbd> | Save as, export |
| <kbd>⇧ ⌘ R</kbd> | Reveal in Finder |

| Slide show | |
|---|---|
| <kbd>⇧ ⌘ F</kbd> or <kbd>F11</kbd> | Start. macOS may use F11 to show the desktop |
| <kbd>←</kbd> <kbd>→</kbd> <kbd>Space</kbd> <kbd>Esc</kbd> | Previous, next, pause, end |

## What rotating does to your files

The first time you rotate, Pixstep asks whether to **save rotations** or **only turn the view**. You
can change the answer in Settings. If you choose to save:

- The file is written when you move to another picture or close the window. Four turns write nothing.
- The pixels are never re-compressed. Pixstep changes the orientation stored in the file and leaves
  the rest as it was. Very old programs that ignore this value will show the picture unrotated.
- This works for JPEG, PNG, TIFF and HEIC. For other formats only the view turns, and Pixstep says so.
- The new file is checked before it replaces the old one. If anything is wrong, the old one stays.

## Permissions

Pixstep is not sandboxed, because the sandbox would let it see only the file you opened, not its
neighbors. Most folders just work.

macOS protects some places from every app: Desktop, Documents, Downloads, and external and network
drives. The first time you open a picture from one of them, macOS asks for permission. Click
**Allow**, and it will not ask again for that place. If you click **Don't Allow**, you still see the
picture you opened, and a bar offers **Allow Access…** for the rest. You can also change this under
**System Settings > Privacy & Security > Files and Folders**.

[docs/design.md](docs/design.md#permissions) explains the choice and its trade-offs.

## Speed

Measured on a 16-inch MacBook Pro (M2 Pro, 16 GB) with 12-megapixel JPEGs:

| | Typical | Slowest |
|---|---|---|
| Show the next picture (goal: under 50 ms) | 5 ms | 12 ms |
| Open a picture from Finder's request to the screen | 99 ms | 107 ms |
| The same, with a folder of 5,000 pictures fully listed | 134 ms | 155 ms |
| Show the first frame of a 4K video | 115 ms | 203 ms |
| Open a 4K video until it plays | 266 ms | 415 ms |
| Open an HDR photo until its highlights light up | 256 ms | 278 ms |
| Work per picture while holding → at 30 per second | 5 ms | 15 ms |
| Memory after stepping through 480 pictures | 540 MB | |
| Memory for a 20,000 × 20,000 picture at actual size | 350 MB | |

While holding →, 233 of 240 pictures appeared before the next key press. Decoding all of the
20,000 × 20,000 picture would take 4.6 GB. The times come from
the tests in [AppTests/PerformanceTests.swift](AppTests/PerformanceTests.swift), which run on an app
that is already open.

## Known limitations

- Finder does not tell apps how a folder is currently sorted, so Pixstep starts with name order.
- Print and Export use the page on screen of a TIFF file with several pages, and the slide show uses the first.
- HDR pictures larger than 50 megapixels, and RAW files, appear in standard brightness. So does everything
  that is printed, copied as a picture or exported.
- Turning a video only turns the view. Printing, exporting and Set as Desktop Picture work with pictures only.
- Export writes 8 bits per color channel. Save As copies the file unchanged.
- After you update a build that is not signed with a Developer ID, macOS may ask for folder access
  again.

[docs/parity.md](docs/parity.md) lists every difference from the Windows 7 viewer.

## Development

```sh
scripts/test.sh             # core, app and speed tests, under a minute
scripts/test.sh --ui        # also the UI tests, which use the mouse and keyboard
scripts/coverage.sh         # test coverage of the core
scripts/lint.sh --fix       # code style
scripts/screenshots.sh      # retakes the pictures in docs/images
xcrun swift scripts/make-icon.swift
```

`xcodebuild test -project Pixstep.xcodeproj -scheme Pixstep` runs everything too. The first time, macOS
asks for your password before it lets UI tests control the Mac.

| Folder | Contents |
|---|---|
| `Packages/ViewerCore` | Folder reading, sorting, decoding, caching, zoom math and rotation. No user interface |
| `App` | The app: AppKit windows and picture view, video playback, SwiftUI bars and settings |
| `AppTests`, `AppUITests` | Tests with real windows, and tests that click and type |
| `docs` | [Research](docs/research.md), [design](docs/design.md), the [parity report](docs/parity.md) and the [original prompt](docs/prompt.md) |

### Signing and notarizing

Builds are signed ad hoc by default. To give the app to others without the Open Anyway step you need
an Apple Developer account:

```sh
# Once: store the password for notarytool under the name "pixstep".
xcrun notarytool store-credentials pixstep --apple-id YOU@EXAMPLE.COM --team-id TEAMID

IDENTITY="Developer ID Application: Your Name (TEAMID)" scripts/build-release.sh
xcrun notarytool submit dist/Pixstep-1.2.0.zip --keychain-profile pixstep --wait
xcrun stapler staple .dist/DerivedData/Build/Products/Release/Pixstep.app
ditto -c -k --keepParent .dist/DerivedData/Build/Products/Release/Pixstep.app dist/Pixstep-1.2.0.zip
```

## License

[MIT](LICENSE). The icon and all artwork are original. Pixstep is not affiliated with or endorsed by
Microsoft; Windows is a trademark of Microsoft.
