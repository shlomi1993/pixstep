import AppKit
import ViewerCore
import ViewerTestSupport
import XCTest

@testable import Pixstep

/// Settings that exist only in memory, so that the developer's are never read or changed and no files are left behind.
final class MemoryDefaults: UserDefaults {
    private let values = Locked<[String: Any]>([:])
    private let registered = Locked<[String: Any]>([:])

    init() { super.init(suiteName: nil)! }

    override func object(forKey key: String) -> Any? { values.withLock { $0[key] } ?? registered.withLock { $0[key] } }
    override func set(_ value: Any?, forKey key: String) { values.withLock { $0[key] = value } }
    override func set(_ value: Bool, forKey key: String) { set(value as Any?, forKey: key) }
    override func removeObject(forKey key: String) { values.withLock { $0[key] = nil } }
    override func register(defaults: [String: Any]) { registered.withLock { $0.merge(defaults) { $1 } } }
    override func bool(forKey key: String) -> Bool { object(forKey: key) as? Bool ?? false }
    override func string(forKey key: String) -> String? { object(forKey: key) as? String }
    override func data(forKey key: String) -> Data? { object(forKey: key) as? Data }
    override func array(forKey key: String) -> [Any]? { object(forKey: key) as? [Any] }
    override func stringArray(forKey key: String) -> [String]? { object(forKey: key) as? [String] }
    override func dictionary(forKey key: String) -> [String: Any]? { object(forKey: key) as? [String: Any] }
}

/// Runs a real viewer window inside the test process.
@MainActor
class ViewerTestCase: XCTestCase {
    var fixtures: Fixtures!
    private(set) var viewer: ViewerWindowController!
    /// Not the one the developer is using.
    let pasteboard = NSPasteboard(name: NSPasteboard.Name("PixstepTests"))
    /// CI multiplies every time limit, because its virtual machines are slow and uneven.
    static let slack = ProcessInfo.processInfo.environment["SPEED_SLACK"].flatMap(Double.init) ?? 1

    var app: AppDelegate { NSApp.delegate as! AppDelegate }
    var model: ViewerModel { viewer.model }
    var canvas: CanvasView { viewer.canvas }

    override func setUp() async throws {
        fixtures = try Fixtures()
        let settings = MemoryDefaults()
        settings.set(false, forKey: Preferences.Key.quitsWithLastWindow)
        settings.set(false, forKey: Preferences.Key.animates)
        Preferences.defaults = settings
        // The same on every Mac. The HDR tests turn it on.
        HDRLayer.headroom = { _ in 1 }
        app.viewers.forEach { $0.close() }
    }

    override func tearDown() async throws {
        app.viewers.forEach { $0.close() }
        ViewerModel.finishWriting()
        fixtures.remove()
    }

    func set(_ value: Any, _ key: String) { Preferences.defaults.set(value, forKey: key) }

    /// Opens files the way Finder does, through the app delegate.
    func open(_ urls: URL..., size: NSSize = NSSize(width: 900, height: 700), file: StaticString = #filePath, line: UInt = #line) {
        app.application(NSApp, open: urls)
        viewer = app.viewers.last
        viewer.pasteboard = pasteboard
        // Off to the side and behind other windows, so a run does not get in the way or receive stray input.
        viewer.window?.setFrame(NSRect(origin: NSPoint(x: 60, y: 60), size: size), display: true)
        settle(file: file, line: line)
    }

    /// Waits until the folder is read and the picture is on screen.
    func settle(file: StaticString = #filePath, line: UInt = #line) {
        waitUntil("the viewer settles", file: file, line: line) {
            if self.model.isIndexing { return false }
            if case .loading = self.model.phase { return false }
            return true
        }
    }

    func waitUntil(_ what: String, timeout: TimeInterval = 10, file: StaticString = #filePath, line: UInt = #line, _ condition: () -> Bool) {
        let limit = Date(timeIntervalSinceNow: timeout * Self.slack)
        while !condition() {
            guard Date() < limit else { return XCTFail("timed out waiting until \(what)", file: file, line: line) }
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.002))
        }
    }

    func press(_ code: UInt16, _ characters: String = "", _ modifiers: NSEvent.ModifierFlags = [], isRepeat: Bool = false) {
        let event = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: viewer.window!.windowNumber,
            context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: isRepeat, keyCode: code)!
        viewer.keyDown(with: event)
    }

    /// Presses a button of the alert attached to the window.
    func answer(_ button: String, file: StaticString = #filePath, line: UInt = #line) {
        func find(_ view: NSView) -> NSButton? { (view as? NSButton).flatMap { $0.title == button ? $0 : nil } ?? view.subviews.lazy.compactMap(find).first }
        waitUntil("the question appears", file: file, line: line) { self.viewer.window?.attachedSheet != nil }
        guard let found = viewer.window?.attachedSheet?.contentView.flatMap(find) else { return XCTFail("no button “\(button)”", file: file, line: line) }
        found.performClick(nil)
        waitUntil("the question closes", file: file, line: line) { self.viewer.window?.attachedSheet == nil }
    }

    /// Waits for files that are being written, and for the window to notice.
    func finishSaving() {
        waitUntil("the file is saved") { !self.model.isSaving }
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        settle()
    }

    /// The corners of a file as another app would display it.
    func corners(_ name: String) -> String {
        (try? ImageDecoder().decode(fixtures.url(name), maxPixel: nil)).map { Fixtures.cornerLetters($0.cgImage) } ?? "unreadable"
    }

    static let (left, right, space, pageUp, pageDown, home, end, delete): (UInt16, UInt16, UInt16, UInt16, UInt16, UInt16, UInt16, UInt16) = (
        123, 124, 49, 116, 121, 115, 119, 51
    )

    /// What a user would read: the file name and position.
    var status: String { "\(viewer.window!.title) | \(model.positionText)" }

    /// The canvas as drawn, at one pixel per point.
    func snapshot() -> CGImage {
        CATransaction.flush()
        let size = canvas.bounds.size
        let context = CGContext(
            data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        canvas.layer!.render(in: context)
        return context.makeImage()!
    }
}
