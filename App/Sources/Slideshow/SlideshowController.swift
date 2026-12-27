import AppKit
import SwiftUI
import ViewerCore

/// A full-screen slide show in its own window.
@MainActor
final class SlideshowController: NSObject, ObservableObject, NSWindowDelegate {
    @Published private(set) var isPlaying = true
    @Published private(set) var current: ImageItem?
    @Published private(set) var areControlsVisible = false
    /// Called with the picture that was on screen last.
    var onEnd: ((ImageItem?) -> Void)?

    let items: [ImageItem]
    private var sequence: SlideshowSequence
    private var random = SystemRandomNumberGenerator()
    private let window: SlideshowWindow
    private let stage = SlideStage()
    private var request: ImageLoader.Request?
    private var timer: Timer?
    private var hideTimer: Timer?
    private var activity: NSObjectProtocol?
    private var failuresInARow = 0
    private var hasEnded = false
    private let owner = -Int.random(in: 1...Int.max)

    init(items: [ImageItem], start: Int, frame: NSRect) {
        self.items = items
        sequence = SlideshowSequence(
            count: items.count, start: start, shuffled: Preferences.slideshowShuffles, loops: Preferences.slideshowLoops, using: &random)
        window = SlideshowWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        super.init()
        window.isReleasedWhenClosed = false
        window.backgroundColor = .black
        window.level = .normal
        window.collectionBehavior = [.fullScreenAuxiliary, .moveToActiveSpace]
        window.title = "Slide Show"
        window.setAccessibilityIdentifier("slideshow")
        window.delegate = self
        window.setFrame(frame, display: false)
        window.contentView = stage
        stage.frame = NSRect(origin: .zero, size: frame.size)
        stage.install(controls: NSHostingView(rootView: SlideshowControls(show: self)))
        window.onKey = { [weak self] in self?.handleKey($0) ?? false }
        stage.onMouseMoved = { [weak self] in self?.revealControls() }
        stage.onClick = { [weak self] in self?.next() }
        stage.makeMenu = { [weak self] in self?.menu() }
    }

    func begin() {
        NSApp.presentationOptions = [.autoHideMenuBar, .autoHideDock]
        activity = ProcessInfo.processInfo.beginActivity(options: [.idleDisplaySleepDisabled, .userInitiated], reason: "Slide show")
        window.makeKeyAndOrderFront(nil)
        NSCursor.setHiddenUntilMouseMoves(true)
        if let index = sequence.current { show(items[index], forward: true) }
    }

    func end() {
        guard !hasEnded else { return }
        hasEnded = true
        timer?.invalidate()
        hideTimer?.invalidate()
        request?.cancel()
        stage.stop()
        Pictures.loader.prefetch([], owner: owner)
        activity.map(ProcessInfo.processInfo.endActivity)
        NSApp.presentationOptions = []
        window.orderOut(nil)
        onEnd?(current)
    }

    func windowDidResignKey(_ notification: Notification) { if !hasEnded { hideControls() } }

    // MARK: Moving

    func next() { if let index = sequence.advance(using: &random) { show(items[index], forward: true) } else { end() } }
    func previous() { if let index = sequence.goBack() { show(items[index], forward: false) } }

    func togglePlaying() {
        isPlaying.toggle()
        if let video = stage.playback { isPlaying ? video.play() : video.pause() }
        if isPlaying { schedule() } else { timer?.invalidate() }
    }

    private func show(_ item: ImageItem, forward: Bool) {
        timer?.invalidate()
        request?.cancel()
        current = item
        request = Pictures.loader.load(item) { [weak self] event in
            MainActor.assumeIsolated {
                guard let self, !self.hasEnded, self.current == item, case .finished(let result) = event else { return }
                switch result {
                case .success(let image):
                    self.failuresInARow = 0
                    self.stage.show(
                        image, item: item, transition: Preferences.slideshowTransition, forward: forward, seconds: Preferences.slideshowSpeed.seconds,
                        plays: self.isPlaying)
                    self.stage.playback?.onEnd = { [weak self] in self?.videoEnded() }
                    self.stage.playback?.onFailure = { [weak self] in self?.videoFailed() }
                    self.schedule()
                case .failure:
                    // Skip it. If nothing can be displayed, stop instead of searching forever.
                    self.failuresInARow += 1
                    if self.failuresInARow >= self.items.count { self.end() } else if forward { self.next() } else { self.previous() }
                }
            }
        }
        Pictures.loader.prefetch(sequence.upcoming.map { [items[$0]] } ?? [], owner: owner)
        if NSWorkspace.shared.isVoiceOverEnabled {
            NSAccessibility.post(
                element: NSApp as Any, notification: .announcementRequested,
                userInfo: [.announcement: item.name, .priority: NSAccessibilityPriorityLevel.high.rawValue])
        }
    }

    private func videoEnded() { if isPlaying, !hasEnded { next() } }

    /// Its first frame could be read, so that stays on screen like a picture.
    private func videoFailed() {
        guard !hasEnded else { return }
        stage.stopVideo()
        schedule()
    }

    /// Pictures stay for the chosen time. Videos play to their end.
    private func schedule() {
        timer?.invalidate()
        guard isPlaying, stage.playback == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: Preferences.slideshowSpeed.seconds, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.next() }
        }
    }

    // MARK: Options

    @objc func setSpeed(_ sender: NSMenuItem) { set(speed: SlideshowSpeed.allCases[sender.tag]) }

    func set(speed: SlideshowSpeed) {
        Preferences.slideshowSpeed = speed
        objectWillChange.send()
        schedule()
    }

    @objc func toggleShuffle() {
        Preferences.slideshowShuffles.toggle()
        objectWillChange.send()
        sequence.setShuffled(Preferences.slideshowShuffles, using: &random)
    }

    @objc func toggleLoop() {
        Preferences.slideshowLoops.toggle()
        objectWillChange.send()
        sequence.loops = Preferences.slideshowLoops
    }

    // MARK: Controls

    private func revealControls() {
        areControlsVisible = true
        stage.setControlsVisible(true)
        hideTimer?.invalidate()
        hideTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if self.stage.isPointerOverControls || NSWorkspace.shared.isVoiceOverEnabled { self.revealControls() } else { self.hideControls() }
            }
        }
    }

    private func hideControls() {
        areControlsVisible = false
        stage.setControlsVisible(false)
        if window.isKeyWindow { NSCursor.setHiddenUntilMouseMoves(true) }
    }

    private func handleKey(_ event: NSEvent) -> Bool {
        if event.modifierFlags.contains(.command) {
            guard event.charactersIgnoringModifiers == "w" || event.charactersIgnoringModifiers == "." else { return false }
            end()
            return true
        }
        switch event.keyCode {
        case 53, 103: end()
        case 124, 121: next()
        case 123, 116: previous()
        case 49: togglePlaying()
        case 46: stage.playback?.toggleMuted()
        default: return false
        }
        return true
    }

    /// The same commands, in the same order, as the Windows 7 slide show menu.
    private func menu() -> NSMenu {
        let menu = NSMenu()
        func add(_ title: String, _ action: Selector, tag: Int = 0, on: Bool = false, enabled: Bool = true) {
            let item = NSMenuItem(title: title, action: enabled ? action : nil, keyEquivalent: "")
            item.target = self
            item.tag = tag
            item.state = on ? .on : .off
            menu.addItem(item)
        }
        add("Play", #selector(menuPlay), enabled: !isPlaying)
        add("Pause", #selector(menuPlay), enabled: isPlaying)
        add("Next", #selector(menuNext))
        add("Back", #selector(menuBack))
        menu.addItem(.separator())
        add("Shuffle", #selector(toggleShuffle), on: Preferences.slideshowShuffles)
        add("Loop", #selector(toggleLoop), on: Preferences.slideshowLoops)
        menu.addItem(.separator())
        for (tag, speed) in SlideshowSpeed.allCases.enumerated() {
            add("Speed: \(speed.title)", #selector(setSpeed(_:)), tag: tag, on: speed == Preferences.slideshowSpeed)
        }
        menu.addItem(.separator())
        add("Exit", #selector(menuExit))
        return menu
    }

    @objc private func menuPlay() { togglePlaying() }
    @objc private func menuNext() { next() }
    @objc private func menuBack() { previous() }
    @objc private func menuExit() { end() }
}

/// Borderless windows refuse the keyboard unless told otherwise.
private final class SlideshowWindow: NSWindow {
    var onKey: ((NSEvent) -> Bool)?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
    override func keyDown(with event: NSEvent) { if onKey?(event) != true { super.keyDown(with: event) } }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        event.type == .keyDown && onKey?(event) == true || super.performKeyEquivalent(with: event)
    }
}

/// Two layers that take turns showing pictures and videos.
@MainActor
private final class SlideStage: NSView {
    var onMouseMoved: () -> Void = {}
    var onClick: () -> Void = {}
    var makeMenu: () -> NSMenu? = { nil }
    private var front = CALayer()
    private var back = CALayer()
    private(set) var hdr = HDRLayer()
    private var player: AnimationPlayer?
    /// Set while a video is on screen.
    private(set) var playback: Playback?
    private var controls: NSView?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = .black
        // In a layer of their own, so that the front slide does not cover the controls.
        let slides = CALayer()
        layer?.addSublayer(slides)
        for slide in [back, front] {
            slide.contentsGravity = .resize
            slide.minificationFilter = .trilinear
            slides.addSublayer(slide)
        }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeAlways, .inVisibleRect], owner: self))
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityIdentifier("slideshow.picture")
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }

    func install(controls: NSView) {
        self.controls = controls
        controls.alphaValue = 0
        controls.isHidden = true
        addSubview(controls)
    }

    override func layout() {
        super.layout()
        guard let controls else { return }
        let size = controls.fittingSize
        controls.frame = NSRect(x: (bounds.width - size.width) / 2, y: 40, width: size.width, height: size.height)
    }

    func setControlsVisible(_ visible: Bool) {
        guard let controls else { return }
        if visible { controls.isHidden = false }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = visible ? 0.15 : 0.4
            controls.animator().alphaValue = visible ? 1 : 0
        } completionHandler: {
            MainActor.assumeIsolated { if controls.alphaValue == 0 { controls.isHidden = true } }
        }
    }

    var isPointerOverControls: Bool {
        guard let window, let controls, !controls.isHidden else { return false }
        return controls.frame.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil))
    }

    func show(
        _ image: DecodedImage, item: ImageItem, transition: Preferences.Transition, forward: Bool, seconds: TimeInterval, plays: Bool
    ) {
        setAccessibilityLabel(item.name)
        player = nil
        // Its last frame stays on the old slide during the transition.
        stopVideo()
        // Fit the screen, but do not blow small pictures up beyond one pixel per point. Videos fill it.
        let scale = min(image.video == nil ? 1 : .infinity, bounds.width / image.pixelSize.width, bounds.height / image.pixelSize.height)
        let size = CGSize(width: image.pixelSize.width * scale, height: image.pixelSize.height * scale)
        let isFirst = front.contents == nil
        let oldHDR = hdr
        oldHDR.stopLoading()
        hdr = HDRLayer()
        swap(&front, &back)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        front.removeAllAnimations()
        front.sublayers?.forEach { $0.removeFromSuperlayer() }
        front.contents = image.bitmap.contents
        front.bounds = CGRect(origin: .zero, size: size)
        front.position = CGPoint(x: bounds.midX, y: bounds.midY)
        front.addSublayer(hdr)
        hdr.frame = front.bounds
        front.zPosition = 1
        back.zPosition = 0
        front.opacity = 1
        back.opacity = 0
        CATransaction.commit()

        let reducesMotion = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let transition = reducesMotion && transition != .none ? .fade : transition
        let duration = isFirst || transition == .none ? 0 : transition == .slide ? 0.45 : 0.7
        if duration > 0 {
            if transition == .slide {
                let distance = bounds.width * (forward ? 1 : -1)
                animate(front, "position.x", from: bounds.midX + distance, to: bounds.midX, duration)
                animate(back, "position.x", from: bounds.midX, to: bounds.midX - distance, duration)
                animate(back, "opacity", from: 1, to: 1, duration)
            } else {
                animate(front, "opacity", from: 0, to: 1, duration)
                animate(back, "opacity", from: 1, to: 0, duration)
            }
        }
        if transition == .drift, image.video == nil { animate(front, "transform.scale", from: 1, to: 1.06, seconds + 1, timing: .linear) }
        hdr.show(item, over: image, on: window?.screen)
        // It stays on the old slide during the transition.
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) { oldHDR.clear() }
        let slide = front
        if let video = image.video {
            let playback = Playback()
            playback.open(item, video, plays: plays) { layer in
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                layer.frame = slide.bounds
                slide.addSublayer(layer)
                CATransaction.commit()
            }
            self.playback = playback
        }
        if image.isAnimated {
            player = AnimationPlayer(url: item.url) { frame in
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                slide.contents = frame.contents
                CATransaction.commit()
            }
        }
    }

    func stop() {
        player = nil
        hdr.clear()
        stopVideo()
    }

    func stopVideo() {
        playback?.close()
        playback = nil
    }

    private func animate(
        _ slide: CALayer, _ key: String, from: CGFloat, to: CGFloat, _ duration: TimeInterval, timing: CAMediaTimingFunctionName = .easeInEaseOut
    ) {
        let animation = CABasicAnimation(keyPath: key)
        animation.fromValue = from
        animation.toValue = to
        animation.duration = duration
        animation.timingFunction = CAMediaTimingFunction(name: timing)
        slide.add(animation, forKey: key)
    }

    override func mouseMoved(with event: NSEvent) { onMouseMoved() }
    override func mouseDown(with event: NSEvent) { onClick() }
    override func menu(for event: NSEvent) -> NSMenu? { makeMenu() }
}

/// The controls that appear when the mouse moves.
private struct SlideshowControls: View {
    @ObservedObject var show: SlideshowController

    var body: some View {
        HStack(spacing: 6) {
            button("backward.end.fill", "Previous", "slideshow.previous") { show.previous() }
            button(show.isPlaying ? "pause.fill" : "play.fill", show.isPlaying ? "Pause" : "Play", "slideshow.play") { show.togglePlaying() }
            button("forward.end.fill", "Next", "slideshow.next") { show.next() }
            Divider().frame(height: 20).padding(.horizontal, 6)
            Picker("Speed", selection: Binding(get: { Preferences.slideshowSpeed }, set: { show.set(speed: $0) })) {
                ForEach(SlideshowSpeed.allCases, id: \.self) { Text($0.title).tag($0) }
            }.pickerStyle(.segmented).labelsHidden().frame(width: 190)
            Toggle(isOn: Binding(get: { Preferences.slideshowShuffles }, set: { _ in show.toggleShuffle() })) { Image(systemName: "shuffle") }
                .toggleStyle(.button).help("Shuffle").accessibilityLabel("Shuffle").accessibilityIdentifier("slideshow.shuffle")
            Toggle(isOn: Binding(get: { Preferences.slideshowLoops }, set: { _ in show.toggleLoop() })) { Image(systemName: "repeat") }
                .toggleStyle(.button).help("Loop").accessibilityLabel("Loop").accessibilityIdentifier("slideshow.loop")
            Divider().frame(height: 20).padding(.horizontal, 6)
            button("xmark", "Exit (Esc)", "slideshow.exit") { show.end() }
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(VisualEffect(material: .hudWindow).clipShape(Capsule()))
        .overlay(Capsule().strokeBorder(.white.opacity(0.18)))
        .environment(\.colorScheme, .dark)
        .environment(\.layoutDirection, .leftToRight)
        .fixedSize()
    }

    private func button(_ symbol: String, _ label: String, _ id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).font(.system(size: 15, weight: .semibold)).frame(width: 34, height: 28).contentShape(Rectangle()) }
            .buttonStyle(.plain).help(label).accessibilityLabel(label.components(separatedBy: " (").first ?? label).accessibilityIdentifier(id)
    }
}
