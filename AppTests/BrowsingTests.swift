import AppKit
import ViewerCore
import ViewerTestSupport
import XCTest

@testable import Pixstep

/// The signature feature: open one file, step through its folder.
final class BrowsingTests: ViewerTestCase {
    func testOneFileOpensItsWholeFolder() {
        ["img1.jpg", "img2.jpg", "img10.jpg", "img20.jpg"].forEach { fixtures.small($0) }
        fixtures.data("notes.txt", Data("x".utf8))
        open(fixtures.url("img2.jpg"))
        XCTAssertEqual(status, "img2.jpg | 2 of 4")
        XCTAssertTrue(model.viewport.isFit)
        press(Self.right)
        settle()
        XCTAssertEqual(status, "img10.jpg | 3 of 4", "natural order")
        press(Self.right)
        press(Self.right)
        settle()
        XCTAssertEqual(status, "img1.jpg | 1 of 4", "wraps")
        press(Self.left)
        settle()
        XCTAssertEqual(status, "img20.jpg | 4 of 4")
    }

    func testEveryBrowsingKey() {
        (1...5).forEach { fixtures.small("\($0).jpg") }
        open(fixtures.url("3.jpg"))
        for (key, modifiers, expected) in [
            (Self.pageDown, [], "4"), (Self.pageUp, [], "3"), (Self.space, [], "4"), (Self.space, .shift, "3"), (Self.home, [], "1"), (Self.end, [], "5"),
            (Self.left, [], "4"),
        ] as [(UInt16, NSEvent.ModifierFlags, String)] {
            press(key, "", modifiers)
            settle()
            XCTAssertEqual(viewer.window?.title, "\(expected).jpg")
        }
    }

    func testWrappingCanBeTurnedOff() {
        ["a.jpg", "b.jpg"].forEach { fixtures.small($0) }
        set(false, Preferences.Key.wraps)
        open(fixtures.url("b.jpg"))
        press(Self.right)
        settle()
        XCTAssertEqual(status, "b.jpg | 2 of 2")
        XCTAssertFalse(model.canGoNext)
    }

    func testSeveralFilesBrowseOnlyThatSelection() {
        ["a.jpg", "b.jpg", "c.jpg", "d.jpg"].forEach { fixtures.small($0) }
        open(fixtures.url("d.jpg"), fixtures.url("b.jpg"))
        XCTAssertEqual(status, "b.jpg | 1 of 2")
        press(Self.right)
        settle()
        XCTAssertEqual(status, "d.jpg | 2 of 2")
        press(Self.right)
        settle()
        XCTAssertEqual(status, "b.jpg | 1 of 2")
        fixtures.small("e.jpg")
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.8))
        XCTAssertEqual(model.playlist.count, 2, "new files do not join a selection")
    }

    func testOpeningAFolderStartsAtItsFirstPicture() {
        ["2.jpg", "10.jpg"].forEach { fixtures.small($0) }
        open(fixtures.folder)
        XCTAssertEqual(status, "2.jpg | 1 of 2")
    }

    func testOpeningAnEmptyFolderSaysSo() {
        open(fixtures.folder)
        guard case .empty = model.phase else { return XCTFail("expected the empty state") }
        fixtures.small("later.jpg")
        waitUntil("a new file appears by itself") { self.model.current?.name == "later.jpg" }
    }

    func testAHiddenFileOpenedByNameJoinsTheList() {
        fixtures.small("a.jpg")
        fixtures.small(".hidden.jpg")
        open(fixtures.url(".hidden.jpg"))
        XCTAssertEqual(model.playlist.count, 2)
        XCTAssertEqual(viewer.window?.title, ".hidden.jpg")
    }

    func testHebrewNames() {
        ["תמונה 1.jpg", "תמונה 2.jpg", "תמונה 10.jpg"].forEach { fixtures.small($0) }
        open(fixtures.url("תמונה 2.jpg"))
        XCTAssertEqual(status, "תמונה 2.jpg | 2 of 3")
        press(Self.right)
        settle()
        XCTAssertEqual(viewer.window?.title, "תמונה 10.jpg")
    }

    /// Keys pressed while a slow folder is still being read must not be lost.
    func testKeysPressedBeforeTheFolderIsReadCountLater() throws {
        try fixtures.many(300, prefix: "p", width: 64, height: 48)
        app.application(NSApp, open: [fixtures.url("p1.jpg")])
        let model = app.viewers.last!.model
        model.move(.next)
        model.move(.next)
        waitUntil("the list arrives") { !model.isIndexing }
        XCTAssertEqual(model.current?.name, "p3.jpg")
    }

    func testFilesOnTheCommandLine() {
        let path = fixtures.small("a.jpg").path
        XCTAssertEqual(AppDelegate.filesOnCommandLine(["Pixstep", "-wrapAround", "NO", path, "/no/such/file.jpg"]).map(\.path), [path])
        XCTAssertEqual(AppDelegate.filesOnCommandLine(["Pixstep"]), [])
    }

    // MARK: Windows

    func testEachFileGetsAWindowUnlessItIsAlreadyOpen() {
        ["a.jpg", "b.jpg"].forEach { fixtures.small($0) }
        open(fixtures.url("a.jpg"))
        open(fixtures.url("b.jpg"))
        XCTAssertEqual(app.viewers.count, 2)
        app.application(NSApp, open: [fixtures.url("a.jpg")])
        XCTAssertEqual(app.viewers.count, 2)
        set(true, Preferences.Key.reusesWindow)
        fixtures.small("c.jpg")
        app.application(NSApp, open: [fixtures.url("c.jpg")])
        XCTAssertEqual(app.viewers.count, 2)
    }

    // MARK: Sorting

    func testSortOrderIsRememberedPerFolder() throws {
        for (name, date) in [("a.jpg", 300), ("b.jpg", 100), ("c.jpg", 200)] {
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: Double(date))], ofItemAtPath: fixtures.small(name).path)
        }
        open(fixtures.url("a.jpg"))
        model.sort(by: PictureOrder(.dateModified, ascending: false))
        settle()
        XCTAssertEqual(model.playlist.items.map(\.name), ["a.jpg", "c.jpg", "b.jpg"])
        XCTAssertEqual(status, "a.jpg | 1 of 3")
        viewer.close()
        open(fixtures.url("b.jpg"))
        XCTAssertEqual(status, "b.jpg | 3 of 3")
    }

    func testSortByDateTaken() {
        fixtures.write(Fixtures.corners(width: 40, height: 30), "a.jpg", taken: "2022:01:01 00:00:00")
        fixtures.write(Fixtures.corners(width: 40, height: 30), "b.jpg", taken: "2021:01:01 00:00:00")
        open(fixtures.url("a.jpg"))
        model.sort(by: PictureOrder(.dateTaken))
        settle()
        XCTAssertEqual(model.playlist.items.map(\.name), ["b.jpg", "a.jpg"])
    }
}

/// The folder changes while a picture is open.
final class LiveFolderTests: ViewerTestCase {
    func testAddingFilesKeepsThePicture() {
        ["b.jpg", "d.jpg"].forEach { fixtures.small($0) }
        open(fixtures.url("d.jpg"))
        fixtures.small("a.jpg")
        fixtures.small("c.jpg")
        waitUntil("both are listed") { self.model.playlist.count == 4 }
        XCTAssertEqual(status, "d.jpg | 4 of 4")
    }

    func testRenamingTheCurrentFileFollowsIt() throws {
        ["a.jpg", "b.jpg", "c.jpg"].forEach { fixtures.small($0) }
        open(fixtures.url("a.jpg"))
        canvas.zoom(.actualSize)
        try FileManager.default.moveItem(at: fixtures.url("a.jpg"), to: fixtures.url("z.jpg"))
        waitUntil("the title changes") { self.viewer.window?.title == "z.jpg" }
        settle()
        XCTAssertEqual(status, "z.jpg | 3 of 3")
    }

    func testDeletingTheCurrentFileShowsItsNeighbor() throws {
        ["a.jpg", "b.jpg", "c.jpg"].forEach { fixtures.small($0) }
        open(fixtures.url("b.jpg"))
        try FileManager.default.removeItem(at: fixtures.url("b.jpg"))
        waitUntil("the neighbor is shown") { self.model.current?.name == "c.jpg" }
        settle()
        XCTAssertEqual(status, "c.jpg | 2 of 2")
    }

    func testDeletingEverythingThenAddingAFile() throws {
        fixtures.small("a.jpg")
        open(fixtures.url("a.jpg"))
        try FileManager.default.removeItem(at: fixtures.url("a.jpg"))
        waitUntil("nothing is left") { self.model.current == nil }
        XCTAssertNil(canvas.image)
        fixtures.small("b.jpg")
        waitUntil("the new file is shown") { self.model.image != nil }
        XCTAssertEqual(status, "b.jpg | 1 of 1")
    }

    func testEditingTheCurrentFileUpdatesThePictureAndKeepsTheZoom() {
        fixtures.write(Fixtures.corners(width: 3000, height: 2000), "a.jpg")
        open(fixtures.url("a.jpg"))
        canvas.zoom(.actualSize)
        fixtures.write(Fixtures.scene(width: 3000, height: 2000), "a.jpg")
        let before = model.current?.version
        waitUntil("the change is noticed") { self.model.current?.version != before && self.canvas.item?.version == self.model.current?.version }
        XCTAssertEqual(model.viewport.zoom, 1)
    }
}
