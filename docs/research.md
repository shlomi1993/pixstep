# Research

What the Windows 7 photo viewer does, what macOS allows, and which side wins where they
conflict. Researched on 26 December 2026.

Every Windows claim carries a confidence mark:

| Mark | Meaning |
|---|---|
| **[S]** | Stated by a linked source |
| **[P]** | Seen in a screenshot of the real program |
| **[M]** | Measured on this project's development Mac |
| **[?]** | No source found. We picked a behavior and say so |

Microsoft has taken its Windows 7 help pages offline, and no Windows 7 machine was available, so
some details could not be confirmed. They are marked **[?]** and not presented as fact.

## 1. The Windows 7 viewer

### Window layout

The best public screenshot is the one on Wikipedia ([file page][wp-shot]). It shows the program
running on Windows 10, which ships the same viewer. From top to bottom **[P]**:

1. **Title bar**: `file name - program name`, with no picture count or dimensions.
2. **Command bar**: `File ▾`, `Print ▾`, `E-mail`, `Burn ▾`, `Open ▾`, and a round help button at
   the far right, on a pale blue gradient.
3. **Picture area**: the picture centered on a pale blue-white background.
4. **Control bar**: one centered, pill-shaped group, in this order: magnifier with a drop-down
   (zoom slider), actual size / fit toggle, previous, a large round slide show button, next,
   rotate counterclockwise, rotate clockwise, a separator, and a red ✕ for delete.

The control bar is a fixed strip below the picture. It does not float over it **[P]**, and we found
no source describing it fading in a normal window. The viewer has no full-screen mode other than
the slide show.

### Behavior

| Topic | Windows 7 | Mark | Source |
|---|---|---|---|
| Browsing | Opening one picture lets ← and → step through its folder | [S] | [shortcuts][keys], [selection][multi] |
| Wrapping | Goes from the last picture to the first | [S], weak | A user report; the XP viewer is documented as "looping through images" ([Wikipedia][wp]) |
| Order | Meant to follow Explorer's order; users report cases where it does not | [S], weak | [Eleven Forum][order] |
| Several files selected | One window that cycles through only those files | [S] | [WinHelpOnline][multi] |
| A second file opened later | Opens another window | [S], weak | [AnandTech thread][windows] asking how to stop it |
| Mouse wheel | Zooms, and there is no setting to change it | [S] | [Microsoft support reply][wheel] |
| Mouse buttons 4 and 5 | Previous and next picture | [S] | [same thread][wheel] |
| Fit and actual size | One button that switches between "Fit to window" and "Actual size" | [S], [P] | [Microsoft Q&A][fit] |
| Small pictures | Shown at 100%, not enlarged | [S], for XP | [Wikipedia][wp] |
| Background | `#EEF3FA`, changeable only in the registry | [S] | [Winaero][bg] |
| TIFF with several pages | A counter such as "Page 1/24" at the bottom, with Next buttons | [S], weak | A user report on the [Adobe forum][tiff] |
| Animated GIF | Shows only the first frame | [S] | [Wikipedia][wp] |
| EXIF orientation | Ignored. Windows 8 was the first to honor it | [S] | [Impulse Adventure][exif], [HTC support][htc] |
| Rotate | Rewrites the file; the tester closed the window to make it save | [S] | [Test on Unique Photo][rot] |
| Rotate quality | Lossless if both sides are multiples of 8 (16 with chroma subsampling), otherwise re-compressed | [S] | [same test][rot], [GDI+ docs][gdi] |
| Drag to pan, double-click, zoom limits, window size, delete confirmation text | Not documented anywhere we could read | [?] | |

Keyboard shortcuts **[S]** ([list][keys]): ← → previous and next, `+` `-` zoom, Ctrl+0 fit to
window, Ctrl+. and Ctrl+, rotate, Delete, Shift+Delete delete permanently, Alt+Enter properties,
Ctrl+C copy the file, Ctrl+S e-mail, Alt+O open with. F11 for the slide show comes from user
comments only ([AddictiveTips][at]).

### Slide show

- Full screen. Esc ends it **[S]** ([Tips.net][slides]).
- There is no toolbar in the source, only a right-click menu: Play, Pause, Next, Back, Shuffle,
  Loop, Slow, Medium, Fast, Exit. Loop is on and the speed is Medium by default **[S]**
  ([Tips.net][slides]).
- **Themes were removed.** Vista's gallery had them; the Windows 7 viewer "does not support themes
  or rich transitions" **[S]** ([features removed in Windows 7][removed]).
- The exact seconds per speed are not documented for the desktop. Microsoft's embedded version
  allows 3 to 10 seconds with a default of 5 **[S]** ([Compact 7 registry settings][ce]). We use
  those three numbers: Slow 10 s, Medium 5 s, Fast 3 s.

### Windows 10 and 11 Photos differ, and we follow Windows 7

| | Windows 7 | Photos (10 and 11) |
|---|---|---|
| Mouse wheel | Zoom only | [Zoom or previous/next, as a setting][wheel10] |
| Controls | Fixed strip under the picture | Overlay toolbar and a filmstrip ([Microsoft][photos]) |
| EXIF orientation | Ignored | Honored |
| Slide show | Shuffle and three speeds | [Windows 11 removed both][ss11] |

We leave Windows 7 behind in two places on purpose: we honor EXIF orientation and we play animated
GIFs. The brief asks for both, and the old behavior was a limitation, not a feature.

## 2. macOS

### The baseline: Preview and Quick Look

- **Preview** opens one image and stops there. The arrow keys do not move to the next file unless
  you selected several files first ([Apple Community][preview]).
- **Quick Look** does step through a folder with the arrow keys, but only while Finder is in front
  with the file selected.

This gap is why the app exists.

### Reading the neighbors of an opened file

- **Sandboxed apps** get access to exactly the file the user opened. Folder access needs an open
  panel, and a security-scoped bookmark to keep it ([Apple][sandbox], [forum][sandbox2]).
- **Apps without the sandbox** can list any folder the user can read, with no prompt, except the
  folders macOS protects separately: Desktop, Documents, Downloads, removable drives and network
  drives. For those, macOS asks once per folder and remembers the answer
  ([Apple][downloads], [Eclectic Light][tcc]).

The decision and its trade-offs are in [design.md](design.md#permissions).

### Can Finder's sort order be read?

**Not reliably, so Pixstep does not try.**

- `.DS_Store` is undocumented. The best description is [reverse-engineered][ds]. A folder's view
  settings usually sit in its *parent's* `.DS_Store`.
- **[M]** We parsed 35 `.DS_Store` files on the development Mac (macOS 27). All of them parsed. Of 49
  folders with view settings, 25 had a list-view sort column and 17 an icon-view arrangement, but
  **none** recorded which view the folder actually uses. With two possible sort settings and no way
  to tell which is on screen, a reader would have to guess.
- Folders the user never adjusted have no record, Finder writes the file late, and nothing in it
  covered Gallery view.
- AppleScript can ask Finder for a list view's sort column, but only through a permission prompt,
  and there is no equivalent for the other views ([mailing list][as]).

Instead, the default is Finder's own name order (`localizedStandardCompare`, so `img2` comes before
`img10`), and a Sort menu whose choice is remembered per folder.

### Watching a folder

FSEvents and a dispatch source can both report that a folder changed
([forum][fsevents], [Apple guide][fsguide]). A dispatch source on a folder does not fire when a file
is rewritten in place. FSEvents with file events does, so we use FSEvents and rescan on each batch.
Network drives only report changes made by this Mac, so we also rescan when the app becomes active.

### Becoming the default viewer

Declare document types with uniform type identifiers in `Info.plist`. We use the `Alternate` rank so
that installing the app does not take files away from Preview. The user can switch in Finder's Get
Info window, or the app can ask macOS through `NSWorkspace.setDefaultApplication` ([Apple][default]).

### Formats

**[M]** ImageIO on macOS 27 reads 62 types, including JPEG, PNG, GIF, BMP, TIFF, HEIC, WebP, ICO,
AVIF, JPEG XL, JPEG 2000, PSD and the camera RAW formats.

- **SVG**: ImageIO cannot read it, but `NSImage` lists `public.svg-image` among its supported types
  and draws it. Supported as an extra.
- **PDF**: left out. A PDF is a multi-page document, the Windows viewer did not open them, and
  Preview is better at it.
- **JPEG XR** (`.jxr`, `.wdp`): Windows reads it, ImageIO does not. Not supported.

### Measurements that shaped the design

**[M]**, M2 Pro, 16 GB:

| Test | Result |
|---|---|
| Decode a 12-megapixel JPEG | 38 ms at full size, 92 ms when also resized to 3456 px |
| 24 of those in parallel | 321 ms, about 13 ms each |
| 20,000 × 20,000 JPEG, downsampled to 4096 px | 754 ms, 260 MB peak |
| The same file, decoded in full | 1,672 ms, **4,585 MB** peak |
| The same file, one 2048 px region (crop first, then draw) | 194 ms, **37 MB** peak |
| Reach every page of a TIFF file that also has reduced copies | ImageIO counts only the pages but numbers all images, so it shows a copy and never the last page. Unlinking the copies in memory fixes both |
| Change the orientation tag of one TIFF page | ImageIO always changes the first page |
| Change the orientation tag without touching pixels | Works for JPEG, PNG, TIFF, HEIC. ImageIO refuses for GIF, BMP, AVIF |

Three conclusions: prefetch in parallel, never decode a very large picture in full, and save
rotation as an orientation tag.

## 3. Where macOS wins

The rule: Windows 7 look and behavior, macOS conventions for system integration.

| Topic | Windows 7 | Pixstep |
|---|---|---|
| Shortcuts | Ctrl | ⌘. The Ctrl versions that do not clash also work |
| ⌘0 and ⌘9 | Ctrl+0 fits | ⌘0 is actual size and ⌘9 fits, as in Preview. ⌃0 still fits |
| Delete | Recycle Bin | Trash, with ⌘Z to undo |
| Shift+Delete | Deletes permanently | Not offered |
| E-mail | Opens a mail | Share sheet, which includes Mail |
| Burn | Burns a disc | Replaced by Export |
| Full screen | Slide show only | Native full screen too |
| Two-finger scroll | None | Pans when zoomed in, swipes between pictures when not. A real mouse wheel zooms |
| Pinch | None | Zooms |
| Help button | Help | Get Info. Help is in the menu bar |

## 4. Name

**Pixstep**: stepping through pictures. A web search for apps with that name found none; that is not
a trademark search. "Riffle" was the first choice, but it is
[an existing Mac image browser][riffle].

## 5. Feature checklist

The two open items are listed in the [parity report](parity.md#not-possible-or-left-out).

**Must**

- [x] Open one file, browse its folder with keys and buttons, wrapping at the ends
- [x] Works on first run with no setup
- [x] Several files opened together: browse only those
- [x] Natural name order, sort menu, remembered per folder
- [x] Live folder updates that never disturb the current picture
- [x] Prefetching, bounded cache, cancellation, under 50 ms for a cached neighbor
- [x] Best fit, actual size, zoom, pan
- [x] Rotate without loss, delete to the Trash with undo
- [x] Clear error for unreadable files, and browsing continues
- [x] EXIF orientation, color profiles, animated GIF

**Should**

- [x] Slide show with speed, shuffle, loop and transitions
- [x] Full screen with controls that hide themselves
- [x] Copy, print, share, reveal, open with, save as, export, info panel
- [x] Settings, Open Recent, drag and drop, folders
- [x] VoiceOver labels and announcements
- [x] Very large pictures at 100% in bounded memory

**Could**

- [x] Always on top, set as desktop picture, SVG
- [x] Paging through multi-page TIFF files
- [ ] HDR display

[wp]: https://en.wikipedia.org/wiki/Windows_Photo_Viewer
[wp-shot]: https://en.wikipedia.org/wiki/File:Windows_Photo_Viewer.png
[keys]: https://blogs.heysayanbro.com/2016/07/list-of-all-shortcut-keys-of-windows-7.html
[multi]: https://www.winhelponline.com/blog/windows-photo-viewer-instances-multiple-files-previewed-windows-10/
[tiff]: https://community.adobe.com/t5/Photoshop/Multiple-Pages-in-one-TIF-file/m-p/4722436
[order]: https://www.elevenforum.com/t/way-to-get-photo-viewer-to-scroll-in-same-order-of-folder.22069/
[windows]: https://forums.anandtech.com/threads/disable-multiple-windows-of-photo-viewer.2376841/post-36234786
[wheel]: https://learn.microsoft.com/en-us/answers/a/4221015
[fit]: https://learn.microsoft.com/en-us/answers/a/3019787
[bg]: https://winaero.com/windows-photo-viewer-background-color
[exif]: http://www.impulseadventure.com/photo/exif-orientation.html
[htc]: https://www.htc.com/us/support/htc-10/faq/portrait-shots-display-in-landscape-on-pc.html
[rot]: https://www.uniquephoto.com/community/qa/are-rotations-in-windows-photo-viewer-lossless-for-jpeg-files
[gdi]: https://learn.microsoft.com/en-us/windows/win32/gdiplus/-gdiplus-transforming-a-jpeg-image-without-loss-of-information-use
[at]: https://www.addictivetips.com/windows-tips/windows-photo-viewer-7-for-windows-7
[slides]: https://windows.tips.net/T012555_Understanding_Windows_Slide_Show.html
[removed]: https://en.wikipedia.org/wiki/List_of_features_removed_in_Windows_7
[ce]: https://learn.microsoft.com/en-us/previous-versions/windows/embedded/gg158137(v=winembedded.70)
[wheel10]: https://www.winhelponline.com/blog/photos-app-scroll-zoom-prev-next-image-wheel-settings/
[photos]: https://support.microsoft.com/en-us/windows/apps/photos/view-photos-with-photo-viewer
[ss11]: https://learn.microsoft.com/en-us/answers/questions/5627163/how-can-i-start-a-photo-slideshow-with-random-sequ
[preview]: https://discussions.apple.com/thread/252337356
[sandbox]: https://developer.apple.com/documentation/security/accessing-files-from-the-macos-app-sandbox
[sandbox2]: https://developer.apple.com/forums/thread/769345
[downloads]: https://developer.apple.com/documentation/bundleresources/information-property-list/nsdownloadsfolderusagedescription
[tcc]: https://eclecticlight.co/2025/11/08/explainer-permissions-privacy-and-tcc/
[ds]: https://metacpan.org/dist/Mac-Finder-DSStore/view/DSStoreFormat.pod
[as]: https://lists.apple.com/archives/applescript-users/2014/Sep/msg00183.html
[fsevents]: https://developer.apple.com/forums/thread/115387
[fsguide]: https://developer.apple.com/library/archive/documentation/Darwin/Conceptual/FSEvents_ProgGuide/UsingtheFSEventsFramework/UsingtheFSEventsFramework.html
[default]: https://developer.apple.com/documentation/appkit/nsworkspace
[riffle]: https://mac.softpedia.com/get/Graphics/Riffle.shtml
