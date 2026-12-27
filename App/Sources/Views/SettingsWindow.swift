import AppKit
import SwiftUI
import UniformTypeIdentifiers
import ViewerCore

@MainActor
final class SettingsWindow {
    static let shared = SettingsWindow()

    private lazy var window: NSWindow = {
        let tabs = NSTabViewController()
        tabs.tabStyle = .toolbar
        tabs.addTabViewItem(Self.tab("General", "gearshape", GeneralSettings()))
        tabs.addTabViewItem(Self.tab("Viewing", "photo", ViewingSettings()))
        tabs.addTabViewItem(Self.tab("Slide Show", "play.rectangle", SlideshowSettings()))
        let window = NSWindow(contentViewController: tabs)
        window.styleMask = [.titled, .closable]
        window.toolbarStyle = .preference
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.setAccessibilityIdentifier("settings")
        window.center()
        return window
    }()

    private static func tab(_ title: String, _ symbol: String, _ view: some View) -> NSTabViewItem {
        // As tall as its contents, so nothing has to scroll.
        let controller = NSHostingController(
            rootView: view.formStyle(.grouped).scrollDisabled(true).fixedSize(horizontal: false, vertical: true).frame(width: 520))
        controller.sizingOptions = .preferredContentSize
        controller.title = title
        let item = NSTabViewItem(viewController: controller)
        item.label = title
        item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
        return item
    }

    func show() { window.makeKeyAndOrderFront(nil) }
}

private struct GeneralSettings: View {
    @AppStorage(Preferences.Key.wraps) private var wraps = true
    @AppStorage(Preferences.Key.reusesWindow) private var reusesWindow = false
    @AppStorage(Preferences.Key.quitsWithLastWindow) private var quits = true
    @State private var sortKey = Preferences.sorting.defaultOrder.key
    @State private var ascending = Preferences.sorting.defaultOrder.ascending
    @State private var defaultViewerMessage: [String: String] = [:]

    private static let pictures: [UTType] = [.jpeg, .png, .gif, .bmp, .tiff, .heic, .webP]
    private static let videos: [UTType] = [.mpeg4Movie, .quickTimeMovie, .avi, .mpeg] + [UTType("com.apple.m4v-video")].compactMap { $0 }

    var body: some View {
        Form {
            Section("Browsing") {
                Toggle("Continue from the last picture to the first", isOn: $wraps)
                Picker("Sort folders by", selection: $sortKey) { ForEach(SortKey.allCases, id: \.self) { Text($0.title).tag($0) } }
                Picker("Direction", selection: $ascending) {
                    Text("Ascending").tag(true)
                    Text("Descending").tag(false)
                }
                LabeledContent("Folders you sorted yourself") { Button("Use This Order Everywhere") { Preferences.sorting.forgetFolders() } }
            }
            Section("Windows") {
                Picker("Open files in", selection: $reusesWindow) {
                    Text("A new window").tag(false)
                    Text("The same window").tag(true)
                }
                Toggle("Quit when the last window closes", isOn: $quits)
            }
            Section("Default viewer") {
                makeDefaultRow("pictures", Self.pictures)
                makeDefaultRow("videos", Self.videos)
            }
        }
        .onChange(of: sortKey) { saveSort() }
        .onChange(of: ascending) { saveSort() }
    }

    private func saveSort() { Preferences.sorting.defaultOrder = PictureOrder(sortKey, ascending: ascending) }

    private func makeDefaultRow(_ what: String, _ types: [UTType]) -> some View {
        LabeledContent(defaultViewerMessage[what] ?? "Open \(what) with Pixstep from Finder") {
            Button("Make Default…") { makeDefault(what, types) }.accessibilityLabel("Make Pixstep the default for \(what)")
                .accessibilityIdentifier("settings.makeDefault.\(what)")
        }
    }

    /// macOS asks the user to confirm.
    private func makeDefault(_ what: String, _ types: [UTType]) {
        var failures = 0
        let group = DispatchGroup()
        for type in types {
            group.enter()
            NSWorkspace.shared.setDefaultApplication(at: Bundle.main.bundleURL, toOpen: type) { error in
                DispatchQueue.main.async {
                    if error != nil { failures += 1 }
                    group.leave()
                }
            }
        }
        group.notify(queue: .main) {
            defaultViewerMessage[what] =
                failures == 0 ? "Pixstep now opens your \(what)" : "\(types.count - failures) of \(types.count) types of \(what) changed"
        }
    }
}

private struct ViewingSettings: View {
    @AppStorage(Preferences.Key.background) private var background = Preferences.Background.automatic.rawValue
    @AppStorage(Preferences.Key.animates) private var animates = true
    @AppStorage(Preferences.Key.actualSize) private var actualSize = Preferences.ActualSizeUnit.screenPixel.rawValue
    @AppStorage(Preferences.Key.wheel) private var wheel = Preferences.WheelAction.zoom.rawValue
    @AppStorage(Preferences.Key.rotation) private var rotation = Preferences.RotationPolicy.ask.rawValue
    @AppStorage(Preferences.Key.confirmsDelete) private var confirmsDelete = true
    @AppStorage(Preferences.Key.playsVideos) private var playsVideos = true
    @AppStorage(Preferences.Key.showsHDR) private var showsHDR = true

    var body: some View {
        Form {
            Section("View") {
                Picker("Background", selection: $background) { ForEach(Preferences.Background.allCases, id: \.rawValue) { Text($0.title).tag($0.rawValue) } }
                Picker("At 100%, one picture pixel is", selection: $actualSize) {
                    Text("One screen pixel").tag(Preferences.ActualSizeUnit.screenPixel.rawValue)
                    Text("One point (larger on Retina)").tag(Preferences.ActualSizeUnit.point.rawValue)
                }
                Toggle("Animate zooming and turning", isOn: $animates)
                Picker("Mouse wheel", selection: $wheel) {
                    Text("Zooms").tag(Preferences.WheelAction.zoom.rawValue)
                    Text("Moves between pictures").tag(Preferences.WheelAction.browse.rawValue)
                }
                Toggle("Play videos automatically", isOn: $playsVideos)
                Toggle("Show HDR pictures in full brightness", isOn: $showsHDR)
            }
            Section("Files") {
                Picker("When I rotate a picture", selection: $rotation) {
                    Text("Ask the first time").tag(Preferences.RotationPolicy.ask.rawValue)
                    Text("Save it to the file, without loss").tag(Preferences.RotationPolicy.save.rawValue)
                    Text("Only turn the view").tag(Preferences.RotationPolicy.viewOnly.rawValue)
                }
                Toggle("Ask before moving a file to the Trash", isOn: $confirmsDelete)
            }
        }
    }
}

private struct SlideshowSettings: View {
    @AppStorage(Preferences.Key.speed) private var speed = SlideshowSpeed.medium.rawValue
    @AppStorage(Preferences.Key.shuffle) private var shuffles = false
    @AppStorage(Preferences.Key.loop) private var loops = true
    @AppStorage(Preferences.Key.transition) private var transition = Preferences.Transition.fade.rawValue

    var body: some View {
        Form {
            Section("Slide show") {
                Picker("Speed", selection: $speed) {
                    ForEach(SlideshowSpeed.allCases, id: \.rawValue) { Text("\($0.title) (\(Int($0.seconds)) seconds)").tag($0.rawValue) }
                }
                Picker("Transition", selection: $transition) { ForEach(Preferences.Transition.allCases, id: \.rawValue) { Text($0.title).tag($0.rawValue) } }
                Toggle("Shuffle", isOn: $shuffles)
                Toggle("Loop", isOn: $loops)
            }
        }
    }
}

extension SlideshowSpeed {
    var title: String { rawValue.capitalized }
}
