import AppKit
import CoreImage
import ViewerCore
import ViewerTestSupport
import XCTest

@testable import Pixstep

/// Pictures with highlights brighter than white. They pretend that the screen can show them.
final class HDRTests: ViewerTestCase {
    private let corners = Fixtures.hdrCorners
    private var layer: HDRLayer { canvas.hdrLayer }
    private var isLit: Bool { layer.contents != nil && layer.wantsExtendedDynamicRangeContent }

    override func setUp() async throws {
        try await super.setUp()
        HDRLayer.headroom = { _ in 4 }
    }

    override func tearDown() async throws {
        HDRLayer.headroom = { _ in 1 }
        try await super.tearDown()
    }

    private func wait(_ seconds: TimeInterval) { RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds * Self.slack.squareRoot())) }

    private func assertCorners(_ layer: HDRLayer, _ expected: [Float], line: UInt = #line) throws {
        let picture = CIImage(ioSurface: try XCTUnwrap(layer.contents as? IOSurface, line: line))
        let space = CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3)!
        let image = try XCTUnwrap(CIContext().createCGImage(picture, from: picture.extent, format: .RGBAf, colorSpace: space), line: line)
        let found = Fixtures.brightness(image)
        for (value, wanted) in zip(found, expected) { XCTAssertEqual(value, wanted, accuracy: max(0.05, wanted * 0.05), "\(found)", line: line) }
    }

    func testThePictureOnScreenLightsUpAndTheNextOneDoesNot() throws {
        try fixtures.hdr("a.heic", .pq)
        fixtures.small("b.jpg")
        open(fixtures.url("a.heic"))
        XCTAssertNil(layer.contents, "the normal version comes first")
        waitUntil("it lights up") { self.isLit }
        try assertCorners(layer, corners)
        XCTAssertEqual(layer.frame, layer.superlayer?.bounds, "exactly over the normal version")
        XCTAssertLessThanOrEqual(Fixtures.brightness(canvas.image!.cgImage).max()!, 1.01, "copying, printing and saving use the normal version")
        press(Self.right)
        settle()
        XCTAssertFalse(isLit)
        XCTAssertNil(layer.contents)
        XCTAssertFalse(layer.wantsExtendedDynamicRangeContent, "the screen can go back to normal")
        wait(0.4)
        XCTAssertNil(layer.contents)
    }

    func testPicturesTheUserPassesByAreNotLoaded() throws {
        for index in 1...6 { try fixtures.hdr("\(index).heic", .hlg) }
        open(fixtures.url("1.heic"))
        for _ in 0..<5 {
            press(Self.right)
            settle()
            XCTAssertNil(layer.contents)
        }
        waitUntil("the last one lights up") { self.isLit }
        XCTAssertEqual(status, "6.heic | 6 of 6")
    }

    func testOnlyOnScreensThatCanShowItAndIfTheUserWantsIt() throws {
        try fixtures.hdr("a.heic", .pq)
        HDRLayer.headroom = { _ in 1 }
        open(fixtures.url("a.heic"))
        wait(0.5)
        XCTAssertNil(layer.contents)
        // The window is dragged to a better screen, and back.
        HDRLayer.headroom = { _ in 4 }
        viewer.windowDidChangeScreen(Notification(name: NSWindow.didChangeScreenNotification))
        waitUntil("it lights up") { self.isLit }
        HDRLayer.headroom = { _ in 1 }
        viewer.windowDidChangeScreen(Notification(name: NSWindow.didChangeScreenNotification))
        XCTAssertNil(layer.contents)
        HDRLayer.headroom = { _ in 4 }
        app.applicationDidChangeScreenParameters(Notification(name: NSApplication.didChangeScreenParametersNotification))
        waitUntil("it lights up again") { self.isLit }
        set(false, Preferences.Key.showsHDR)
        model.settingsChanged()
        XCTAssertNil(layer.contents)
        set(true, Preferences.Key.showsHDR)
        model.settingsChanged()
        waitUntil("the setting works at once") { self.isLit }
    }

    func testZoomingInLoadsTheHighlightsInFullResolutionToo() throws {
        guard let url = try fixtures.hdr("a.jpg", .gainMapJPEG, width: 8000, height: 6000) else { throw XCTSkip("needs macOS 15") }
        open(url)
        waitUntil("it lights up") { self.isLit }
        XCTAssertLessThan((layer.contents as! IOSurface).width, 8000)
        canvas.zoom(.actualSize)
        XCTAssertTrue(isLit, "it stays lit while the rest is loaded")
        waitUntil("the full picture arrives") { (self.layer.contents as? IOSurface)?.width == 8000 }
        XCTAssertEqual(canvas.image?.resolution, 1)
        try assertCorners(layer, corners)
    }

    func testARotationThatIsSavedKeepsTheHighlights() throws {
        try fixtures.hdr("a.heic", .pq)
        set("save", Preferences.Key.rotation)
        open(fixtures.url("a.heic"))
        waitUntil("it lights up") { self.isLit }
        press(47, ".", .control)
        XCTAssertTrue(isLit, "it turns with the picture")
        model.saveRotation()
        finishSaving()
        XCTAssertEqual(model.dimensionsText, "480 × 640")
        waitUntil("the saved picture lights up") { self.isLit }
        try assertCorners(layer, [corners[3], corners[0], corners[1], corners[2]])
    }

    func testNormalPicturesStayAsTheyAre() {
        fixtures.write(Fixtures.scene(width: 800, height: 600), "a.jpg")
        fixtures.animatedGIF("b.gif")
        fixtures.svg("c.svg")
        open(fixtures.url("a.jpg"))
        for _ in 0..<3 {
            wait(0.4)
            XCTAssertNil(layer.contents)
            press(Self.right)
            settle()
        }
    }

    func testTheSlideShowLightsUpToo() throws {
        set("fade", Preferences.Key.transition)
        try fixtures.hdr("a.heic", .pq)
        fixtures.small("b.jpg")
        open(fixtures.url("a.heic"))
        viewer.startSlideshow(in: NSRect(x: 40, y: 40, width: 320, height: 200))
        let show = try XCTUnwrap(viewer.slideshow)
        func lit(_ layer: CALayer?) -> HDRLayer? {
            if let found = layer as? HDRLayer, found.contents != nil { return found }
            return layer?.sublayers?.lazy.compactMap(lit).first
        }
        let window = try XCTUnwrap(NSApp.windows.first { $0.accessibilityIdentifier() == "slideshow" && $0.isVisible })
        waitUntil("the slide lights up") { lit(window.contentView?.layer) != nil }
        try assertCorners(XCTUnwrap(lit(window.contentView?.layer)), corners)
        show.next()
        waitUntil("the next slide is there") { show.current?.name == "b.jpg" && lit(window.contentView?.layer) == nil }
        show.end()
    }
}
