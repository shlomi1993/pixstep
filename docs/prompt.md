# The original prompt

Pixstep was built by Claude Code from the prompt below, given in one message at the start of the
project and reproduced as written.

---

# Mission

Build a native macOS image viewer that is as close as legally and technically possible to the classic **Windows 7 Photo Viewer**: a simple, fast, no-frills window. Its signature behavior is this: double-click one image in Finder, and in the viewer window you can move to the previous or next image in the same folder with the arrow keys or on-screen buttons, without going back to Finder.

macOS Preview does not do this well when you open a single file, and that gap is the whole reason this app exists. Getting this behavior right comes before everything else.

Repo: https://github.com/shlomi1993/simple-image-viewer. Own the whole job: research, design, implementation, testing, and documentation. Work autonomously, and ask me only if you hit a decision that is truly mine to make and can't be undone.

# The signature feature: folder browsing from a single opened image

1. When the app is opened with an image (Finder double-click, "Open With", drag onto the Dock icon, or `open -a`), it displays that image and silently builds a list of all supported images in the same folder. The current image is positioned in that list, and Left and Right arrow keys, Page Up and Page Down, Space and Shift-Space (optional), plus on-screen Previous and Next buttons move through it, wrapping at the ends as Windows does (research whether it wraps).
2. **Sort order:** Windows follows the Explorer sort order. macOS apps cannot read Finder's per-folder sort setting directly, so research what is possible and choose the best option. Ideas to evaluate: Finder-style natural localized sorting by name as the default (like `localizedStandardCompare`, so "img2" comes before "img10"), plus a sort menu (name, date modified, date created, date taken from EXIF, size, kind; ascending and descending) remembered per folder or globally. Check whether the Finder view settings stored in `.DS_Store` can be read reliably. If not, document that it can't and say what you did instead.
3. **Sandbox and permissions are the main technical trap.** A sandboxed app that is handed one file cannot read its sibling files. Research the options and choose one deliberately: (a) ship non-sandboxed, signed with the hardened runtime and notarization-ready, for direct distribution; (b) sandboxed, with a one-time folder permission prompt via `NSOpenPanel` and a security-scoped bookmark remembered per folder; (c) a hybrid. Explain the trade-offs in `docs/design.md`. My preference is the least friction: no repeated prompts for ordinary use. Whatever you choose, the feature must work in a fresh install on a Mac that has never run the app.
4. **Multiple files selected in Finder:** if the user opens several images at once, browse only that selection (as Windows does), and not the whole folder.
5. **The folder is live.** Watch it with FSEvents or a dispatch source. If images are added, removed, or renamed while the viewer is open, update the list without disturbing the current image, and keep the position stable. If the current file is deleted externally, move to the neighbor.
6. **Speed.** Navigation must feel instant. Preload and cache the next and previous images in the background (bounded memory), decode off the main thread, show a downsampled version first for large images and then swap in full resolution, and cancel stale work when the user holds down the arrow key. Target: under 50 ms to display a neighbor that is already cached, and smooth key-repeat scrolling through a folder of 5,000 photos.

# Constraints and defaults

- Platform: macOS 14+ on Apple Silicon (dev machine: M2 Pro MacBook Pro).
- Language and UI: Swift 5.9+, SwiftUI for the chrome and AppKit where needed for the image canvas (`NSView` with Core Animation layers, or a Metal-backed view if it clearly pays off). No Electron, no web views.
- Decoding: ImageIO and Core Graphics. Support JPEG, PNG, GIF (animated), BMP, TIFF, HEIC and HEIF, WebP, ICO, and camera RAW formats that ImageIO can read. Research SVG and PDF as optional extras. Respect EXIF orientation, and use color management (embedded profiles, display P3).
- Build: a reproducible Xcode project (XcodeGen or Tuist, or plain Xcode) that builds with `xcodebuild` from the command line. No third-party dependencies unless clearly justified.
- Legal: do NOT copy Microsoft's icons, bitmaps, or assets, and do not use the name "Windows Photo Viewer" or any Microsoft trademark. Pick an original app name (suggest one in the research doc) and an original app icon. Imitate the layout, behavior, and feel only.
- No cloud, accounts, analytics, or AI features.

# Phase 1: Research (write to `docs/research.md`)

1. Use web search to document the Windows 7 Photo Viewer precisely: window layout (a title bar with the file name, a top bar with the Print, E-mail, Burn, and Open commands, a central image area, and a bottom toolbar with the zoom button and slider, Best fit and Actual size, Previous, Slide show, Next, Rotate left and right, and Delete), keyboard shortcuts, mouse behavior (click and drag to pan, mouse wheel to navigate or zoom, double-click behavior), default zoom behavior (best fit that never enlarges past 100%), how the toolbar fades in and out, the slideshow with its themes and speed, how Delete and Rotate work (does rotate write to the file? lossless for JPEG?), and the right-click menu. Record source URLs and screenshots' links. Note which behaviors differ between Windows 7 and the later Windows 10 and 11 Photos app, and follow Windows 7.
2. Research how macOS apps get sibling files, FSEvents usage, `.DS_Store` limitations, UTI and document-type registration for becoming a default viewer, and Quick Look and Preview behavior so you know what the baseline is.
3. Decide where macOS conventions should win (Command shortcuts, the standard menu bar, native full-screen, Trash instead of Recycle Bin, trackpad gestures such as pinch and two-finger scroll). Rule: keep the Windows 7 look and behavior but follow macOS conventions for system integration.
4. End with a feature checklist (must, should, could).

# Phase 2: Design (write to `docs/design.md`)

- Architecture and modules. A UI-free core (`ViewerCore`: folder scanner, sort engine, navigation model with wrap and stable position, image loader and cache with prefetching, folder watcher) and a UI layer. The navigation and sorting logic must be pure and unit-testable.
- The permission and sandbox decision, with reasoning (see above).
- Rendering plan for zoom, pan, fit modes, animated GIFs, and very large images (tiled or downsampled decoding). Memory budget and cache policy.
- UI mockup description (ASCII or Mermaid) matching the Windows 7 layout. Dark and light mode following the system, though the viewer canvas should default to a neutral background as Windows 7 does. Evaluate a Windows-7-like translucent glass toolbar using native materials (`NSVisualEffectView`) with original styling.
- Milestones that each produce a running, committed app.

# Phase 3: Implementation

**Viewing**
- Best fit by default (shrink to fit, never enlarge beyond 100%), Actual size (100%), zoom by slider, buttons, Command plus and minus, pinch, Command-scroll, and a zoom percentage display. Click and drag to pan when zoomed. Smooth animated transitions that can be turned off. Display file name, position ("12 of 340"), and dimensions somewhere unobtrusive.
- Window behavior: remembers its size and position, resizes sensibly to a newly opened image (research Windows 7's behavior), full-screen mode, and an always-on-top option (optional).
- Toolbar: Previous, Slideshow, Next, Rotate left, Rotate right, Delete, zoom controls. It auto-hides in full-screen and slideshow, and reappears on mouse movement.

**Actions**
- Delete moves to the Trash (with a native confirmation as Windows does, plus Undo support via Command-Z where `NSUndoManager` and the Trash allow), then advances to the next image.
- Rotate left and right: first research and then follow Windows 7 behavior. Implement lossless JPEG rotation (or an EXIF orientation update) when saving, and keep a view-only rotate mode as an option. Never silently degrade the user's original image. Warn once, and describe the policy in the README.
- Copy (the image to the pasteboard and the file as a file reference), Print, Share (the macOS share sheet in place of "E-mail"), Reveal in Finder, Open With, Set as Desktop Background (optional), Save As and Export (with format and quality), and a Get Info panel with the basic metadata and EXIF data.
- Slideshow: full-screen, with the speed setting and shuffle and loop toggles, plus a couple of simple original transitions. Esc to exit, arrows to move.

**macOS integration**
- Register as a viewer for common image types, so it can be chosen in "Open With" and as the default app. Open files passed on the command line and via Apple events (including many at once). Drag and drop images or folders onto the window or Dock icon. Open a folder directly (start at its first image). Open Recent.
- Native menu bar with correct shortcuts, a Settings window (default sort, wrap, background color, rotate policy, slideshow options), a proper About panel, full accessibility support (labels for all buttons, VoiceOver announcing the file name and position when navigating), and complete keyboard navigation.
- Hardened runtime, ad hoc signed for development, notarization instructions in the README.

# Phase 4: Testing and verification (do not skip)

1. **Unit tests** for ViewerCore: sorting (natural order, unicode names including Hebrew, case, dates, ties), navigation (wrap, ends, deletion of the current item, insertion, rename, stable position), selection-only browsing, folder scanning with mixed file types, hidden files, symlinks, and package contents, cache eviction, and prefetch cancellation. Aim for at least 85% coverage of the core and report it.
2. **Integration tests:** generate a temp folder of test images (many sizes and formats, including EXIF-rotated JPEGs, animated GIFs, a huge 20,000×20,000 image, corrupt files, and zero-byte files) and verify that the app never crashes and shows a clear error for unreadable images while navigation continues.
3. **UI tests** (XCUITest) that launch the app with a file argument, press the right arrow key several times, and assert on the displayed file name and position, plus delete, rotate, and zoom flows. Also test opening a file from a folder the app has never been granted access to, and prove that the signature feature works on a first run, under the permission model you chose.
4. **Performance tests** (`measure {}`) for the budgets above, including a folder of 5,000 images.
5. **Manual visual verification:** build and launch, take screenshots (light and dark mode, best fit and zoomed, a toolbar visible, slideshow), and compare against real Windows 7 Photo Viewer screenshots. Write `docs/parity.md` listing matches, differences, and reasons.
6. Run `xcodebuild test` from the command line until it is green, keep a lint config clean, and add GitHub Actions CI on a macOS runner.

# Process rules

- Keep a task list and work in small milestones. Commit after each one using Conventional Commits. Prefer feature branches and PRs. Never force-push.
- Add a proper `.gitignore`. Commit no build products, secrets, or large binary test images (generate them in tests).
- When requirements are ambiguous, copy real Windows 7 behavior, record the choice in the docs, and move on.
- If something is infeasible, record it in `docs/parity.md` with the reason and an alternative. Do not silently drop it.
- Before declaring done, re-read this prompt and check each requirement against the running app, with the single-file-to-folder browsing flow on a fresh setup checked most carefully.

# Deliverables

- A working, buildable app in the repo. `README.md` with screenshots, features, build and run instructions, keyboard shortcuts, how to set it as the default image app, the permission model, and known limitations. `LICENSE` (default MIT unless I say otherwise). `docs/research.md`, `docs/design.md`, `docs/parity.md`. A script that builds a release `.app` zip (get inspiration from the README.md files of https://github.com/shlomi1993/easynotepad and https://github.com/shlomi1993/appaint).
- A final summary: what was built, test results and coverage, performance numbers, parity gaps, and suggested next steps.
