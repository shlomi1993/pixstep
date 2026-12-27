# Parity report

How close Pixstep is to the Windows 7 photo viewer, where it differs, and why. Last checked on
27 December 2026.

**How this was checked.** Pixstep's windows were photographed by [scripts/screenshots.sh](../scripts/screenshots.sh)
and compared by eye with the [screenshot on Wikipedia][wp-shot], the best public picture of the
original. That program was not at hand to run, so behavior is compared with the sources listed in
[research.md](research.md). What no source confirms is listed under [Not confirmed](#not-confirmed).

Pixstep's own behavior was checked on the release build by a script that opened files the way Finder
does, pressed keys and buttons, and looked at the window and the files (macOS 27, Apple silicon), and
by the [UI tests](../AppUITests/ViewerUITests.swift) (macOS 15, Intel). Both start without saved
settings, in a folder the app has never seen.

## Side by side

| Pixstep, light mode | Pixstep, dark mode |
|---|---|
| ![Best fit in light mode](images/viewer-light.png) | ![Best fit in dark mode](images/viewer-dark.png) |
| ![Actual size in light mode](images/zoomed-light.png) | ![Actual size in dark mode](images/zoomed-dark.png) |

| Slide show, controls visible | Settings | A damaged file | A video | A TIFF file with pages |
|---|---|---|---|---|
| ![Slide show](images/slideshow.png) | ![Settings](images/settings.png) | ![Message for a damaged file](images/error.png) | ![A video with the playback bar](images/video.png) | ![A scanned document with the page bar](images/pages.png) |

| Part of the window | Windows 7 | Pixstep | Match |
|---|---|---|---|
| Title bar | File name and program name | File name with its icon | Close. macOS leaves out the app name |
| Command bar | File, Print, E-mail, Burn, Open; Help at the right | File, Print, Share, Export, Open; Sort and Info at the right | Same place, order and pale blue gradient |
| Picture area | Centered, `#EEF3FA` | Centered, `#EEF3FA`; dark gray in dark mode | Same |
| Control bar | Pill: zoom, fit, previous, slide show, next, rotate left, rotate right, delete | The same eight controls in the same order | Same |
| Slide show button | Large, round, glossy blue | Large, round, glossy blue, drawn from scratch | Same idea, original drawing |
| Delete button | Red ✕ | Red ✕ | Same |
| Position and size | Not shown | `12 of 26` at the left, dimensions and zoom at the right | Added, as the brief asks |

## Matches

- Open one picture, then step through its folder with ← and → or the buttons.
- Going past the last picture continues with the first. A setting turns this off.
- Several files opened together: only those are browsed.
- Another file opened later gets its own window.
- Large pictures are fitted to the window. Small ones are shown at 100% and never enlarged.
- One button switches between fit and actual size, and a slider opens above the magnifier.
- The mouse wheel zooms. The side buttons go back and forward.
- A TIFF file with several pages has a page counter and buttons at the bottom.
- The window keeps its size when the picture changes, and reopens where it was.
- A rotation is written to the file when you move on, not at once.
- The slide show is full screen, with Play, Pause, Next, Back, Shuffle, Loop, three speeds and Exit in
  its right-click menu. Loop and Medium are the defaults, and Esc ends it.
- Ctrl+0, Ctrl+. and Ctrl+, work as they did, next to the ⌘ versions.

## Different on purpose

| Topic | Windows 7 | Pixstep | Why |
|---|---|---|---|
| Videos | Not opened. Media Player was a separate program | In the same list as pictures, with a playback bar above the controls | Phones and cameras put both in one folder. The bar is hidden for pictures, so their window looks as before |
| Space on a video | Not applicable | Plays and pauses. On a picture it still means next | Every player on the Mac works like that. The arrow keys always browse |
| Size of a video | Not applicable | Fills the window, also if it has to be enlarged | Every player does. Pictures are still never enlarged |
| EXIF orientation | Ignored | Honored | Phone pictures would lie on their side |
| Animated GIF | First frame only | Plays | The old behavior was a limitation |
| Rotating a JPEG | Sometimes re-compressed | Only the orientation tag changes | Never loses quality |
| First rotation | Writes without asking | Asks once whether to save | It changes the user's files |
| Delete | Recycle Bin | Trash, and ⌘Z puts it back | macOS convention |
| E-mail, Burn | In the command bar | Share, Export | Share includes Mail. Few Macs burn discs |
| Sort order | Follows Explorer's window | Finder's name order, plus a Sort menu remembered per folder | See below |
| Dark mode | None | Follows the system | Expected on macOS |
| Slide show | No controls on screen, no transitions | Controls appear when the mouse moves; fade, slide and slow zoom | Asked for in the brief. "None" gives the original look |
| Trackpad | None | Pinch zooms. Two fingers pan a zoomed picture, or swipe to the next | Macs have trackpads |
| Full screen | Slide show only | Also a normal full-screen window | macOS convention |

## Not possible, or left out

| Topic | Why | Instead |
|---|---|---|
| Following Finder's current sort order | Finder does not say which view a folder uses. We parsed 35 `.DS_Store` files and none recorded it | Finder's default name order, and a Sort menu |
| Skipping the macOS question about Desktop, Documents and Downloads | macOS asks once per folder for every app, and no app can avoid it | The picture appears first. If you say no, a bar offers Allow Access |
| F11 on every Mac | macOS uses F11 for Show Desktop unless you change that | ⇧⌘F, or fn+F11 where it is free |
| Shift+Delete to delete permanently | Cannot be undone, and macOS apps do not do this | Delete, then empty the Trash |
| JPEG XR (`.jxr`, `.wdp`) | Apple's decoders do not read it | None |
| MKV, WebM, WMV and FLV videos | macOS has no decoder for them, and adding one means a large third-party library | They are left out of the list. Opened by name, a message explains why |
| Printing or exporting a frame of a video, or using it as the desktop picture | Left out: these commands are about pictures | Pause and take a screenshot with ⇧⌘4 |
| Saving a rotation of a video | The view turns, but the file is not changed | QuickTime Player can save it |
| Printing or exporting all pages of a TIFF file at once | Left out: these commands are about one picture | They use the page on screen. Preview does all of them |
| HDR in very large pictures (over 50 megapixels) and in RAW files | Tiles and camera previews are decoded in standard range | They appear in standard brightness |
| HDR in printed, copied and exported pictures | Most formats and programs would show them wrong | They use the standard version. Save As copies the file unchanged |
| Saving a rotation of GIF, BMP, WebP, AVIF and RAW | These cannot store it without re-encoding, or macOS cannot write it | The view turns, and a message says it was not saved. Export writes a turned copy |

## Not confirmed

No source describes these details of the original, so Pixstep's behavior is our choice:

| Detail | Pixstep |
|---|---|
| Moving a zoomed picture | Drag with an open-hand cursor, or use ↑ and ↓ |
| Double-click | Switches between fit and actual size at the pointer |
| Largest zoom | 1600% |
| Smallest zoom | Fitted to the window |
| Text of the delete question | `Move "name" to the Trash?` with Cancel and "Do not ask again" |
| Seconds per slide | 10, 5 and 3. Microsoft's embedded edition allows 3 to 10 with 5 as default |

[wp-shot]: https://en.wikipedia.org/wiki/File:Windows_Photo_Viewer.png
