import SwiftUI
import ViewerCore

/// Carries commands from the bars to the window.
@MainActor
final class ChromeState: ObservableObject {
    enum Command {
        case previous, next, previousPage, nextPage, slideshow, rotateLeft, rotateRight, delete
        case zoom(CanvasView.Zoom)
        case open, print, share, export, saveAs, copy, reveal, info, close
        case sort(PictureOrder)
        case openWith(URL)
        case allowFolder(URL)
        case playback((Playback) -> Void)
    }

    var perform: (Command) -> Void = { _ in }
}

// MARK: - Colors

private struct BarColors {
    let scheme: ColorScheme
    var top: Color { scheme == .dark ? Color(red: 0.23, green: 0.24, blue: 0.26) : Color(red: 0.98, green: 0.988, blue: 1) }
    var bottom: Color { scheme == .dark ? Color(red: 0.17, green: 0.18, blue: 0.2) : Color(red: 0.86, green: 0.905, blue: 0.96) }
    var line: Color { scheme == .dark ? .black.opacity(0.5) : Color(red: 0.7, green: 0.77, blue: 0.86) }
    var text: Color { scheme == .dark ? Color(white: 0.9) : Color(red: 0.12, green: 0.22, blue: 0.36) }
    var icon: Color { scheme == .dark ? Color(red: 0.62, green: 0.78, blue: 1) : Color(red: 0.1, green: 0.33, blue: 0.66) }
    var delete: Color { scheme == .dark ? Color(red: 1, green: 0.45, blue: 0.42) : Color(red: 0.78, green: 0.12, blue: 0.12) }
}

// MARK: - Command bar

/// The strip under the title: File, Print, Share, Export, Open.
struct CommandBar: View {
    @ObservedObject var model: ViewerModel
    let chrome: ChromeState
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let colors = BarColors(scheme: scheme)
        let hasFile = model.current != nil
        HStack(spacing: 2) {
            BarMenu(title: "File") {
                Button("Open…") { chrome.perform(.open) }
                Button("Save As…") { chrome.perform(.saveAs) }.disabled(!hasFile)
                Button("Copy") { chrome.perform(.copy) }.disabled(!hasFile)
                Button("Reveal in Finder") { chrome.perform(.reveal) }.disabled(!hasFile)
                Divider()
                Button("Move to Trash…") { chrome.perform(.delete) }.disabled(!hasFile)
                Divider()
                Button("Close") { chrome.perform(.close) }
            }
            BarButton(title: "Print", id: "command.print") { chrome.perform(.print) }.disabled(model.image == nil || model.isVideo)
            BarButton(title: "Share", id: "command.share") { chrome.perform(.share) }.disabled(!hasFile)
            BarButton(title: "Export", id: "command.export") { chrome.perform(.export) }.disabled(model.image == nil || model.isVideo)
            BarMenu(title: "Open") { OpenWithList(url: model.current?.url, chrome: chrome) }.disabled(!hasFile)
            Spacer(minLength: 8)
            BarMenu(title: "Sort: \(model.sortOrder.key.title)") {
                Picker(
                    "Sort by",
                    selection: Binding(get: { model.sortOrder.key }, set: { chrome.perform(.sort(PictureOrder($0, ascending: model.sortOrder.ascending))) })
                ) {
                    ForEach(SortKey.allCases, id: \.self) { Text($0.title).tag($0) }
                }.pickerStyle(.inline).labelsHidden()
                Picker(
                    "Direction",
                    selection: Binding(get: { model.sortOrder.ascending }, set: { chrome.perform(.sort(PictureOrder(model.sortOrder.key, ascending: $0))) })
                ) {
                    Text("Ascending").tag(true)
                    Text("Descending").tag(false)
                }.pickerStyle(.inline).labelsHidden()
            }.disabled(!hasFile).accessibilityIdentifier("command.sort")
            Button {
                chrome.perform(.info)
            } label: {
                Image(systemName: "info.circle.fill").font(.system(size: 15)).foregroundStyle(colors.icon)
            }
            .buttonStyle(.plain).padding(.horizontal, 6).disabled(!hasFile).help("Get Info (⌘I)").accessibilityLabel("Get Info").accessibilityIdentifier(
                "command.info")
        }
        .font(.system(size: 12.5))
        .foregroundStyle(colors.text)
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(LinearGradient(colors: [colors.top, colors.bottom], startPoint: .top, endPoint: .bottom))
        .overlay(alignment: .bottom) { colors.line.frame(height: 1) }
        .environment(\.layoutDirection, .leftToRight)
    }
}

private struct OpenWithList: View {
    let url: URL?
    let chrome: ChromeState

    var body: some View {
        if let url {
            let apps = NSWorkspace.shared.urlsForApplications(toOpen: url).filter { $0 != Bundle.main.bundleURL }.prefix(15)
            ForEach(Array(apps), id: \.self) { app in Button(FileManager.default.displayName(atPath: app.path)) { chrome.perform(.openWith(app)) } }
        }
    }
}

private struct BarButton: View {
    let title: String
    let id: String
    let action: () -> Void
    @State private var isHovered = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) { Text(title).padding(.horizontal, 9).padding(.vertical, 4).contentShape(Rectangle()) }
            .buttonStyle(.plain)
            .opacity(isEnabled ? 1 : 0.45)
            .background(RoundedRectangle(cornerRadius: 4).fill(.white.opacity(isHovered && isEnabled ? 0.35 : 0)))
            .onHover { isHovered = $0 }
            .accessibilityIdentifier(id)
    }
}

private struct BarMenu<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content
    @State private var isHovered = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Menu {
            content
        } label: {
            HStack(spacing: 4) {
                Text(title)
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .bold)).accessibilityHidden(true)
            }
            .padding(.horizontal, 9).padding(.vertical, 4).contentShape(Rectangle())
        }
        // These two keep the bar's text color. The usual menu style has its own.
        .menuStyle(.button).buttonStyle(.plain)
        .menuIndicator(.hidden).fixedSize()
        .opacity(isEnabled ? 1 : 0.45)
        .background(RoundedRectangle(cornerRadius: 4).fill(.white.opacity(isHovered && isEnabled ? 0.35 : 0)))
        .onHover { isHovered = $0 }
    }
}

// MARK: - Control bar

/// The strip under the picture, in the Windows 7 order.
struct ControlBar: View {
    @ObservedObject var model: ViewerModel
    let chrome: ChromeState
    @Environment(\.colorScheme) private var scheme
    @State private var showsZoom = false

    var body: some View {
        let colors = BarColors(scheme: scheme)
        let hasImage = model.image != nil
        let isFit = model.viewport.isFit || !hasImage
        ZStack {
            HStack {
                Text(model.positionText).accessibilityIdentifier("status.position").accessibilityLabel("Position").accessibilityValue(model.positionText)
                Spacer(minLength: 340)
                HStack(spacing: 10) {
                    Text(model.dimensionsText).accessibilityIdentifier("status.dimensions").accessibilityLabel("Dimensions").accessibilityValue(
                        model.dimensionsText)
                    Text(model.zoomText).frame(minWidth: 38, alignment: .trailing).accessibilityIdentifier("status.zoom").accessibilityLabel("Zoom")
                        .accessibilityValue(model.zoomText)
                }
            }
            .font(.system(size: 11.5).monospacedDigit()).lineLimit(1).foregroundStyle(.secondary).padding(.horizontal, 14)

            HStack(spacing: 4) {
                IconButton("magnifyingglass", "Zoom", "button.zoom", colors.icon) { showsZoom.toggle() }.disabled(!hasImage)
                    .popover(isPresented: $showsZoom, arrowEdge: .top) { ZoomSlider(model: model, chrome: chrome) }
                IconButton(
                    isFit ? "1.magnifyingglass" : "arrow.up.left.and.down.right.and.arrow.up.right.and.down.left",
                    isFit ? "Actual size (⌘0)" : "Best fit (⌘9)", "button.fit", colors.icon
                ) { chrome.perform(.zoom(.toggle)) }.disabled(!hasImage)
                separator(colors)
                IconButton("backward.end.fill", "Previous (←)", "button.previous", colors.icon) { chrome.perform(.previous) }.disabled(!model.canGoPrevious)
                SlideshowButton { chrome.perform(.slideshow) }.disabled(model.current == nil)
                IconButton("forward.end.fill", "Next (→)", "button.next", colors.icon) { chrome.perform(.next) }.disabled(!model.canGoNext)
                separator(colors)
                IconButton("arrow.counterclockwise", "Rotate left (⌘L)", "button.rotateLeft", colors.icon) { chrome.perform(.rotateLeft) }.disabled(!hasImage)
                IconButton("arrow.clockwise", "Rotate right (⌘R)", "button.rotateRight", colors.icon) { chrome.perform(.rotateRight) }.disabled(!hasImage)
                separator(colors)
                IconButton("xmark", "Move to Trash (Delete)", "button.delete", colors.delete) { chrome.perform(.delete) }.disabled(model.current == nil)
            }
            .padding(.horizontal, 14)
            .frame(height: 36)
            .background(
                Capsule().fill(LinearGradient(colors: [colors.top, colors.bottom], startPoint: .top, endPoint: .bottom))
                    .overlay(Capsule().strokeBorder(colors.line, lineWidth: 1))
                    .overlay(Capsule().inset(by: 1).trim(from: 0.5, to: 1).stroke(.white.opacity(scheme == .dark ? 0.12 : 0.9), lineWidth: 1))
                    .shadow(color: .black.opacity(0.12), radius: 2, y: 1))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(VisualEffect(material: .headerView))
        .overlay(alignment: .top) { colors.line.opacity(0.6).frame(height: 1) }
        // Previous stays on the left in right-to-left languages too, matching the arrow keys.
        .environment(\.layoutDirection, .leftToRight)
    }

    private func separator(_ colors: BarColors) -> some View { colors.line.frame(width: 1, height: 18).padding(.horizontal, 5) }
}

private struct IconButton: View {
    let symbol: String
    let label: String
    let id: String
    let color: Color
    let action: () -> Void
    @State private var isHovered = false
    @Environment(\.isEnabled) private var isEnabled

    init(_ symbol: String, _ label: String, _ id: String, _ color: Color, action: @escaping () -> Void) {
        self.symbol = symbol
        self.label = label
        self.id = id
        self.color = color
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 14, weight: .semibold)).foregroundStyle(color).frame(width: 32, height: 28).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.35)
        .background(RoundedRectangle(cornerRadius: 6).fill(color.opacity(isHovered && isEnabled ? 0.16 : 0)))
        .onHover { isHovered = $0 }
        .help(label)
        .accessibilityLabel(label.components(separatedBy: " (").first ?? label)
        .accessibilityIdentifier(id)
    }
}

/// The large round button in the middle.
private struct SlideshowButton: View {
    let action: () -> Void
    @State private var isHovered = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle().fill(
                    RadialGradient(
                        colors: [Color(red: 0.45, green: 0.74, blue: 1), Color(red: 0.07, green: 0.36, blue: 0.78)], center: .init(x: 0.5, y: 0.85),
                        startRadius: 1, endRadius: 30))
                Ellipse().fill(LinearGradient(colors: [.white.opacity(0.65), .white.opacity(0.05)], startPoint: .top, endPoint: .bottom)).frame(
                    width: 31, height: 18
                )
                .offset(y: -9)
                Circle().strokeBorder(Color(red: 0.05, green: 0.25, blue: 0.55).opacity(0.7), lineWidth: 1)
                Image(systemName: "play.rectangle.fill").font(.system(size: 16, weight: .semibold)).foregroundStyle(.white).shadow(
                    color: .black.opacity(0.35), radius: 1, y: 1)
            }
            .frame(width: 44, height: 44)
            .brightness(isHovered && isEnabled ? 0.07 : 0)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .saturation(isEnabled ? 1 : 0.2)
        .opacity(isEnabled ? 1 : 0.5)
        .onHover { isHovered = $0 }
        .padding(.horizontal, 2)
        .help("Slide show (F11 or ⇧⌘F)")
        .accessibilityLabel("Slide show")
        .accessibilityIdentifier("button.slideshow")
    }
}

/// The vertical slider that opens above the magnifier.
struct ZoomSlider: View {
    @ObservedObject var model: ViewerModel
    let chrome: ChromeState

    var body: some View {
        VStack(spacing: 8) {
            Text(model.zoomText).font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary)
            Button {
                chrome.perform(.zoom(.zoomIn))
            } label: {
                Image(systemName: "plus")
            }.accessibilityLabel("Zoom in").accessibilityIdentifier("zoom.in")
            BarSlider("Zoom", id: "zoom.slider", value: model.viewport.sliderValue, valueText: model.zoomText, isVertical: true) { value, _ in
                chrome.perform(.zoom(.slider(value)))
            }
            .frame(width: 24, height: 134)
            Button {
                chrome.perform(.zoom(.zoomOut))
            } label: {
                Image(systemName: "minus").frame(height: 10)
            }.accessibilityLabel("Zoom out").accessibilityIdentifier("zoom.out")
        }
        .buttonStyle(.borderless)
        .padding(.vertical, 12).frame(width: 58)
    }
}

/// SwiftUI has no vertical slider, a rotated one is invisible on macOS 15, and none of them say when the mouse button is released.
private struct BarSlider: NSViewRepresentable {
    let label: String
    let id: String
    let value: CGFloat
    let valueText: String
    let isVertical: Bool
    /// The new value, and whether the user has let go of the slider.
    let onChange: (CGFloat, Bool) -> Void

    init(_ label: String, id: String, value: CGFloat, valueText: String, isVertical: Bool = false, onChange: @escaping (CGFloat, Bool) -> Void) {
        self.label = label
        self.id = id
        self.value = value
        self.valueText = valueText
        self.isVertical = isVertical
        self.onChange = onChange
    }

    final class Target: NSObject {
        var onChange: (CGFloat, Bool) -> Void = { _, _ in }
        @objc func changed(_ slider: NSSlider) {
            let event = NSApp.currentEvent?.type
            onChange(slider.doubleValue, event != .leftMouseDown && event != .leftMouseDragged)
        }
    }

    func makeCoordinator() -> Target { Target() }

    func makeNSView(context: Context) -> NSSlider {
        let slider = NSSlider(value: value, minValue: 0, maxValue: 1, target: context.coordinator, action: #selector(Target.changed(_:)))
        slider.isVertical = isVertical
        slider.controlSize = .small
        slider.setAccessibilityLabel(label)
        slider.setAccessibilityIdentifier(id)
        return slider
    }

    func updateNSView(_ slider: NSSlider, context: Context) {
        context.coordinator.onChange = onChange
        slider.isEnabled = context.environment.isEnabled
        slider.doubleValue = value
        slider.setAccessibilityValueDescription(valueText)
    }
}

// MARK: - Playback bar

/// Play, position and sound. A strip above the control bar while a video is open.
struct PlaybackBar: View {
    @ObservedObject var playback: Playback
    let chrome: ChromeState
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let colors = BarColors(scheme: scheme)
        let (time, duration) = (VideoInfo.text(for: playback.time), VideoInfo.text(for: playback.duration))
        let isSilent = playback.isMuted || playback.volume == 0
        HStack(spacing: 8) {
            IconButton(
                playback.isPlaying ? "pause.fill" : "play.fill", playback.isPlaying ? "Pause (Space)" : "Play (Space)", "playback.play", colors.icon
            ) { perform { $0.togglePlaying() } }
            Text(time).frame(minWidth: 34, alignment: .trailing).accessibilityLabel("Elapsed").accessibilityValue(time).accessibilityIdentifier("playback.time")
            BarSlider(
                "Position", id: "playback.position", value: playback.duration > 0 ? playback.time / playback.duration : 0, valueText: "\(time) of \(duration)"
            ) {
                value, isFinished in perform { $0.scrub(to: value * $0.duration, isFinished: isFinished) }
            }
            Text(duration).frame(minWidth: 34, alignment: .leading).accessibilityLabel("Length").accessibilityValue(duration).accessibilityIdentifier(
                "playback.duration")
            IconButton(isSilent ? "speaker.slash.fill" : "speaker.wave.2.fill", isSilent ? "Unmute (M)" : "Mute (M)", "playback.mute", colors.icon) {
                perform { $0.toggleMuted() }
            }.disabled(!playback.hasSound)
            BarSlider(
                "Volume", id: "playback.volume", value: playback.isMuted ? 0 : playback.volume,
                valueText: playback.isMuted ? "Muted" : "\(Int((playback.volume * 100).rounded()))%"
            ) { value, _ in perform { $0.setVolume(value) } }.frame(width: 72).disabled(!playback.hasSound)
        }
        .font(.system(size: 11.5).monospacedDigit()).foregroundStyle(colors.text)
        .disabled(playback.duration == 0)
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(VisualEffect(material: .headerView))
        .overlay(alignment: .top) { colors.line.opacity(0.6).frame(height: 1) }
        // Time runs to the right, like the arrow keys, in right-to-left languages too.
        .environment(\.layoutDirection, .leftToRight)
    }

    private func perform(_ action: @escaping (Playback) -> Void) { chrome.perform(.playback(action)) }
}

// MARK: - Page bar

/// Steps through the pages of one file. In the same place as the playback bar.
struct PageBar: View {
    @ObservedObject var model: ViewerModel
    let chrome: ChromeState
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let colors = BarColors(scheme: scheme)
        HStack(spacing: 6) {
            IconButton("chevron.left", "Previous page (⌥←)", "page.previous", colors.icon) { chrome.perform(.previousPage) }
                .disabled(!model.canGoToPreviousPage)
            Text(model.pageText).frame(minWidth: 96).accessibilityLabel("Page").accessibilityValue(model.pageText).accessibilityIdentifier("page.number")
            IconButton("chevron.right", "Next page (⌥→)", "page.next", colors.icon) { chrome.perform(.nextPage) }.disabled(!model.canGoToNextPage)
        }
        .font(.system(size: 11.5).monospacedDigit()).foregroundStyle(colors.text)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(VisualEffect(material: .headerView))
        .overlay(alignment: .top) { colors.line.opacity(0.6).frame(height: 1) }
        .environment(\.layoutDirection, .leftToRight)
    }
}

// MARK: - Messages

/// Shown instead of a picture or video: nothing open, loading, or a file that cannot be displayed.
struct MessageView: View {
    @ObservedObject var model: ViewerModel
    let chrome: ChromeState

    var body: some View {
        VStack(spacing: 10) {
            switch model.phase {
            case .image: EmptyView()
            case .loading: ProgressView().controlSize(.small)
            case .empty:
                Image(systemName: "photo.on.rectangle").font(.system(size: 44, weight: .light)).foregroundStyle(.tertiary)
                Text(model.playlist.source == .selection ? "Open a picture or video, or drop one here." : "There are no pictures or videos in this folder.")
                    .foregroundStyle(.secondary)
                Button("Open…") { chrome.perform(.open) }.padding(.top, 4)
            case .failed(let error):
                let isVideo = model.current?.isVideo ?? false
                Image(systemName: isVideo ? "video.slash" : "photo.badge.exclamationmark").font(.system(size: 40, weight: .light)).foregroundStyle(.tertiary)
                Text(isVideo ? "Pixstep can’t play this video." : "Pixstep can’t display this picture.").font(.headline)
                Text(error == .unreadable && isVideo ? "The file is damaged or protected, or macOS can’t play its format." : error.explanation).foregroundStyle(
                    .secondary
                ).multilineTextAlignment(.center)
            }
        }
        .padding(30)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("message")
    }
}

extension DecodeError {
    var explanation: String {
        switch self {
        case .missing: return "The file was moved or deleted."
        case .accessDenied: return "You don’t have permission to read this file."
        case .emptyFile: return "The file is empty."
        case .unreadable: return "The file is damaged, or its format isn’t supported."
        }
    }
}

/// A line above the picture for things that need attention but not an answer.
struct BannerView: View {
    @ObservedObject var model: ViewerModel
    let chrome: ChromeState

    var body: some View {
        HStack(spacing: 10) {
            switch model.banner {
            case .folderDenied(let folder):
                Image(systemName: "lock.fill")
                Text("macOS is not letting Pixstep see the other files in “\(folder.lastPathComponent)”.").lineLimit(1).truncationMode(.middle)
                Button("Allow Access…") { chrome.perform(.allowFolder(folder)) }.accessibilityIdentifier("banner.allow")
            case .notice(let text):
                Image(systemName: "info.circle.fill")
                Text(text).lineLimit(1).truncationMode(.middle).accessibilityIdentifier("banner.text")
            case nil: EmptyView()
            }
            Spacer(minLength: 0)
            Button {
                model.banner = nil
            } label: {
                Image(systemName: "xmark")
            }.buttonStyle(.borderless).accessibilityLabel("Dismiss")
        }
        .font(.system(size: 12))
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(VisualEffect(material: .headerView))
        .overlay(alignment: .bottom) { Divider() }
    }
}

struct VisualEffect: NSViewRepresentable {
    let material: NSVisualEffectView.Material
    var blending: NSVisualEffectView.BlendingMode = .withinWindow

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blending
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}
