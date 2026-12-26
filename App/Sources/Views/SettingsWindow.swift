import AppKit
import SwiftUI
import UniformTypeIdentifiers
import ViewerCore

@MainActor
final class SettingsWindow {
    static let shared = SettingsWindow()

    private lazy var window: NSWindow = {
        let window = NSWindow(contentViewController: NSHostingController(rootView: SettingsView()))
        window.title = "Settings"
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.isRestorable = false
        window.setAccessibilityIdentifier("settings")
        window.center()
        return window
    }()

    func show() { window.makeKeyAndOrderFront(nil) }
}

private struct SettingsView: View {
    private typealias Key = Preferences.Key
    @AppStorage(Key.wraps) private var wraps = true
    @AppStorage(Key.reusesWindow) private var reusesWindow = false
    @AppStorage(Key.quitsWithLastWindow) private var quits = true
    @AppStorage(Key.background) private var background = Preferences.Background.automatic.rawValue
    @AppStorage(Key.animates) private var animates = true
    @AppStorage(Key.actualSize) private var actualSize = Preferences.ActualSizeUnit.screenPixel.rawValue
    @AppStorage(Key.wheel) private var wheel = Preferences.WheelAction.zoom.rawValue
    @AppStorage(Key.rotation) private var rotation = Preferences.RotationPolicy.ask.rawValue
    @AppStorage(Key.confirmsDelete) private var confirmsDelete = true
    @AppStorage(Key.speed) private var speed = SlideshowSpeed.medium.rawValue
    @AppStorage(Key.shuffle) private var shuffles = false
    @AppStorage(Key.loop) private var loops = true
    @AppStorage(Key.transition) private var transition = Preferences.Transition.fade.rawValue
    @State private var sortKey = Preferences.sorting.defaultOrder.key
    @State private var ascending = Preferences.sorting.defaultOrder.ascending
    @State private var defaultViewerMessage = ""

    var body: some View {
        TabView {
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
                    Picker("Open pictures in", selection: $reusesWindow) {
                        Text("A new window").tag(false)
                        Text("The same window").tag(true)
                    }
                    Toggle("Quit when the last window closes", isOn: $quits)
                }
                Section("Default viewer") {
                    LabeledContent(defaultViewerMessage.isEmpty ? "Open pictures with Pixstep from Finder" : defaultViewerMessage) {
                        Button("Make Default…", action: makeDefault).accessibilityIdentifier("settings.makeDefault")
                    }
                }
            }.formStyle(.grouped).tabItem { Label("General", systemImage: "gearshape") }

            Form {
                Section("View") {
                    Picker("Background", selection: $background) {
                        ForEach(Preferences.Background.allCases, id: \.rawValue) { Text($0.title).tag($0.rawValue) }
                    }
                    Picker("At 100%, one picture pixel is", selection: $actualSize) {
                        Text("One screen pixel").tag(Preferences.ActualSizeUnit.screenPixel.rawValue)
                        Text("One point (larger on Retina)").tag(Preferences.ActualSizeUnit.point.rawValue)
                    }
                    Toggle("Animate zooming and turning", isOn: $animates)
                    Picker("Mouse wheel", selection: $wheel) {
                        Text("Zooms").tag(Preferences.WheelAction.zoom.rawValue)
                        Text("Moves between pictures").tag(Preferences.WheelAction.browse.rawValue)
                    }
                }
                Section("Files") {
                    Picker("When I rotate a picture", selection: $rotation) {
                        Text("Ask the first time").tag(Preferences.RotationPolicy.ask.rawValue)
                        Text("Save it to the file, without loss").tag(Preferences.RotationPolicy.save.rawValue)
                        Text("Only turn the view").tag(Preferences.RotationPolicy.viewOnly.rawValue)
                    }
                    Toggle("Ask before moving a picture to the Trash", isOn: $confirmsDelete)
                }
            }.formStyle(.grouped).tabItem { Label("Viewing", systemImage: "photo") }

            Form {
                Section("Slide show") {
                    Picker("Speed", selection: $speed) {
                        ForEach(SlideshowSpeed.allCases, id: \.rawValue) { Text("\($0.title) (\(Int($0.seconds)) seconds)").tag($0.rawValue) }
                    }
                    Picker("Transition", selection: $transition) {
                        ForEach(Preferences.Transition.allCases, id: \.rawValue) { Text($0.title).tag($0.rawValue) }
                    }
                    Toggle("Shuffle", isOn: $shuffles)
                    Toggle("Loop", isOn: $loops)
                }
            }.formStyle(.grouped).tabItem { Label("Slide Show", systemImage: "play.rectangle") }
        }
        .frame(width: 520, height: 430)
        .onChange(of: sortKey) { saveSort() }
        .onChange(of: ascending) { saveSort() }
    }

    private func saveSort() { Preferences.sorting.defaultOrder = PictureOrder(sortKey, ascending: ascending) }

    /// macOS asks the user to confirm.
    private func makeDefault() {
        let types: [UTType] = [.jpeg, .png, .gif, .bmp, .tiff, .heic, .webP]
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
            defaultViewerMessage = failures == 0 ? "Pixstep is now the default viewer" : "\(types.count - failures) of \(types.count) picture types changed"
        }
    }
}

extension SlideshowSpeed {
    var title: String { rawValue.capitalized }
}
