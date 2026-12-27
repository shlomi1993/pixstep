import AppKit
import SwiftUI
import ViewerCore

/// One viewer window: the bars, the canvas between them, and the commands from menus and keys.
@MainActor
final class ViewerWindowController: NSWindowController, NSWindowDelegate, NSMenuItemValidation {
    let model = ViewerModel()
    let canvas = CanvasView(frame: .zero)
    var onClose: ((ViewerWindowController) -> Void)?
    private(set) var slideshow: SlideshowController?
    /// Tests use another one, so that they do not replace what the user copied.
    var pasteboard = NSPasteboard.general
    private let root: RootView
    private let chrome = ChromeState()
    private var hideTimer: Timer?

    init(cascadingFrom other: NSWindow?) {
        root = RootView(canvas: canvas, model: model, chrome: chrome)
        let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: true)
        super.init(window: window)
        window.contentView = root
        window.minSize = NSSize(width: 520, height: 320)
        window.collectionBehavior = [.fullScreenPrimary]
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.delegate = self
        window.setAccessibilityIdentifier("viewer")
        window.setFrame(Self.startFrame(cascadingFrom: other), display: false)

        model.canvas = canvas
        root.browsingKey = { [weak self] in self?.handleKey($0) ?? false }
        chrome.perform = { [weak self] in self?.perform($0) }
        canvas.actions = CanvasView.Actions(
            move: { [weak self] in self?.model.move($0) },
            open: { [weak self] urls in (NSApp.delegate as? AppDelegate)?.open(urls, in: self) },
            viewportChanged: { [weak self] in self?.model.viewportChanged($0) },
            mouseMoved: { [weak self] in self?.revealBars() },
            contextMenu: { [weak self] in self?.model.current == nil ? nil : MainMenu.contextMenu() })
        model.onCurrentChange = { [weak self] in self?.currentChanged($0) }
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }

    /// Windows 7 reopens at the last size and never resizes to fit a picture. So do we.
    private static func startFrame(cascadingFrom other: NSWindow?) -> NSRect {
        let screen = (other?.screen ?? NSScreen.main)?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        if let other, !other.styleMask.contains(.fullScreen) {
            let shifted = other.frame.offsetBy(dx: 24, dy: -24)
            return screen.contains(shifted) ? shifted : NSRect(origin: NSPoint(x: screen.minX + 20, y: screen.maxY - shifted.height - 20), size: shifted.size)
        }
        if let saved = Preferences.windowFrame,
            NSScreen.screens.contains(where: { $0.visibleFrame.intersection(saved).width > 100 && $0.visibleFrame.intersection(saved).height > 100 })
        {
            return saved
        }
        let size = NSSize(width: min(1100, screen.width * 0.75), height: min(780, screen.height * 0.8))
        return NSRect(x: screen.midX - size.width / 2, y: screen.midY - size.height / 2, width: size.width, height: size.height)
    }

    private func currentChanged(_ item: ImageItem?) {
        window?.title = item?.name ?? "Pixstep"
        window?.representedURL = item?.url
        if window?.isMainWindow == true { InfoPanel.shared.show(item, onlyIfVisible: true) }
    }

    override func showWindow(_ sender: Any?) {
        super.showWindow(sender)
        currentChanged(model.current)
        window?.makeFirstResponder(canvas)
        NSApp.activate()
    }

    // MARK: Window

    func windowWillReturnUndoManager(_ window: NSWindow) -> UndoManager? { model.undoManager }

    func windowDidMove(_ notification: Notification) { saveFrame() }
    func windowDidChangeScreen(_ notification: Notification) { canvas.updateHDR() }
    func windowDidResize(_ notification: Notification) { saveFrame() }

    private func saveFrame() {
        guard let window, window.isVisible, !window.styleMask.contains(.fullScreen) else { return }
        Preferences.windowFrame = window.frame
    }

    func windowDidBecomeMain(_ notification: Notification) { InfoPanel.shared.show(model.current, onlyIfVisible: true) }

    func windowWillClose(_ notification: Notification) {
        slideshow?.end()
        hideTimer?.invalidate()
        model.close()
        onClose?(self)
    }

    func windowWillEnterFullScreen(_ notification: Notification) {
        root.barsFloat = true
        revealBars()
    }

    func windowWillExitFullScreen(_ notification: Notification) {
        hideTimer?.invalidate()
        root.barsFloat = false
        root.setBarsVisible(true)
    }

    /// In full screen the bars appear when the mouse moves and fade after two seconds.
    private func revealBars() {
        guard root.barsFloat else { return }
        root.setBarsVisible(true)
        hideTimer?.invalidate()
        hideTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.root.barsFloat else { return }
                // Never under the pointer, and never while VoiceOver may be reading them.
                if self.root.isPointerOverBars || NSWorkspace.shared.isVoiceOverEnabled { return self.revealBars() }
                self.root.setBarsVisible(false)
                NSCursor.setHiddenUntilMouseMoves(true)
            }
        }
    }

    // MARK: Keyboard

    /// Keys without ⌘. The Windows shortcuts that do not clash with macOS work too.
    override func keyDown(with event: NSEvent) {
        if !handleKey(event) { super.keyDown(with: event) }
    }

    private func handleKey(_ event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
        let characters = event.charactersIgnoringModifiers ?? ""
        // Also while the first frame is loading, which can take a moment on a slow drive.
        let isVideo = model.showsPlayback
        switch (Int(event.keyCode), modifiers) {
        case (124, []), (121, []): goToNext(nil)
        case (123, []), (116, []): goToPrevious(nil)
        case (49, []):
            if !isVideo { goToNext(nil) } else if !event.isARepeat { togglePlaying(nil) }
        case (49, .shift): goToPrevious(nil)
        case (124, .option) where model.pageCount > 1: goToNextPage(nil)
        case (123, .option) where model.pageCount > 1: goToPreviousPage(nil)
        case (124, .option) where isVideo: skipForward(nil)
        case (123, .option) where isVideo: skipBack(nil)
        case (115, []): goToFirst(nil)
        case (119, []): goToLast(nil)
        case (126, []): if !canvas.pan(x: 0, y: -80), isVideo { volumeUp(nil) }
        case (125, []): if !canvas.pan(x: 0, y: 80), isVideo { volumeDown(nil) }
        case (51, []), (117, []): deletePicture(nil)
        case (103, []): startSlideshow(nil)
        case (53, []): if window?.styleMask.contains(.fullScreen) == true { window?.toggleFullScreen(nil) }
        default:
            switch (characters, modifiers) {
            case ("+", _) where !modifiers.contains(.command), ("=", []), ("=", .command): zoomIn(nil)
            case ("-", []): zoomOut(nil)
            case ("m", []) where isVideo: toggleMuted(nil)
            case ("0", .control): zoomToFit(nil)
            case ("0", [.control, .option]): zoomToActualSize(nil)
            case (".", .control): rotateRight(nil)
            case (",", .control): rotateLeft(nil)
            default: return false
            }
        }
        return true
    }

    // MARK: Commands

    @objc func goToNext(_ sender: Any?) { model.move(.next) }
    @objc func goToPrevious(_ sender: Any?) { model.move(.previous) }
    @objc func goToFirst(_ sender: Any?) { model.move(.first) }
    @objc func goToLast(_ sender: Any?) { model.move(.last) }
    @objc func goToNextPage(_ sender: Any?) { model.movePage(by: 1) }
    @objc func goToPreviousPage(_ sender: Any?) { model.movePage(by: -1) }
    @objc func zoomToFit(_ sender: Any?) { canvas.zoom(.fit) }
    @objc func zoomToActualSize(_ sender: Any?) { canvas.zoom(.actualSize) }
    @objc func zoomIn(_ sender: Any?) { canvas.zoom(.zoomIn) }
    @objc func zoomOut(_ sender: Any?) { canvas.zoom(.zoomOut) }
    @objc func rotateLeft(_ sender: Any?) { rotate(by: -1) }
    @objc func rotateRight(_ sender: Any?) { rotate(by: 1) }
    @objc func sortByKey(_ sender: NSMenuItem) { model.sort(by: PictureOrder(SortKey.allCases[sender.tag], ascending: model.sortOrder.ascending)) }
    @objc func sortAscending(_ sender: NSMenuItem) { model.sort(by: PictureOrder(model.sortOrder.key, ascending: sender.tag == 1)) }
    @objc func toggleKeepOnTop(_ sender: Any?) { window?.level = window?.level == .floating ? .normal : .floating }
    @objc func toggleInfo(_ sender: Any?) { InfoPanel.shared.toggle(model.current) }

    @objc func togglePlaying(_ sender: Any?) { model.playback.togglePlaying() }
    @objc func skipForward(_ sender: Any?) { model.playback.skip(by: 5) }
    @objc func skipBack(_ sender: Any?) { model.playback.skip(by: -5) }
    @objc func volumeUp(_ sender: Any?) { model.playback.setVolume(model.playback.volume + 0.1) }
    @objc func volumeDown(_ sender: Any?) { model.playback.setVolume(model.playback.volume - 0.1) }
    @objc func toggleMuted(_ sender: Any?) { model.playback.toggleMuted() }

    @objc func startSlideshow(_ sender: Any?) {
        (window?.screen ?? NSScreen.main).map { startSlideshow(in: $0.frame) }
    }

    func startSlideshow(in frame: NSRect) {
        guard slideshow == nil, model.playlist.count > 0 else { return }
        model.saveRotation()
        model.isBehindSlideshow = true
        let show = SlideshowController(items: model.playlist.items, start: model.playlist.index ?? 0, frame: frame)
        show.onEnd = { [weak self] item in
            guard let self else { return }
            self.slideshow = nil
            self.model.isBehindSlideshow = false
            if let item { self.model.select(path: item.url.path) }
            self.window?.makeKeyAndOrderFront(nil)
        }
        slideshow = show
        show.begin()
    }

    /// From the bars.
    func perform(_ command: ChromeState.Command) {
        switch command {
        case .previous: goToPrevious(nil)
        case .next: goToNext(nil)
        case .previousPage: goToPreviousPage(nil)
        case .nextPage: goToNextPage(nil)
        case .slideshow: startSlideshow(nil)
        case .rotateLeft: rotateLeft(nil)
        case .rotateRight: rotateRight(nil)
        case .delete: deletePicture(nil)
        case .zoom(let zoom): canvas.zoom(zoom)
        case .open: (NSApp.delegate as? AppDelegate)?.chooseFiles(for: self)
        case .print: printPicture(nil)
        case .share: sharePicture(nil)
        case .export: exportPicture(nil)
        case .saveAs: saveAs(nil)
        case .copy: copy(nil)
        case .reveal: revealInFinder(nil)
        case .info: toggleInfo(nil)
        case .close: window?.performClose(nil)
        case .sort(let order): model.sort(by: order)
        case .openWith(let app): open(with: app)
        case .allowFolder(let folder): askForFolder(folder)
        case .playback(let action): action(model.playback)
        }
        window?.makeFirstResponder(canvas)
    }

    /// Choosing the folder in an open panel counts as permission, even after "Don't Allow".
    private func askForFolder(_ folder: URL) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.directoryURL = folder
        panel.prompt = "Allow"
        panel.message = "Choose “\(folder.lastPathComponent)” to let Pixstep step through its files."
        guard let window else { return }
        panel.beginSheetModal(for: window) { [weak self] response in
            guard response == .OK, let chosen = panel.url, let self else { return }
            if chosen.path == folder.path { self.model.index() } else { self.model.open([chosen]) }
        }
    }

    var shareAnchor: NSView { root.shareAnchor }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        let hasFile = model.current != nil
        let hasImage = model.image != nil
        let isVideo = model.isVideo
        switch item.action {
        case #selector(goToNext(_:)): return model.canGoNext
        case #selector(goToPrevious(_:)): return model.canGoPrevious
        case #selector(goToFirst(_:)), #selector(goToLast(_:)): return model.playlist.count > 1
        case #selector(goToNextPage(_:)): return model.canGoToNextPage
        case #selector(goToPreviousPage(_:)): return model.canGoToPreviousPage
        case #selector(zoomToFit(_:)): return hasImage && !model.viewport.isFit
        case #selector(zoomToActualSize(_:)): return hasImage && model.viewport.zoom != 1
        case #selector(zoomIn(_:)): return hasImage && model.viewport.zoom < Viewport.maximumZoom
        case #selector(zoomOut(_:)): return hasImage && model.viewport.zoom > model.viewport.minimumZoom
        case #selector(rotateLeft(_:)), #selector(rotateRight(_:)): return hasImage
        case #selector(exportPicture(_:)), #selector(printPicture(_:)): return hasImage && !isVideo
        case #selector(setAsDesktopPicture(_:)): return hasFile && model.current?.isVideo == false
        case #selector(togglePlaying(_:)):
            item.title = model.playback.isPlaying ? "Pause" : "Play"
            return isVideo
        case #selector(skipForward(_:)), #selector(skipBack(_:)): return isVideo
        case #selector(volumeUp(_:)), #selector(volumeDown(_:)): return isVideo && model.playback.hasSound
        case #selector(toggleMuted(_:)):
            item.state = model.playback.isMuted ? .on : .off
            return isVideo && model.playback.hasSound
        case #selector(startSlideshow(_:)), #selector(saveAs(_:)), #selector(sharePicture(_:)), #selector(revealInFinder(_:)),
            #selector(deletePicture(_:)), #selector(copy(_:)), #selector(copyPath(_:)), #selector(openWith(_:)):
            return hasFile
        case #selector(sortByKey(_:)):
            item.state = SortKey.allCases[item.tag] == model.sortOrder.key ? .on : .off
            return hasFile
        case #selector(sortAscending(_:)):
            item.state = (item.tag == 1) == model.sortOrder.ascending ? .on : .off
            return hasFile
        case #selector(toggleKeepOnTop(_:)): item.state = window?.level == .floating ? .on : .off
        case #selector(toggleInfo(_:)):
            item.title = InfoPanel.shared.isVisible ? "Hide Info" : "Get Info"
            return hasFile || InfoPanel.shared.isVisible
        default: break
        }
        return true
    }
}
