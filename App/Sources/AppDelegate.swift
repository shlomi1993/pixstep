import AppKit
import Combine
import UniformTypeIdentifiers
import ViewerCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private(set) var viewers: [ViewerWindowController] = []
    private var settings: AnyCancellable?

    nonisolated override init() { super.init() }

    func applicationWillFinishLaunching(_ notification: Notification) {
        Preferences.registerDefaults()
        Pictures.updateDisplaySize()
        NSWindow.allowsAutomaticWindowTabbing = false
        NSApp.mainMenu = MainMenu.make()
        settings = NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification).receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.viewers.forEach { $0.model.settingsChanged() } }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Files from Finder are delivered before this point.
        if viewers.isEmpty { open(Self.filesOnCommandLine(CommandLine.arguments)) }
        if viewers.isEmpty { newViewer().showWindow(nil) }
        NSApp.activate()
    }

    /// AppKit does not open files named on the command line when the executable is started directly.
    static func filesOnCommandLine(_ arguments: [String]) -> [URL] {
        var files: [URL] = []
        var rest = arguments.dropFirst()
        while let argument = rest.popFirst() {
            if argument.hasPrefix("-") {
                // A setting, such as "-wrapAround NO".
                rest = rest.dropFirst()
            } else if FileManager.default.fileExists(atPath: argument) {
                files.append(URL(fileURLWithPath: argument))
            }
        }
        return files
    }

    func applicationDidChangeScreenParameters(_ notification: Notification) {
        Pictures.updateDisplaySize()
        viewers.forEach { $0.canvas.updateHDR() }
    }

    /// Double-click in Finder, Open With, the Dock icon, `open -a` and command line arguments all arrive here.
    func application(_ application: NSApplication, open urls: [URL]) { open(urls.filter(\.isFileURL)) }

    /// - Parameter viewer: Where to open. Nil applies the user's setting: a new window, or the existing one.
    func open(_ urls: [URL], in viewer: ViewerWindowController? = nil) {
        guard let first = urls.first else { return }
        let target: ViewerWindowController
        if let viewer {
            target = viewer
        } else if urls.count == 1, let same = viewers.first(where: { $0.model.current?.url.path == first.path }) {
            same.showWindow(nil)
            return
        } else {
            target = viewers.first { $0.model.current == nil } ?? (Preferences.reusesWindow ? frontViewer : nil) ?? newViewer()
        }
        target.model.open(urls)
        target.showWindow(nil)
        urls.prefix(10).reversed().forEach { NSDocumentController.shared.noteNewRecentDocumentURL($0) }
    }

    var frontViewer: ViewerWindowController? {
        // The list of windows also has closed ones.
        NSApp.orderedWindows.lazy.compactMap { $0.windowController as? ViewerWindowController }.first { front in viewers.contains { $0 === front } }
            ?? viewers.last
    }

    private func newViewer() -> ViewerWindowController {
        let viewer = ViewerWindowController(cascadingFrom: frontViewer?.window)
        viewer.onClose = { [weak self] closed in self?.viewers.removeAll { $0 === closed } }
        viewers.append(viewer)
        return viewer
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows, viewers.isEmpty { newViewer().showWindow(nil) }
        return true
    }

    func applicationDidBecomeActive(_ notification: Notification) {
        // Network drives do not report changes made by other computers.
        viewers.forEach { $0.model.index() }
    }

    /// Saved now, so that Finder shows the new rotation as soon as the user looks there.
    func applicationDidResignActive(_ notification: Notification) { viewers.forEach { $0.model.saveRotation() } }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { Preferences.quitsWithLastWindow }

    func applicationWillTerminate(_ notification: Notification) {
        viewers.forEach { $0.model.close() }
        ViewerModel.finishWriting()
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool { true }

    // MARK: Menu commands that need no window

    @objc func openDocument(_ sender: Any?) { chooseFiles(for: nil) }

    func chooseFiles(for viewer: ViewerWindowController?) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.image, .folder] + SupportedTypes.videoIdentifiers.compactMap { UTType($0) }
        panel.message = "Choose pictures, videos or a folder."
        panel.begin { [weak self] response in
            if response == .OK { self?.open(panel.urls, in: viewer) }
        }
    }

    @objc func openRecent(_ sender: NSMenuItem) { (sender.representedObject as? URL).map { open([$0]) } }

    @objc func showSettings(_ sender: Any?) { SettingsWindow.shared.show() }

    @objc func showProjectPage(_ sender: Any?) { NSWorkspace.shared.open(URL(string: "https://github.com/shlomi1993/pixstep")!) }
}
