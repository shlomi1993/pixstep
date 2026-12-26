import AppKit
import ViewerCore
import ViewerTestSupport
import XCTest

@testable import Pixstep

/// Poses the real windows for scripts/screenshots.sh, which photographs them from outside. Skipped otherwise.
final class ScreenshotTests: ViewerTestCase {
    private var exchange: URL!

    override func setUp() async throws {
        guard let path = ProcessInfo.processInfo.environment["SCREENSHOTS"] else { throw XCTSkip("run scripts/screenshots.sh") }
        try await super.setUp()
        exchange = URL(fileURLWithPath: path)
        fixtures.remove()
        fixtures = try Fixtures(name: "Holiday")
        for index in 1...24 {
            let isTall = index % 7 == 4
            fixtures.write(
                Fixtures.scene(width: isTall ? 3024 : 4032, height: isTall ? 4032 : 3024, seed: index + 40), "beach \(index).jpg", taken: "2024:07:31 18:05:09")
        }
        fixtures.corrupt("beach 25.jpg")
    }

    override func tearDown() async throws {
        NSApp.appearance = nil
        if exchange != nil { try await super.tearDown() }
    }

    /// Asks the script for a picture of one window and waits until it is taken.
    private func photograph(_ window: NSWindow, _ name: String) throws {
        window.makeKeyAndOrderFront(nil)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.9))
        let request = exchange.appendingPathComponent(name)
        try Data("\(window.windowNumber)".utf8).write(to: request, options: .atomic)
        waitUntil("\(name) is taken") { !FileManager.default.fileExists(atPath: request.path) }
    }

    func testPose() throws {
        let size = NSSize(width: 1000, height: 720)
        for (appearance, name) in [(NSAppearance.Name.aqua, "light"), (.darkAqua, "dark")] {
            NSApp.appearance = NSAppearance(named: appearance)
            open(fixtures.url("beach 12.jpg"), size: size)
            try photograph(viewer.window!, "viewer-\(name)")
            canvas.zoom(.actualSize)
            _ = canvas.pan(x: 260, y: -120)
            try photograph(viewer.window!, "zoomed-\(name)")
            press(Self.end)
            settle()
            try photograph(viewer.window!, "error-\(name)")
            viewer.close()
        }
        NSApp.appearance = NSAppearance(named: .aqua)
        open(fixtures.url("beach 11.jpg"), size: size)
        press(Self.left)
        press(Self.right)
        press(Self.right)
        InfoPanel.shared.toggle(model.current)
        waitUntil("the info panel is there") { NSApp.windows.contains { $0.title == "Info" && $0.isVisible } }
        try photograph(NSApp.windows.first { $0.title == "Info" && $0.isVisible }!, "info")
        InfoPanel.shared.toggle(nil)
        app.showSettings(nil)
        let settings = try XCTUnwrap(NSApp.windows.first { $0.accessibilityIdentifier() == "settings" })
        let tabs = try XCTUnwrap(settings.contentViewController as? NSTabViewController)
        for (index, name) in ["general", "viewing", "slideshow"].enumerated() {
            tabs.selectedTabViewItemIndex = index
            try photograph(settings, "settings-\(name)")
        }
        settings.close()

        viewer.startSlideshow(in: NSRect(x: 60, y: 60, width: 1000, height: 625))
        let show = NSApp.windows.first { $0.accessibilityIdentifier() == "slideshow" && $0.isVisible }!
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 1))
        let move = NSEvent.mouseEvent(
            with: .mouseMoved, location: NSPoint(x: 500, y: 60), modifierFlags: [], timestamp: 0, windowNumber: show.windowNumber, context: nil, eventNumber: 0,
            clickCount: 0,
            pressure: 0)!
        show.contentView?.mouseMoved(with: move)
        try photograph(show, "slideshow")
        viewer.slideshow?.end()
    }
}
