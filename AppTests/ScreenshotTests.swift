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
        fixtures.video("beach 26.mp4", of: Fixtures.scene(width: 1920, height: 1080, seed: 45), seconds: 42, framesPerSecond: 5, sound: true)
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

    /// A sheet of paper with a title and lines where the text would be.
    private static func scan(page: Int) -> CGImage {
        let size = NSSize(width: 1240, height: 1754)
        let image = NSImage(size: size, flipped: true) { _ in
            NSColor(white: 0.99, alpha: 1).setFill()
            NSRect(origin: .zero, size: size).fill()
            "Page \(page)".draw(at: NSPoint(x: 140, y: 130), withAttributes: [.font: NSFont.systemFont(ofSize: 64, weight: .semibold)])
            NSColor(white: 0.72, alpha: 1).setFill()
            for line in 0..<28 where line % 7 != 6 {
                NSRect(x: 140, y: 290 + Double(line) * 46, width: line % 7 == 5 ? 520 : 960 - Double(line * 37 % 90), height: 14).fill()
            }
            return true
        }
        return image.cgImage(forProposedRect: nil, context: nil, hints: nil)!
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
            press(Self.left)
            settle()
            if name == "light" { try photograph(viewer.window!, "error") }
            viewer.close()
        }
        NSApp.appearance = NSAppearance(named: .aqua)
        open(fixtures.url("beach 11.jpg"), size: size)
        app.showSettings(nil)
        let settings = try XCTUnwrap(NSApp.windows.first { $0.accessibilityIdentifier() == "settings" })
        try photograph(settings, "settings")
        settings.close()

        set(false, Preferences.Key.playsVideos)
        open(fixtures.url("beach 26.mp4"), size: size)
        waitUntil("the player is ready") { self.model.playback.player != nil }
        model.playback.seek(to: 15.2)
        try photograph(viewer.window!, "video")
        viewer.close()

        let folder = try Fixtures(name: "Scans")
        defer { folder.remove() }
        open(folder.tiff("contract.tif", (1...5).map { .init(Self.scan(page: $0)) }), size: size)
        viewer.goToNextPage(nil)
        settle()
        try photograph(viewer.window!, "pages")
        viewer.close()
        open(fixtures.url("beach 11.jpg"), size: size)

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
