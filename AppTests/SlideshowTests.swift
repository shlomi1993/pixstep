import AppKit
import ViewerCore
import ViewerTestSupport
import XCTest

@testable import Pixstep

/// Runs the slide show in a small area instead of the whole screen, so that tests do not take over the display.
final class SlideshowTests: ViewerTestCase {
    private let area = NSRect(x: 40, y: 40, width: 320, height: 200)
    private var show: SlideshowController! { viewer.slideshow }

    override func setUp() async throws {
        try await super.setUp()
        set("none", Preferences.Key.transition)
        (1...4).forEach { fixtures.small("\($0).jpg") }
    }

    private func start(_ name: String) {
        open(fixtures.url(name))
        viewer.startSlideshow(in: area)
        waitUntil("it starts") { self.show?.current != nil }
    }

    private func key(_ code: UInt16) {
        let window = NSApp.windows.first { $0.accessibilityIdentifier() == "slideshow" && $0.isVisible }!
        window.keyDown(
            with: NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: "",
                charactersIgnoringModifiers: "",
                isARepeat: false, keyCode: code)!)
    }

    func testArrowsMoveAndEscapeReturnsToTheLastPicture() {
        start("2.jpg")
        XCTAssertEqual(show.current?.name, "2.jpg", "begins with the picture on screen")
        key(Self.right)
        key(Self.right)
        XCTAssertEqual(show.current?.name, "4.jpg")
        key(Self.right)
        XCTAssertEqual(show.current?.name, "1.jpg", "loops")
        key(Self.left)
        key(Self.left)
        XCTAssertEqual(show.current?.name, "3.jpg")
        key(53)
        XCTAssertNil(viewer.slideshow)
        settle()
        XCTAssertEqual(status, "3.jpg | 3 of 4", "the window follows")
    }

    func testAdvancesByItselfUnlessPaused() {
        set("fast", Preferences.Key.speed)
        start("1.jpg")
        waitUntil("it advances", timeout: 5) { self.show.current?.name == "2.jpg" }
        key(Self.space)
        XCTAssertFalse(show.isPlaying)
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 3.4))
        XCTAssertEqual(show.current?.name, "2.jpg")
        show.end()
    }

    /// The slides once covered the controls, which worked but could not be seen.
    func testMovingTheMouseShowsTheControlsAboveThePicture() throws {
        start("1.jpg")
        let window = try XCTUnwrap(NSApp.windows.first { $0.accessibilityIdentifier() == "slideshow" && $0.isVisible })
        let stage = try XCTUnwrap(window.contentView)
        let controls = try XCTUnwrap(stage.subviews.first)
        XCTAssertTrue(controls.isHidden)
        stage.mouseMoved(
            with: NSEvent.mouseEvent(
                with: .mouseMoved, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                clickCount: 0, pressure: 0)!)
        XCTAssertFalse(controls.isHidden)
        // The slides were added first, so the controls are above them as long as nothing is raised.
        XCTAssertEqual(stage.layer?.sublayers?.map(\.zPosition).max(), 0)
        waitUntil("they hide again", timeout: 5) { controls.isHidden }
        show.end()
    }

    func testStopsAtTheEndWithoutLoop() {
        set(false, Preferences.Key.loop)
        start("4.jpg")
        key(Self.right)
        XCTAssertNil(viewer.slideshow)
    }

    func testShuffleShowsEveryPictureOnce() {
        set(true, Preferences.Key.shuffle)
        start("3.jpg")
        var seen = [show.current!.name]
        for _ in 0..<3 {
            key(Self.right)
            seen.append(show.current!.name)
        }
        XCTAssertEqual(seen.first, "3.jpg")
        XCTAssertEqual(Set(seen).count, 4)
        show.end()
    }

    func testSkipsBrokenFilesAndEndsIfNothingCanBeShown() {
        fixtures.corrupt("2.jpg")
        fixtures.corrupt("3.jpg")
        start("1.jpg")
        key(Self.right)
        waitUntil("the broken ones are skipped") { self.show.current?.name == "4.jpg" }
        show.end()
        viewer.close()
        ["1.jpg", "4.jpg"].forEach { fixtures.corrupt($0) }
        open(fixtures.url("1.jpg"))
        viewer.startSlideshow(in: area)
        waitUntil("it gives up") { self.viewer.slideshow == nil }
    }

    func testEveryTransition() {
        start("1.jpg")
        for transition in Preferences.Transition.allCases {
            Preferences.slideshowTransition = transition
            key(Self.right)
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))
            key(Self.left)
        }
        XCTAssertEqual(show.current?.name, "1.jpg")
        viewer.close()
        XCTAssertNil(viewer.slideshow, "closing the window ends the show")
    }
}
