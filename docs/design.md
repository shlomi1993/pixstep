# Design

How Pixstep is built and why. Facts and measurements come from [research.md](research.md).

## Permissions

**Decision: no sandbox, hardened runtime, direct distribution, with an in-window "Allow Access"
button if macOS refuses a folder.** This is option (c), a hybrid that leans on (a).

The signature feature needs the *neighbors* of the file you opened. The sandbox grants only the file
itself, so the options differ in how often they interrupt you:

| | (a) No sandbox | (b) Sandbox with folder bookmarks | Chosen: (a) with a fallback |
|---|---|---|---|
| Ordinary folder, first time | No prompt | Open panel | No prompt |
| Desktop, Documents, Downloads, first time | One macOS prompt each | Open panel | One macOS prompt each |
| The next folder | No prompt | Open panel again | No prompt |
| If you answer "Don't Allow" | Browsing does not work | Browsing does not work | Banner with an Allow Access button |
| Mac App Store | Not possible | Possible | Not possible |
| Protection if a decoder is exploited | Lower | Higher | Lower |

Option (b) breaks the main use: every new folder would interrupt the first press of →. The cost of
our choice is that a malicious image that exploits a decoder is not contained by a sandbox. We limit
that by using only Apple's decoders, having no network code and no third-party code, and turning on
the hardened runtime with no exceptions.

The opened picture never waits for permission. It is displayed first, and the folder is read in the
background, so a macOS prompt appears over a picture that is already visible.

macOS ties a permission to the app's signature. An ad hoc signature changes with each build, so
macOS may ask again after an update. Signing with a Developer ID fixes that (see the README).

## Architecture

```mermaid
flowchart LR
  subgraph Core["ViewerCore (Swift package, no UI)"]
    Scanner[FolderScanner] --> Sort[SortEngine] --> List[Playlist]
    Watcher[FolderWatcher] --> Scanner
    Loader[ImageLoader] --> Decoder[ImageDecoder]
    Loader --> Video[VideoFile]
    Loader --> Cache[ImageCache]
    Rotation[RotationWriter]
    Geometry[Viewport]
    Slides[SlideshowSequence]
    Region[RegionDecoder]
  end
  subgraph App["Pixstep (AppKit and SwiftUI)"]
    Model[ViewerModel] --> Canvas[CanvasView, AppKit]
    Model --> Bars[Command and control bars, SwiftUI]
    Model --> Show[Slideshow window]
    Model --> Playback[Playback, AVPlayer]
    Show --> Playback
  end
  Model --> List
  Model --> Loader
  Model --> Watcher
  Canvas --> Geometry
  Canvas --> Region
```

- **ViewerCore** has no AppKit and no SwiftUI. Sorting, navigation, zoom geometry, orientation
  math and slide order are pure value types, so tests need no window.
- **The app** uses an AppKit life cycle and windows, because opening files, several windows and full
  screen need precise control. SwiftUI draws the bars, settings and info panel.

### Navigation

`Playlist` is a value type: a list, a current index and a wrap flag. The rules that matter:

- **Updating the list** finds the current picture by path, then by file ID, so a rename keeps your
  place. If the file is gone, the next surviving neighbor becomes current, or the previous one at
  the end of the list.
- **A selection** keeps only its own files. Folder changes can remove from it but never add to it.
- **Keys pressed before the folder is read** are counted and applied when the list arrives.

### Sorting

Name (natural), date modified, date created, date taken, size and kind, each ascending or
descending. Ties always fall back to the name, ascending, then to the path, so the order is stable.
Date taken needs the EXIF data of every file, so it is read in the background and cached; pictures
without one use the date modified. The order is remembered per folder, with a global default.

### Loading and caching

1. Moving to a picture first asks the cache. A hit is displayed at once.
2. Otherwise a decode starts on the urgent queue. A decode already running for prefetch is joined,
   not repeated.
3. The neighbors are prefetched: three ahead in the direction of travel and one behind.
4. Whatever is queued but no longer wanted is cancelled. A decode that has started cannot be
   interrupted, so its result goes to the cache.

- **Size:** pictures are decoded to the size of the largest attached display, not in full.
- **Memory:** the cache holds up to 1/32 of RAM, between 256 MB and 1 GB. The least recently used
  picture goes first.
- **Failures** are cached for prefetching only, so a corrupt file is not decoded over and over. Going
  to the file tries again: it may have been incomplete the first time. macOS reports a change only
  when the writer closes the file, so there is no event to rely on while it is open.
- **Shared memory:** pictures are decoded straight into an `IOSurface`, which the window server can
  read. Core Animation copies an ordinary `CGImage` on the main thread when it first appears. For a
  12-megapixel photo that took 41 ms and doubled the memory. Now it takes under 5 ms.
- **iCloud files** that are not downloaded are never prefetched, so browsing does not trigger
  downloads. They load when you reach them.

## Rendering

Core Animation layers. Metal would add code without a visible gain, because one textured rectangle
is all that is drawn. Panning and zooming only change a layer's transform.

| Picture | Best fit | Zoomed in |
|---|---|---|
| Up to 50 megapixels | Display-sized version | Full decode, swapped in when ready |
| Larger, or over 8192 px on a side | Display-sized version | Only the visible tiles are decoded, at 1/4, 1/2 or full size |
| Animated | Each frame, one decoded ahead | The same frames |
| SVG | Drawn at display size | Same |

- **100% means one picture pixel per screen pixel**, as in Windows. On Retina that looks half as
  large as in apps that use points, so there is a setting for it.
- **Best fit never enlarges.** Zoom goes from the fit size up to 1600%. Each picture starts at fit.
- **Color:** bitmaps keep their embedded profile and Core Animation converts to the display.

### HDR

An HDR picture has highlights several times brighter than white. Phones store a normal picture with a
map of how much brighter each part is (a gain map). Other files use an HDR color space (PQ or HLG), or
floating point numbers.

1. The normal version always comes first, from the same loader and cache as every other picture. Browsing
   is as fast as before, and the cache does not grow.
2. If the user stays for 0.15 seconds and the screen can show HDR, `HDRLayer` decodes the bright version
   in the background and fades it in on top.
3. Moving on removes it at once, so that the screen can leave its brighter mode. Only the picture on
   screen is ever held in HDR.

- **Core Image decodes it**, on the graphics processor. ImageIO took 4 times as long for a 12-megapixel
  JPEG with a gain map, and 2.6 seconds for a HEIC.
- **16-bit floating point, linear, in extended Display P3** is the format of the bitmap. We measured the
  brightness on an XDR display: this came out right up to 5.9 times white, and a surface in PQ did not.
- **The screen decides**, not the Mac: moving the window to a normal display takes the bright version away.
- **Copy, print and export** use the normal version, because it is the one that the canvas owns.
- **A setting** turns it off.

## Videos

A video is one more item in the list. Everything about browsing, sorting, deleting and undo is shared
with pictures, and only two things are new:

1. **`VideoFile`** reads the first frame, the length and the details with AVFoundation. The first frame
   goes through the same loader and cache as a picture, so stepping to a video is as fast.
2. **`Playback`** owns an `AVPlayer` and hands the canvas a layer, which lies over the first frame.
   Zooming, panning and turning move both.

Decisions:

- **A player is created 0.12 seconds after the video appears.** Holding → passes many videos, and
  starting a player for each would waste time and make noise.
- **A video plays when you reach it** and stops when you leave. A setting turns this off.
- **One window plays at a time.** Starting a video pauses the one in another window.
- **Only formats that macOS plays are listed**, as reported by `AVURLAsset.audiovisualTypes()`.
  `.ts` and `.mts` are also TypeScript, so the scanner looks for the start of an MPEG packet in them.
- **A video that changes while it plays** goes on if it is the same file, for example a recording that
  grows or a file that was renamed. If another file took its place, that one starts from the beginning.
- **An interrupted download** plays as far as it goes, and then a message says that the rest is missing.
- **Volume and mute** are remembered and shared by all windows.
- **In the slide show** a video fills the screen and stays until it ends, whatever the chosen speed.
- **iCloud files that are not downloaded** load in a queue of their own. A video can take minutes to
  arrive, and other files must not wait for it.

## Pages

A TIFF file can hold many pages, usually a scanned document or a fax. A bar above the controls shows
"Page 2 of 5", in the place where videos have their playback bar.

- **⌥← and ⌥→ move inside a file**, through pages or through a video. The plain arrow keys always go to
  another file, so a long document is never in the way.
- **A page is an `ImageItem` with a page number.** The number is part of the cache key, so loading in
  advance, tiles, copying, printing and exporting work for pages without code of their own.
- **`TIFFPages` reads the lists of tags itself**, because ImageIO cannot do two things: skip the
  reduced copies that some programs store next to a page, and change the orientation of any page but
  the first.
- **The zoom stays** when the page changes, to read a document at one size.

## Rotation

Windows 7 writes the rotation to the file and re-compresses some JPEGs. Pixstep also writes it, but
only by changing the orientation tag:

1. JPEG with an orientation tag: the two bytes of the tag are changed. Nothing else is.
2. TIFF: the same two bytes, of the page on screen. If the page has no such tag, its list of tags is
   written again at the end of the file with one more, and the file points to the new list.
3. Other JPEG, PNG, HEIC: ImageIO copies the file with a new tag, without re-encoding.
4. HEIC with a standard HDR gain map, such as photos from recent iPhones: ImageIO fails, or turns the
   picture and not its highlights. `HEIFRotation` changes the few bytes itself.
5. Everything else (GIF, BMP, WebP, AVIF, RAW): the view rotates and the file is not touched.

The new file is written next to the original, checked (same format, frame count and dimensions, and
the expected orientation; for TIFF also that the other pages are as they were; for pictures with a gain
map also that a small HDR version shows the same as before), then swapped in atomically. If a check
fails, the original stays. The first rotation asks whether to save rotations or only rotate the view. Saving happens when you leave
the picture, as in Windows, so turning four times writes nothing.

## Interface

```
┌───────────────────────────── beach 12.jpg ─────────────────────────────┐
│ File ▾   Print   Share   Export   Open ▾                 Sort: Name ▾ ⓘ │  command bar
├────────────────────────────────────────────────────────────────────────┤
│                                                                        │
│                    ┌──────────────────────────────┐                    │
│                    │           picture            │                    │  pale blue-white,
│                    │    fit, never above 100%     │                    │  dark gray in dark mode
│                    └──────────────────────────────┘                    │
│                                                                        │
├────────────────────────────────────────────────────────────────────────┤
│ 12 of 340     ( 🔍▾  ⤢ │ ⏮  ( ▶ )  ⏭ │ ↺  ↻ │ ✕ )     4032 × 3024  45% │  control bar
└────────────────────────────────────────────────────────────────────────┘
```

- The control bar keeps the Windows 7 order, with a larger round slide show button in the center.
  Its glass look comes from `NSVisualEffectView` and original drawing. Icons are SF Symbols.
- While a video is open, a strip above the control bar has play, position and volume. The picture
  area gives up 32 points for it. It is separate from the control bar, which keeps its Windows 7 layout.
- In full screen the picture fills the screen and the bars float over it, then fade after two
  seconds without mouse movement.
- A window never resizes itself to a picture. It reopens at its last size and position.
- Each opened file gets its own window, as in Windows 7. A setting reuses one window. Opening a
  file that is already on screen brings its window forward.
- The app quits with its last window. A setting keeps it running.

## Milestones

Each ends with a running, tested commit.

1. ViewerCore with unit tests.
2. A window that opens a file and browses its folder.
3. Zoom, pan, large pictures, animation.
4. Delete, rotate, copy, print, share, export, info.
5. Slide show, full screen, settings, menus, accessibility.
6. Integration, UI and performance tests, CI.
7. Icon, release script, README, parity report.
8. Videos.
