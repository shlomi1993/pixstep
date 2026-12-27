import AVFoundation
import AppKit
import ViewerCore

/// Draws one picture or video with Core Animation and handles zooming, panning and the mouse.
@MainActor
final class CanvasView: NSView {
    /// What the canvas asks of its window.
    struct Actions {
        var move: (Playlist.Step) -> Void = { _ in }
        var open: ([URL]) -> Void = { _ in }
        var viewportChanged: (Viewport) -> Void = { _ in }
        var mouseMoved: () -> Void = {}
        var contextMenu: () -> NSMenu? = { nil }
    }

    var actions = Actions()
    private(set) var viewport = Viewport(imageSize: .zero, viewSize: .zero)
    private(set) var image: DecodedImage?
    private(set) var item: ImageItem?
    private var turns = 0
    /// Lets tests check the tiles without the reduced picture showing through.
    var hidesBaseForTesting = false { didSet { withoutAnimation { baseLayer.isHidden = hidesBaseForTesting } } }

    /// Holds the picture at 100% size. Panning, zooming and turning only change its position and transform.
    private let pictureLayer = CALayer()
    private let baseLayer = CALayer()
    let hdrLayer = HDRLayer()
    let tiles = TileLayer()
    private var player: AnimationPlayer?
    /// Over the first frame, which shows until the video is ready.
    private(set) var videoLayer: AVPlayerLayer?
    private var isDetailRequested = false
    private var isPreview = false
    private var swipe = Swipe()
    private var dragStart: NSPoint?

    override init(frame: NSRect) {
        super.init(frame: frame)
        let root = CALayer()
        root.masksToBounds = true
        layer = root
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        baseLayer.minificationFilter = .trilinear
        baseLayer.contentsGravity = .resize
        pictureLayer.addSublayer(baseLayer)
        pictureLayer.addSublayer(hdrLayer)
        pictureLayer.addSublayer(tiles)
        pictureLayer.isHidden = true
        root.addSublayer(pictureLayer)
        tiles.onReady = { [weak self] in self?.updateDetail() }
        registerForDraggedTypes([.fileURL])
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityIdentifier("canvas")
        setAccessibilityLabel("No picture")
        updateBackground()
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }

    // MARK: The picture

    /// Shows a picture. The zoom starts at best fit, unless this is a new version of the picture already on screen, or another
    /// page of the file.
    /// - Parameter isPreview: A stand-in, which the real picture will replace soon.
    func display(_ image: DecodedImage, item: ImageItem, turns: Int, isPreview: Bool = false) {
        let isSamePicture = self.item?.url.path == item.url.path && self.image != nil
        let keepsAnimation = isSamePicture && self.item?.version == item.version && player != nil
        self.image = image
        self.item = item
        self.turns = turns
        setAccessibilityLabel(item.name)
        setAccessibilityRoleDescription(image.video == nil ? nil : "video")
        if !keepsAnimation { player = nil }
        isDetailRequested = false
        self.isPreview = isPreview
        withoutAnimation {
            baseLayer.contents = image.bitmap.contents
            removeVideo()
            tiles.clear()
            pictureLayer.isHidden = false
            if isSamePicture, !viewport.isFit {
                viewport.setImageSize(sizeOnScreen)
            } else {
                viewport = Viewport(imageSize: sizeOnScreen, viewSize: bounds.size, enlarges: image.video != nil)
            }
            layOut()
        }
        if image.isAnimated, player == nil {
            player = AnimationPlayer(url: item.url) { [weak self] frame in
                self?.withoutAnimation { self?.baseLayer.contents = frame.contents }
            }
        }
        updateHDR()
        viewportDidChange()
    }

    /// Lights up the highlights, if the picture has any that this screen can show.
    func updateHDR() {
        if let image, let item, !isPreview { hdrLayer.show(item, over: image, on: window?.screen) } else { hdrLayer.clear() }
    }

    func show(_ video: AVPlayerLayer) {
        withoutAnimation {
            removeVideo()
            videoLayer = video
            pictureLayer.addSublayer(video)
            layOut()
        }
    }

    /// The same file under a new name.
    func rename(_ item: ImageItem) {
        self.item = item
        setAccessibilityLabel(item.name)
    }

    private func removeVideo() {
        videoLayer?.removeFromSuperlayer()
        videoLayer = nil
    }

    func clear() {
        player = nil
        image = nil
        item = nil
        setAccessibilityLabel("No picture")
        setAccessibilityRoleDescription(nil)
        withoutAnimation {
            removeVideo()
            pictureLayer.isHidden = true
            baseLayer.contents = nil
            hdrLayer.clear()
            tiles.clear()
        }
    }

    /// Turns the picture on screen, with a short animation.
    func setTurns(_ turns: Int) {
        self.turns = turns
        change { $0.setImageSize(sizeOnScreen) }
    }

    func settingsChanged() {
        updateBackground()
        updateHDR()
        guard image != nil else { return }
        change(animated: false) { $0.setImageSize(sizeOnScreen) }
    }

    /// Picture pixels per point at 100%.
    private var pixelsPerPoint: CGFloat { Preferences.actualSizeUnit == .point ? 1 : backingScale }
    private var backingScale: CGFloat { window?.backingScaleFactor ?? 2 }

    /// The upright picture in points at 100%, before the user's turns.
    private var uprightSize: CGSize {
        guard let size = image?.pixelSize else { return .zero }
        return CGSize(width: size.width / pixelsPerPoint, height: size.height / pixelsPerPoint)
    }

    private var sizeOnScreen: CGSize { turns % 2 == 0 ? uprightSize : CGSize(width: uprightSize.height, height: uprightSize.width) }

    // MARK: Zoom

    enum Zoom {
        case zoomIn, zoomOut, fit, actualSize, toggle
        case slider(CGFloat)
    }

    func zoom(_ zoom: Zoom, at point: NSPoint? = nil) {
        guard image != nil else { return }
        let anchor = point.map(anchor) ?? .zero
        var animated = true
        if case .slider = zoom { animated = false }
        change(animated: animated) { viewport in
            switch zoom {
            case .zoomIn: viewport.zoomIn(anchor: anchor)
            case .zoomOut: viewport.zoomOut(anchor: anchor)
            case .fit: viewport.fit()
            case .actualSize: viewport.setZoom(1, anchor: anchor)
            case .toggle: viewport.toggleFit(anchor: anchor)
            case .slider(let value): viewport.setSliderValue(value)
            }
        }
    }

    private func anchor(_ point: NSPoint) -> CGPoint { CGPoint(x: point.x - bounds.midX, y: point.y - bounds.midY) }

    private func change(animated: Bool = true, _ body: (inout Viewport) -> Void) {
        var changed = viewport
        body(&changed)
        viewport = changed
        CATransaction.begin()
        CATransaction.setDisableActions(!animated || !Preferences.animates || window == nil)
        CATransaction.setAnimationDuration(0.18)
        CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
        layOut()
        CATransaction.commit()
        viewportDidChange()
    }

    private func viewportDidChange() {
        updateDetail()
        window?.invalidateCursorRects(for: self)
        actions.viewportChanged(viewport)
    }

    private func withoutAnimation(_ body: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        body()
        CATransaction.commit()
    }

    // MARK: Layout

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        guard image != nil else { return }
        viewport.resize(to: newSize)
        withoutAnimation(layOut)
        viewportDidChange()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        settingsChanged()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateBackground()
    }

    private func updateBackground() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            withoutAnimation { layer?.backgroundColor = Preferences.background.color.cgColor }
        }
    }

    private func layOut() {
        let upright = CGRect(origin: .zero, size: uprightSize)
        pictureLayer.bounds = upright
        baseLayer.frame = upright
        hdrLayer.frame = upright
        videoLayer?.frame = upright
        tiles.fill(upright)
        // Corners land on whole screen pixels, so that a picture at 100% is not blurred.
        let frame = viewport.imageFrame
        let x = (frame.minX * backingScale).rounded() / backingScale
        let y = (frame.minY * backingScale).rounded() / backingScale
        pictureLayer.position = CGPoint(x: x + frame.width / 2, y: y + frame.height / 2)
        let quarter = ((turns % 4) + 4) % 4
        let rotation = [
            CGAffineTransform.identity, CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: 0), CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: 0, ty: 0),
            CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: 0, ty: 0),
        ][quarter]
        pictureLayer.setAffineTransform(rotation.scaledBy(x: viewport.zoom, y: viewport.zoom))
    }

    /// Loads more pixels when the picture is zoomed further than the version on screen can show sharply.
    private func updateDetail() {
        guard let image, let item, !image.isAnimated, image.video == nil, image.resolution < 1 else { return }
        let scale = viewport.zoom * backingScale / pixelsPerPoint
        guard scale > image.resolution * 1.02 else {
            tiles.clear()
            return
        }
        if ImageDecoder.canDecodeInFull(image.pixelSize) {
            guard !isDetailRequested else { return }
            isDetailRequested = true
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let full = try? Pictures.decoder.decode(item.url, page: item.page, maxPixel: nil)
                DispatchQueue.main.async { [weak self] in
                    guard let self, let full, self.item?.version == item.version, self.isDetailRequested else { return }
                    self.image = full
                    self.withoutAnimation { self.baseLayer.contents = full.bitmap.contents }
                    self.updateHDR()
                }
            }
        } else if let root = layer {
            let visible = tiles.convert(root.bounds.insetBy(dx: -bounds.width * 0.1, dy: -bounds.height * 0.1), from: root)
            tiles.show(item, area: visible, scale: scale)
        }
    }

    // MARK: Mouse and trackpad

    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect], owner: self))
    }

    override func mouseMoved(with event: NSEvent) { actions.mouseMoved() }

    override func resetCursorRects() {
        if image != nil, viewport.canPan { addCursorRect(bounds, cursor: .openHand) }
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        let point = convert(event.locationInWindow, from: nil)
        if event.clickCount == 2 { return zoom(.toggle, at: point) }
        dragStart = point
        if viewport.canPan { NSCursor.closedHand.push() }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let start = dragStart, viewport.canPan else { return }
        let point = convert(event.locationInWindow, from: nil)
        dragStart = point
        change(animated: false) { $0.pan(by: CGPoint(x: point.x - start.x, y: point.y - start.y)) }
    }

    override func mouseUp(with event: NSEvent) {
        if dragStart != nil, viewport.canPan { NSCursor.pop() }
        dragStart = nil
    }

    override func otherMouseDown(with event: NSEvent) {
        // The side buttons, as in Windows.
        switch event.buttonNumber {
        case 3: actions.move(.previous)
        case 4: actions.move(.next)
        default: super.otherMouseDown(with: event)
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? { actions.contextMenu() }

    override func scrollWheel(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        // A real wheel has no gesture phases, even when its driver smooths the movement.
        let isWheel = event.phase == [] && event.momentumPhase == []
        let command = event.modifierFlags.contains(.command)
        if command || (isWheel && Preferences.wheelAction == .zoom) {
            guard event.momentumPhase == [] else { return }
            let amount = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY * 0.01 : event.scrollingDeltaY * 0.12
            guard amount != 0 else { return }
            change(animated: false) { $0.setZoom($0.zoom * exp(min(max(amount, -0.5), 0.5)), anchor: anchor(point)) }
        } else if isWheel {
            if let step = swipe.wheel(event) { actions.move(step) }
        } else if viewport.canPan {
            change(animated: false) { $0.pan(by: CGPoint(x: event.scrollingDeltaX, y: -event.scrollingDeltaY)) }
        } else if let step = swipe.trackpad(event) {
            actions.move(step)
        }
    }

    override func magnify(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        change(animated: false) { $0.setZoom($0.zoom * (1 + event.magnification), anchor: anchor(point)) }
    }

    override func smartMagnify(with event: NSEvent) { zoom(.toggle, at: convert(event.locationInWindow, from: nil)) }

    /// Moves the view over a zoomed picture. Returns false if there is nowhere to go.
    func pan(x: CGFloat, y: CGFloat) -> Bool {
        guard viewport.canPan else { return false }
        change { $0.pan(by: CGPoint(x: x, y: y)) }
        return true
    }

    // MARK: Drag and drop

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { Self.files(sender).isEmpty ? [] : .generic }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let files = Self.files(sender)
        guard !files.isEmpty else { return false }
        actions.open(files)
        return true
    }

    private static func files(_ sender: NSDraggingInfo) -> [URL] {
        sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    }
}

/// Turns scrolling into single steps between pictures.
private struct Swipe {
    private var distance: CGFloat = 0
    private var hasFired = false
    private var lastWheel: TimeInterval = 0

    /// One step per two-finger swipe, in the direction the fingers push the picture.
    mutating func trackpad(_ event: NSEvent) -> Playlist.Step? {
        if event.phase == .began || event.phase == .mayBegin {
            distance = 0
            hasFired = false
        }
        guard !hasFired, event.momentumPhase == [], abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) else { return nil }
        distance += event.scrollingDeltaX
        guard abs(distance) > 50 else { return nil }
        hasFired = true
        return distance < 0 ? .next : .previous
    }

    /// One step per notch.
    mutating func wheel(_ event: NSEvent) -> Playlist.Step? {
        if event.timestamp - lastWheel > 0.3 { distance = 0 }
        lastWheel = event.timestamp
        distance += event.scrollingDeltaY
        guard abs(distance) >= (event.hasPreciseScrollingDeltas ? 20 : 1) else { return nil }
        defer { distance = 0 }
        return distance < 0 ? .next : .previous
    }
}
