import AppKit
import ViewerCore
import ViewerTestSupport
import XCTest

@testable import Pixstep

/// TIFF files with several pages.
@MainActor
final class PageTests: ViewerTestCase {
    /// Three pages, between two pictures.
    private func openPages(orientation: Int? = nil) {
        fixtures.small("a.jpg")
        fixtures.tiff(
            "b.tif",
            [
                .init(width: 600, height: 400, orientation: orientation), .init(width: 300, height: 200, orientation: orientation),
                .init(width: 200, height: 300),
            ])
        fixtures.small("c.jpg")
        open(fixtures.url("b.tif"))
    }

    private var place: String { "\(status) | \(model.pageText) | \(model.dimensionsText)" }
    private func strip(_ id: String = "page.number") -> Bool {
        func isShown(_ view: NSView) -> Bool { view.accessibilityLabel() == "Pages" ? !view.isHidden : view.subviews.contains(where: isShown) }
        return isShown(viewer.window!.contentView!)
    }

    /// Sends a key the way AppKit does: to the window first, then to the menus.
    @discardableResult
    private func pressShortcut(_ code: UInt16, _ character: Int, _ modifiers: NSEvent.ModifierFlags) -> Bool {
        let text = String(UnicodeScalar(UInt32(character))!)
        let event = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: modifiers.union([.function, .numericPad]), timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: viewer.window!.windowNumber, context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code)!
        return viewer.window!.performKeyEquivalent(with: event) || NSApp.mainMenu!.performKeyEquivalent(with: event)
    }
    private func nextPage() { pressShortcut(Self.right, NSRightArrowFunctionKey, .option) }
    private func previousPage() { pressShortcut(Self.left, NSLeftArrowFunctionKey, .option) }

    func testStepsThroughPagesAndFiles() {
        openPages()
        XCTAssertEqual(place, "b.tif | 2 of 3 | Page 1 of 3 | 600 × 400")
        XCTAssertTrue(strip())
        XCTAssertFalse(model.canGoToPreviousPage)
        previousPage()
        XCTAssertEqual(model.page, 0, "it stops at the first page")
        nextPage()
        settle()
        XCTAssertEqual(place, "b.tif | 2 of 3 | Page 2 of 3 | 300 × 200")
        nextPage()
        settle()
        XCTAssertEqual(place, "b.tif | 2 of 3 | Page 3 of 3 | 200 × 300")
        XCTAssertEqual(Fixtures.cornerLetters(canvas.image!.cgImage), "RGYB")
        XCTAssertFalse(model.canGoToNextPage)
        nextPage()
        settle()
        XCTAssertEqual(model.page, 2, "and at the last")
        previousPage()
        settle()
        XCTAssertEqual(model.page, 1)
        press(Self.right)
        settle()
        XCTAssertEqual(status, "c.jpg | 3 of 3", "the arrow keys go to other files")
        XCTAssertFalse(strip())
        press(Self.left)
        settle()
        XCTAssertEqual(model.pageText, "Page 1 of 3", "back at the first page")
    }

    func testTheBarStaysWhileAPageLoads() {
        openPages()
        var counts: [Int] = []
        let observer = model.$pageCount.dropFirst().sink { counts.append($0) }
        nextPage()
        settle()
        nextPage()
        settle()
        XCTAssertEqual(counts, [], "it does not flicker")
        observer.cancel()
    }

    func testTheNextPageIsLoadedInAdvance() throws {
        openPages()
        let next = try XCTUnwrap(model.current).at(page: 1)
        waitUntil("the next page is ready") { Pictures.loader.cached(next) != nil }
    }

    func testButtonsAndMenus() {
        openPages()
        let (next, previous) = (#selector(ViewerWindowController.goToNextPage(_:)), #selector(ViewerWindowController.goToPreviousPage(_:)))
        func isEnabled(_ action: Selector) -> Bool { viewer.validateMenuItem(NSMenuItem(title: "", action: action, keyEquivalent: "")) }
        XCTAssertTrue(isEnabled(next))
        XCTAssertFalse(isEnabled(previous))
        viewer.perform(.nextPage)
        settle()
        XCTAssertEqual(model.page, 1)
        XCTAssertTrue(isEnabled(previous))
        viewer.perform(.previousPage)
        settle()
        XCTAssertEqual(model.page, 0)
        press(Self.right)
        settle()
        XCTAssertFalse(isEnabled(next), "a picture has no pages")
    }

    func testTheZoomStaysOnTheNextPage() {
        fixtures.tiff("a.tif", [.init(width: 2400, height: 1800), .init(width: 2000, height: 3000)])
        open(fixtures.url("a.tif"))
        canvas.zoom(.actualSize)
        nextPage()
        settle()
        XCTAssertEqual(canvas.viewport.zoom, 1)
        XCTAssertFalse(canvas.viewport.isFit)
    }

    /// macOS can only change the orientation of the first page, so this is Pixstep's own work.
    func testARotationIsSavedToThePageOnScreen() throws {
        for orientation in [1, nil] {
            set(Preferences.RotationPolicy.save.rawValue, Preferences.Key.rotation)
            openPages(orientation: orientation)
            nextPage()
            settle()
            viewer.rotateRight(nil)
            XCTAssertEqual(model.dimensionsText, "200 × 300")
            nextPage()
            settle()
            viewer.rotateRight(nil)
            previousPage()
            finishSaving()
            let sizes = try (0..<3).map { try ImageDecoder().decode(fixtures.url("b.tif"), page: $0, maxPixel: nil).pixelSize }
            XCTAssertEqual(sizes, [CGSize(width: 600, height: 400), CGSize(width: 200, height: 300), CGSize(width: 300, height: 200)])
            XCTAssertEqual(place, "b.tif | 2 of 3 | Page 2 of 3 | 200 × 300", "it looks the same once it is saved")
            XCTAssertEqual(model.turns % 4, 0)
            viewer.close()
        }
    }

    func testUndoGoesBackToTheTurnedPage() {
        set(Preferences.RotationPolicy.viewOnly.rawValue, Preferences.Key.rotation)
        openPages()
        nextPage()
        settle()
        viewer.rotateRight(nil)
        press(Self.right)
        settle()
        XCTAssertEqual(status, "c.jpg | 3 of 3")
        model.undoManager.undo()
        settle()
        waitUntil("the page is back") { self.model.pageText == "Page 2 of 3" }
        XCTAssertEqual(status, "b.tif | 2 of 3")
    }

    func testTheClipboardGetsThePageOnScreen() throws {
        openPages()
        nextPage()
        settle()
        viewer.copy(nil)
        let copied = try XCTUnwrap(pasteboard.data(forType: .tiff).flatMap(NSBitmapImageRep.init(data:)))
        XCTAssertEqual([copied.pixelsWide, copied.pixelsHigh], [300, 200])
    }

    func testAFileThatLosesPagesShowsTheLastOne() {
        openPages()
        nextPage()
        settle()
        nextPage()
        settle()
        fixtures.tiff("b.tif", [.init(width: 600, height: 400), .init(width: 320, height: 200)])
        waitUntil("the change is noticed") { self.model.pageCount == 2 }
        settle()
        XCTAssertEqual(place, "b.tif | 2 of 3 | Page 2 of 2 | 320 × 200")
    }

    func testASlideShowComesBackToThePage() {
        openPages()
        nextPage()
        settle()
        XCTAssertTrue(model.select(path: fixtures.url("b.tif").path), "how a slide show returns to the file it started from")
        XCTAssertEqual(model.page, 1)
    }

    /// Two menu items have ⌥→: this one, and Forward 5 Seconds.
    func testTheSameKeySkipsInAVideo() {
        set(false, Preferences.Key.playsVideos)
        fixtures.video("a.mp4", seconds: 20)
        open(fixtures.url("a.mp4"))
        waitUntil("the player is ready") { self.model.playback.duration > 0 && self.model.playback.player?.currentItem?.status == .readyToPlay }
        XCTAssertFalse(strip())
        nextPage()
        waitUntil("it skips forward") { abs(self.model.playback.time - 5) < 0.2 }
        previousPage()
        waitUntil("and back") { self.model.playback.time < 0.2 }
    }
}
