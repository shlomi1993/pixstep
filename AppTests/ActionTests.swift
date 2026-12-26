import AppKit
import ViewerCore
import ViewerTestSupport
import XCTest

@testable import Pixstep

final class RotationTests: ViewerTestCase {
    private func open(_ names: String...) {
        names.forEach { fixtures.write(Fixtures.corners(width: 300, height: 200), $0) }
        open(fixtures.url(names[0]))
    }

    func testARotationIsSavedWhenMovingOn() throws {
        set("save", Preferences.Key.rotation)
        open("a.jpg", "b.jpg")
        let original = try Data(contentsOf: fixtures.url("a.jpg"))
        viewer.rotateRight(nil)
        XCTAssertEqual(model.dimensionsText, "200 × 300")
        XCTAssertEqual(try Data(contentsOf: fixtures.url("a.jpg")), original, "not before leaving")
        press(Self.right)
        finishSaving()
        XCTAssertEqual(corners("a.jpg"), "BRGY")
        press(Self.left)
        settle()
        XCTAssertEqual(model.dimensionsText, "200 × 300")
        XCTAssertEqual(model.turns, 0, "the file is upright by itself now")
        XCTAssertEqual(Fixtures.cornerLetters(canvas.image!.cgImage), "BRGY")
    }

    func testSavedWhenTheWindowClosesOrTheUserSwitchesApps() {
        set("save", Preferences.Key.rotation)
        open("a.jpg", "b.jpg")
        viewer.rotateLeft(nil)
        app.applicationDidResignActive(Notification(name: NSApplication.didResignActiveNotification))
        finishSaving()
        XCTAssertEqual(corners("a.jpg"), "GYBR")
        XCTAssertEqual(model.dimensionsText, "200 × 300", "still turned once, not twice")
        viewer.rotateLeft(nil)
        viewer.close()
        ViewerModel.finishWriting()
        XCTAssertEqual(corners("a.jpg"), "YBRG")
    }

    func testFourTurnsWriteNothing() throws {
        set("save", Preferences.Key.rotation)
        open("a.jpg", "b.jpg")
        let before = model.current?.version
        (0..<4).forEach { _ in viewer.rotateRight(nil) }
        press(Self.right)
        finishSaving()
        XCTAssertEqual(try FolderScanner.item(for: fixtures.url("a.jpg")).version, before)
    }

    func testQuickTurnsOnSeveralFilesAreAllSaved() {
        set("save", Preferences.Key.rotation)
        open("a.jpg", "b.jpg", "c.jpg")
        viewer.rotateRight(nil)
        press(Self.right)
        settle()
        viewer.rotateLeft(nil)
        press(Self.left)
        settle()
        XCTAssertEqual(model.dimensionsText, "200 × 300", "shown turned even while the file is being written")
        viewer.rotateRight(nil)
        press(Self.right)
        finishSaving()
        XCTAssertEqual(corners("a.jpg"), "YBRG")
        XCTAssertEqual(corners("b.jpg"), "GYBR")
        XCTAssertEqual(corners("c.jpg"), "RGYB")
    }

    func testViewOnlyNeverTouchesFiles() throws {
        set("viewOnly", Preferences.Key.rotation)
        open("a.jpg", "b.jpg")
        let original = try Data(contentsOf: fixtures.url("a.jpg"))
        viewer.rotateRight(nil)
        XCTAssertEqual(model.dimensionsText, "200 × 300")
        press(Self.right)
        finishSaving()
        XCTAssertEqual(try Data(contentsOf: fixtures.url("a.jpg")), original)
        press(Self.left)
        settle()
        XCTAssertEqual(model.dimensionsText, "300 × 200")
    }

    func testAsksOnceAndRemembersTheAnswer() {
        open("a.jpg", "b.jpg")
        viewer.rotateRight(nil)
        XCTAssertEqual(model.turns, 0)
        answer("Cancel")
        XCTAssertEqual(model.turns, 0)
        XCTAssertEqual(Preferences.rotationPolicy, .ask)
        viewer.rotateRight(nil)
        answer("Save Rotations")
        XCTAssertEqual(model.turns, 1)
        XCTAssertEqual(Preferences.rotationPolicy, .save)
        viewer.rotateRight(nil)
        XCTAssertNil(viewer.window?.attachedSheet)
        XCTAssertEqual(model.turns, 2)
    }

    func testFormatsThatCannotStoreARotationOnlyTurnTheView() throws {
        set("save", Preferences.Key.rotation)
        fixtures.write(Fixtures.corners(width: 300, height: 200), "a.bmp", type: "com.microsoft.bmp")
        fixtures.small("b.jpg")
        open(fixtures.url("a.bmp"))
        let original = try Data(contentsOf: fixtures.url("a.bmp"))
        viewer.rotateRight(nil)
        XCTAssertEqual(model.dimensionsText, "200 × 300")
        guard case .notice = model.banner else { return XCTFail("the user should be told") }
        press(Self.right)
        finishSaving()
        XCTAssertEqual(try Data(contentsOf: fixtures.url("a.bmp")), original)
        XCTAssertNil(model.banner)
    }

    func testAFileThatCannotBeWrittenIsReportedAndLeftAlone() throws {
        set("save", Preferences.Key.rotation)
        open("a.jpg", "b.jpg")
        let original = try Data(contentsOf: fixtures.url("a.jpg"))
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: fixtures.url("a.jpg").path)
        viewer.rotateRight(nil)
        press(Self.right)
        finishSaving()
        guard case .notice(let text) = model.banner else { return XCTFail("the user should be told") }
        XCTAssertTrue(text.contains("a.jpg"))
        XCTAssertEqual(try Data(contentsOf: fixtures.url("a.jpg")), original)
    }

    func testUndoTurnsBackEvenAfterMovingOn() {
        set("save", Preferences.Key.rotation)
        open("a.jpg", "b.jpg")
        viewer.rotateRight(nil)
        press(Self.right)
        finishSaving()
        XCTAssertEqual(model.undoManager.undoActionName, "Rotate Right")
        model.undoManager.undo()
        waitUntil("it goes back and turns") { self.model.current?.name == "a.jpg" && self.model.turns == -1 }
        press(Self.right)
        finishSaving()
        XCTAssertEqual(corners("a.jpg"), "RGYB")
    }
}

final class FileActionTests: ViewerTestCase {
    override func setUp() async throws {
        try await super.setUp()
        ["a.jpg", "b.jpg", "c.jpg"].forEach { fixtures.write(Fixtures.corners(width: 300, height: 200), $0) }
    }

    private func exists(_ name: String) -> Bool { FileManager.default.fileExists(atPath: fixtures.url(name).path) }

    // MARK: Delete. Every test puts its files back, so nothing stays in the developer's Trash.

    func testDeleteAsksThenShowsTheNextPictureAndUndoPutsItBack() {
        open(fixtures.url("b.jpg"))
        press(Self.delete)
        XCTAssertTrue(exists("b.jpg"))
        answer("Cancel")
        XCTAssertTrue(exists("b.jpg"))
        press(Self.delete)
        answer("Move to Trash")
        settle()
        XCTAssertFalse(exists("b.jpg"))
        XCTAssertEqual(status, "c.jpg | 2 of 2")
        XCTAssertEqual(model.undoManager.undoActionName, "Move to Trash")
        model.undoManager.undo()
        settle()
        XCTAssertTrue(exists("b.jpg"))
        XCTAssertEqual(status, "b.jpg | 2 of 3")
        model.undoManager.redo()
        settle()
        XCTAssertFalse(exists("b.jpg"))
        XCTAssertEqual(status, "c.jpg | 2 of 2")
        model.undoManager.undo()
        settle()
        XCTAssertTrue(exists("b.jpg"))
    }

    func testDeletingWithoutAskingUntilNothingIsLeft() {
        set(false, Preferences.Key.confirmsDelete)
        open(fixtures.url("c.jpg"))
        press(Self.delete)
        settle()
        XCTAssertEqual(status, "a.jpg | 1 of 2", "after the last one comes the first")
        press(Self.delete)
        settle()
        press(Self.delete)
        settle()
        XCTAssertNil(model.current)
        XCTAssertNil(canvas.image)
        XCTAssertEqual(viewer.window?.title, "Pixstep")
        (0..<3).forEach { _ in
            model.undoManager.undo()
            settle()
        }
        XCTAssertTrue(exists("a.jpg") && exists("b.jpg") && exists("c.jpg"))
        XCTAssertEqual(model.playlist.count, 3)
        XCTAssertEqual(viewer.window?.title, "c.jpg", "the first one deleted is the last one back")
    }

    func testUndoNeverOverwritesAFileThatTookTheName() throws {
        set(false, Preferences.Key.confirmsDelete)
        open(fixtures.url("a.jpg"))
        press(Self.delete)
        settle()
        fixtures.data("a.jpg", Data("new".utf8))
        model.undoManager.undo()
        settle()
        XCTAssertEqual(viewer.window?.title, "a 2.jpg")
        guard case .notice = model.banner else { return XCTFail("the user should be told") }
        XCTAssertEqual(try Data(contentsOf: fixtures.url("a.jpg")), Data("new".utf8))
        XCTAssertEqual(corners("a 2.jpg"), "RGYB")
    }

    // MARK: Copy

    func testCopyOffersTheFileAndThePicture() throws {
        set("viewOnly", Preferences.Key.rotation)
        open(fixtures.url("a.jpg"))
        viewer.rotateRight(nil)
        viewer.copy(nil)
        let urls = pasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
        XCTAssertEqual(urls?.first?.resolvingSymlinksInPath().path, fixtures.url("a.jpg").resolvingSymlinksInPath().path)
        let picture = try XCTUnwrap(pasteboard.data(forType: .tiff).flatMap(NSBitmapImageRep.init)?.cgImage)
        XCTAssertEqual(Fixtures.cornerLetters(picture), "BRGY", "as it looks on screen")
        viewer.copyPath(nil)
        XCTAssertEqual(pasteboard.string(forType: .string), model.current?.url.path)
    }

    // MARK: Save as

    func testSaveAsIncludesARotationThatIsOnlyOnScreen() throws {
        set("viewOnly", Preferences.Key.rotation)
        open(fixtures.url("a.jpg"))
        viewer.rotateRight(nil)
        viewer.save(model.current!, as: fixtures.url("copy.jpg"), turns: model.turns)
        XCTAssertEqual(corners("copy.jpg"), "BRGY")
        XCTAssertEqual(corners("a.jpg"), "RGYB")
        // The same file under another spelling: must save in place, not delete it.
        viewer.save(model.current!, as: fixtures.url("A.JPG"), turns: model.turns)
        finishSaving()
        XCTAssertEqual(corners("a.jpg"), "BRGY")
        waitUntil("the saved picture is shown") { self.model.turns == 0 }
    }

    // MARK: Permission

    /// macOS lets the app read the file but not list its folder. Also what "Don't Allow" looks like.
    func testAFolderThatCannotBeReadStillShowsThePicture() throws {
        try FileManager.default.setAttributes([.posixPermissions: 0o300], ofItemAtPath: fixtures.folder.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: fixtures.folder.path) }
        open(fixtures.url("b.jpg"))
        XCTAssertNotNil(model.image)
        XCTAssertEqual(model.banner, .folderDenied(fixtures.folder))
        press(Self.right)
        XCTAssertEqual(viewer.window?.title, "b.jpg")
        // Access arrives later.
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: fixtures.folder.path)
        model.index()
        settle()
        XCTAssertNil(model.banner)
        XCTAssertEqual(status, "b.jpg | 2 of 3")
    }

    /// The UI tests press its button. macOS does not let the app itself do that.
    func testAllowAccessOpensThePanelAtTheFolder() throws {
        try FileManager.default.setAttributes([.posixPermissions: 0o300], ofItemAtPath: fixtures.folder.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: fixtures.folder.path) }
        open(fixtures.url("b.jpg"))
        viewer.perform(ChromeState.Command.allowFolder(fixtures.folder))
        waitUntil("the panel opens") { self.viewer.window?.attachedSheet?.isVisible == true }
        let panel = try XCTUnwrap(viewer.window?.attachedSheet as? NSOpenPanel)
        XCTAssertEqual(panel.prompt, "Allow")
        XCTAssertTrue(panel.canChooseDirectories && !panel.canChooseFiles)
        XCTAssertEqual(panel.directoryURL?.resolvingSymlinksInPath().path, fixtures.folder.resolvingSymlinksInPath().path)
        panel.cancel(nil)
        waitUntil("the panel closes") { self.viewer.window?.attachedSheet == nil }
        XCTAssertEqual(model.banner, .folderDenied(fixtures.folder), "still offered")
    }

    // MARK: Menus, settings, info

    func testTheInfoPanelOpensBesideTheWindowAndOnTheScreen() {
        let (size, screen) = (NSSize(width: 300, height: 460), NSRect(x: 0, y: 80, width: 1700, height: 1000))
        XCTAssertEqual(InfoPanel.place(for: size, beside: NSRect(x: 100, y: 300, width: 900, height: 700), on: screen), NSPoint(x: 1012, y: 540))
        XCTAssertEqual(InfoPanel.place(for: size, beside: screen, on: screen), NSPoint(x: 1388, y: 620), "over a window that fills the screen")
        XCTAssertEqual(InfoPanel.place(for: size, beside: NSRect(x: 100, y: 90, width: 400, height: 300), on: screen).y, 80, "not below the screen")
    }

    func testMenusFollowTheState() throws {
        open(fixtures.url("a.jpg"))
        func isEnabled(_ action: Selector) -> Bool { viewer.validateMenuItem(NSMenuItem(title: "", action: action, keyEquivalent: "")) }
        XCTAssertTrue(isEnabled(#selector(ViewerWindowController.goToNext(_:))))
        XCTAssertFalse(isEnabled(#selector(ViewerWindowController.zoomOut(_:))), "already fits")
        XCTAssertTrue(isEnabled(#selector(ViewerWindowController.exportPicture(_:))))
        ["a.jpg", "b.jpg", "c.jpg"].forEach { try? FileManager.default.removeItem(at: fixtures.url($0)) }
        waitUntil("nothing is left") { self.model.current == nil }
        for action in [
            #selector(ViewerWindowController.goToNext(_:)), #selector(ViewerWindowController.rotateRight(_:)),
            #selector(ViewerWindowController.deletePicture(_:)),
            #selector(ViewerWindowController.startSlideshow(_:)), #selector(ViewerWindowController.printPicture(_:)),
        ] { XCTAssertFalse(isEnabled(action), "\(action)") }
    }

    /// A command nobody answers would be a dead menu item.
    func testEveryMenuCommandHasAnOwner() {
        open(fixtures.url("a.jpg"))
        let responders: [AnyObject] = [viewer, viewer.window!, NSApp, app, NSDocumentController.shared]
        func check(_ menu: NSMenu) {
            for item in menu.items {
                if let submenu = item.submenu, submenu !== NSApp.servicesMenu { check(submenu) }
                // The undo commands are answered by the window through its undo manager.
                guard let action = item.action, item.submenu == nil, !["undo:", "redo:"].contains(NSStringFromSelector(action)) else { continue }
                XCTAssertTrue(responders.contains { $0.responds(to: action) } || item.target?.responds(to: action) == true, "\(item.title): \(action)")
            }
        }
        check(NSApp.mainMenu!)
        check(MainMenu.contextMenu())
    }

    func testShortcutsAreUnique() {
        var seen: [String: String] = [:]
        func check(_ menu: NSMenu) {
            for item in menu.items {
                if let submenu = item.submenu { check(submenu) }
                guard !item.keyEquivalent.isEmpty else { continue }
                let shortcut = "\(item.keyEquivalentModifierMask.rawValue) \(item.keyEquivalent)"
                XCTAssertNil(seen[shortcut], "\(item.title) and \(seen[shortcut] ?? "")")
                seen[shortcut] = item.title
            }
        }
        check(NSApp.mainMenu!)
        XCTAssertGreaterThan(seen.count, 20)
    }

    /// ⌘+ must also work without Shift, where + shares a key with =. The menu does not answer that.
    func testCommandPlusWithoutShift() {
        fixtures.write(Fixtures.scene(width: 4000, height: 3000), "big.jpg")
        open(fixtures.url("big.jpg"))
        let event = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: viewer.window!.windowNumber, context: nil, characters: "=",
            charactersIgnoringModifiers: "=", isARepeat: false, keyCode: 24)!
        XCTAssertTrue(viewer.window!.performKeyEquivalent(with: event))
        XCTAssertFalse(model.viewport.isFit)
    }

    func testDroppingFilesAndFoldersOnTheWindow() throws {
        open(fixtures.url("a.jpg"))
        let folder = fixtures.url("More")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: fixtures.url("a.jpg"), to: folder.appendingPathComponent("inside.jpg"))
        XCTAssertTrue(canvas.performDragOperation(Drop([folder])))
        settle()
        XCTAssertEqual(status, "inside.jpg | 1 of 1")
        XCTAssertTrue(canvas.performDragOperation(Drop([fixtures.url("c.jpg"), fixtures.url("b.jpg")])))
        settle()
        XCTAssertEqual(status, "b.jpg | 1 of 2")
        XCTAssertTrue(canvas.performDragOperation(Drop([fixtures.url("b.jpg")])))
        settle()
        XCTAssertEqual(status, "b.jpg | 2 of 3", "a single file brings its folder")
        XCTAssertEqual(app.viewers.count, 1, "in the window it was dropped on")
        XCTAssertFalse(canvas.performDragOperation(Drop([])))
    }

    func testKeepOnTopAndBackground() {
        open(fixtures.url("a.jpg"))
        viewer.toggleKeepOnTop(nil)
        XCTAssertEqual(viewer.window?.level, .floating)
        viewer.toggleKeepOnTop(nil)
        XCTAssertEqual(viewer.window?.level, .normal)
        set("white", Preferences.Key.background)
        model.settingsChanged()
        XCTAssertEqual(canvas.layer?.backgroundColor, NSColor.white.cgColor)
    }

    func testWindowSizeIsRemembered() {
        open(fixtures.url("a.jpg"), size: NSSize(width: 777, height: 555))
        viewer.close()
        app.application(NSApp, open: [fixtures.url("b.jpg")])
        XCTAssertEqual(app.viewers.last?.window?.frame.size, NSSize(width: 777, height: 555))
    }
}

/// Files being dragged from Finder.
private final class Drop: NSObject, NSDraggingInfo {
    let draggingPasteboard = NSPasteboard(name: NSPasteboard.Name("PixstepTests.drop"))
    let draggingDestinationWindow: NSWindow? = nil
    let draggingSourceOperationMask: NSDragOperation = .every
    let draggingLocation = NSPoint.zero
    let draggedImageLocation = NSPoint.zero
    let draggedImage: NSImage? = nil
    let draggingSource: Any? = nil
    let draggingSequenceNumber = 1
    var draggingFormation = NSDraggingFormation.default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1
    let springLoadingHighlight = NSSpringLoadingHighlight.none

    init(_ files: [URL]) {
        draggingPasteboard.clearContents()
        draggingPasteboard.writeObjects(files as [NSURL])
    }

    func slideDraggedImage(to screenPoint: NSPoint) {}
    func enumerateDraggingItems(
        options: NSDraggingItemEnumerationOptions, for view: NSView?, classes: [AnyClass], searchOptions: [NSPasteboard.ReadingOptionKey: Any],
        using block: @escaping (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void
    ) {}
    func resetSpringLoading() {}
}
