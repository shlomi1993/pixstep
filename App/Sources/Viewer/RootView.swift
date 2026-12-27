import AppKit
import Combine
import SwiftUI

/// Lays out the bars around the canvas, or over it in full screen.
@MainActor
final class RootView: NSView {
    private let canvas: CanvasView
    private let commandBar: NSHostingView<CommandBar>
    private let controlBar: NSHostingView<ControlBar>
    private let playbackBar: NSHostingView<PlaybackBar>
    private let message: NSHostingView<MessageView>
    private let banner: NSHostingView<BannerView>
    private let model: ViewerModel
    private var observers: Set<AnyCancellable> = []
    /// The share menu opens from here.
    let shareAnchor = NSView()

    var barsFloat = false {
        didSet { needsLayout = true }
    }

    init(canvas: CanvasView, model: ViewerModel, chrome: ChromeState) {
        self.canvas = canvas
        self.model = model
        commandBar = NSHostingView(rootView: CommandBar(model: model, chrome: chrome))
        controlBar = NSHostingView(rootView: ControlBar(model: model, chrome: chrome))
        playbackBar = NSHostingView(rootView: PlaybackBar(playback: model.playback, chrome: chrome))
        message = NSHostingView(rootView: MessageView(model: model, chrome: chrome))
        banner = NSHostingView(rootView: BannerView(model: model, chrome: chrome))
        super.init(frame: .zero)
        [canvas, message, banner, commandBar, playbackBar, controlBar, shareAnchor].forEach(addSubview)
        // The window decides the size, not the contents of the bars.
        commandBar.sizingOptions = []
        controlBar.sizingOptions = []
        playbackBar.sizingOptions = []
        message.sizingOptions = []
        banner.sizingOptions = []
        // VoiceOver reads these when it enters a bar.
        commandBar.setAccessibilityLabel("Commands")
        controlBar.setAccessibilityLabel("Picture controls")
        playbackBar.setAccessibilityLabel("Playback")
        banner.setAccessibilityLabel("Notice")
        message.setAccessibilityLabel("Message")
        model.objectWillChange.receive(on: RunLoop.main).sink { [weak self] in self?.updateMessages() }.store(in: &observers)
        // At once, so that the video is fitted to the space above the bar before it is drawn.
        model.$showsPlayback.removeDuplicates().sink { [weak self] in self?.setPlaybackBar(shown: $0) }.store(in: &observers)
        updateMessages()
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }

    private func updateMessages() {
        switch model.phase {
        case .image: message.isHidden = true
        case .loading: message.isHidden = canvas.image != nil
        case .empty, .failed: message.isHidden = false
        }
        let hidesBanner = model.banner == nil
        if banner.isHidden != hidesBanner {
            banner.isHidden = hidesBanner
            needsLayout = true
        }
    }

    private func setPlaybackBar(shown: Bool) {
        playbackBar.isHidden = !shown
        needsLayout = true
        layoutSubtreeIfNeeded()
    }

    override func layout() {
        super.layout()
        let top: CGFloat = 32
        let bottom: CGFloat = 56
        let playback: CGFloat = playbackBar.isHidden ? 0 : 32
        let middle = NSRect(x: 0, y: bottom + playback, width: bounds.width, height: max(0, bounds.height - top - bottom - playback))
        commandBar.frame = NSRect(x: 0, y: bounds.height - top, width: bounds.width, height: top)
        controlBar.frame = NSRect(x: 0, y: 0, width: bounds.width, height: bottom)
        playbackBar.frame = NSRect(x: 0, y: bottom, width: bounds.width, height: 32)
        canvas.frame = barsFloat ? bounds : middle
        message.frame = middle
        banner.frame = NSRect(x: 0, y: middle.maxY - 36, width: bounds.width, height: 36)
        shareAnchor.frame = NSRect(x: 112, y: bounds.height - top, width: 40, height: top)
    }

    var browsingKey: ((NSEvent) -> Bool)?

    /// Some of these keys are also in the menus. Taking them here first keeps the menu bar from flashing while a key is held down.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .control, .option, .shift])
        let isBrowsingKey = [123, 124, 115, 119].contains(event.keyCode) && modifiers.isEmpty && window?.firstResponder === canvas
        // The menu's ⌘+ ignores the key when it is pressed without Shift.
        let isPlus = event.charactersIgnoringModifiers == "=" && modifiers == .command
        if isBrowsingKey || isPlus, browsingKey?(event) == true { return true }
        return super.performKeyEquivalent(with: event)
    }

    func setBarsVisible(_ visible: Bool) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = visible ? 0.15 : 0.4
            commandBar.animator().alphaValue = visible ? 1 : 0
            controlBar.animator().alphaValue = visible ? 1 : 0
            playbackBar.animator().alphaValue = visible ? 1 : 0
        }
    }

    var isPointerOverBars: Bool {
        guard let window else { return false }
        let point = convert(window.mouseLocationOutsideOfEventStream, from: nil)
        return [commandBar, controlBar, playbackBar].contains { !$0.isHidden && $0.frame.contains(point) }
    }
}
