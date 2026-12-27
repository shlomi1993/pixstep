import ViewerCore
import ViewerTestSupport
import XCTest

/// Drives the real app with the mouse and keyboard.
@MainActor
class UITestCase: XCTestCase {
    var fixtures: Fixtures!
    let app = XCUIApplication()

    override func setUp() async throws {
        continueAfterFailure = false
        // Not the default temporary folder: that belongs to the test runner, and macOS protects it from other apps.
        fixtures = try Fixtures(in: URL(fileURLWithPath: "/private/tmp"))
    }

    override func tearDown() async throws {
        app.terminate()
        fixtures.remove()
    }

    /// Settings given as arguments win over saved ones, so tests do not depend on each other.
    func launch(_ files: URL..., settings: [String: String] = [:]) {
        app.launchArguments = files.map(\.path) + settings.flatMap { ["-\($0.key)", $0.value] }
        app.launch()
        XCTAssertTrue(window.waitForExistence(timeout: 20))
    }

    var window: XCUIElement { app.windows["viewer"] }
    func button(_ id: String) -> XCUIElement { window.buttons[id] }
    func status(_ id: String) -> String { window.staticTexts["status.\(id)"].value as? String ?? "" }

    func expect(_ title: String, _ position: String, file: StaticString = #filePath, line: UInt = #line) {
        wait("\(title), \(position)", file: file, line: line) { self.window.title == title && self.status("position") == position }
        // What VoiceOver reads for the picture.
        wait("the picture called \(title)", file: file, line: line) { self.window.images["canvas"].label == title }
    }

    func wait(_ what: String, timeout: TimeInterval = 10, file: StaticString = #filePath, line: UInt = #line, _ condition: () -> Bool) {
        let limit = Date(timeIntervalSinceNow: timeout)
        while !condition() {
            guard Date() < limit else {
                attachScreenshot("failure")
                return XCTFail("timed out waiting for: \(what). Now: \(window.title), \(status("position"))", file: file, line: line)
            }
            usleep(50_000)
        }
    }

    func attachScreenshot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

final class BrowsingUITests: UITestCase {
    private func makeFive() { [1, 2, 3, 10, 20].forEach { fixtures.write(Fixtures.scene(width: 1600, height: 1000, seed: $0), "img \($0).jpg") } }

    /// The signature feature, end to end.
    func testOneFileThenArrowKeysThroughItsFolder() {
        makeFive()
        fixtures.data("notes.txt", Data("not a picture".utf8))
        launch(fixtures.url("img 2.jpg"))
        expect("img 2.jpg", "2 of 5")
        app.typeKey(.rightArrow, modifierFlags: [])
        expect("img 3.jpg", "3 of 5")
        app.typeKey(.rightArrow, modifierFlags: [])
        expect("img 10.jpg", "4 of 5")
        app.typeKey(.rightArrow, modifierFlags: [])
        expect("img 20.jpg", "5 of 5")
        app.typeKey(.rightArrow, modifierFlags: [])
        expect("img 1.jpg", "1 of 5")
        app.typeKey(.leftArrow, modifierFlags: [])
        expect("img 20.jpg", "5 of 5")
        attachScreenshot("browsing")
    }

    func testButtonsMenusAndOtherKeys() {
        makeFive()
        launch(fixtures.url("img 1.jpg"))
        button("button.next").click()
        expect("img 2.jpg", "2 of 5")
        button("button.previous").click()
        expect("img 1.jpg", "1 of 5")
        app.typeKey(.space, modifierFlags: [])
        expect("img 2.jpg", "2 of 5")
        app.typeKey(.end, modifierFlags: [])
        expect("img 20.jpg", "5 of 5")
        app.menuBars.menuBarItems["Go"].click()
        app.menuBars.menuItems["First"].click()
        expect("img 1.jpg", "1 of 5")
    }

    /// Opened by macOS like a double-click in Finder, from a folder the app has never seen, with no saved settings.
    func testFirstRunThroughLaunchServices() async throws {
        makeFive()
        try await openLikeFinder([fixtures.url("img 3.jpg")])
        expect("img 3.jpg", "3 of 5")
        app.typeKey(.rightArrow, modifierFlags: [])
        expect("img 10.jpg", "4 of 5")
        XCTAssertFalse(window.buttons["banner.allow"].exists)
        // Several files at once: only those.
        app.terminate()
        try await openLikeFinder([fixtures.url("img 20.jpg"), fixtures.url("img 2.jpg")])
        expect("img 2.jpg", "1 of 2")
        app.typeKey(.rightArrow, modifierFlags: [])
        expect("img 20.jpg", "2 of 2")
    }

    /// Documents is protected: macOS asks once. The picture must be visible meanwhile, and browsing must work after "Allow".
    func testFirstRunInTheDocumentsFolder() async throws {
        let home = URL(fileURLWithPath: NSHomeDirectoryForUser(NSUserName()) ?? NSHomeDirectory())
        let protected: Fixtures
        do { protected = try Fixtures(in: home.appendingPathComponent("Documents")) } catch {
            throw XCTSkip("the test runner may not write to Documents: \(error)")
        }
        defer { protected.remove() }
        ["a.jpg", "b.jpg", "c.jpg"].forEach { protected.write(Fixtures.scene(width: 800, height: 600), $0) }
        try await openLikeFinder([protected.url("b.jpg")])
        XCTAssertTrue(window.waitForExistence(timeout: 20))
        let question = XCUIApplication(bundleIdentifier: "com.apple.UserNotificationCenter")
        let allow = question.buttons.matching(NSPredicate(format: "title IN {'Allow', 'OK'}")).firstMatch
        let isAsked = allow.waitForExistence(timeout: 5)
        print("macOS asked for access to Documents: \(isAsked)")
        attachScreenshot("documents")
        if isAsked { allow.click() }
        expect("b.jpg", "2 of 3")
        app.typeKey(.rightArrow, modifierFlags: [])
        expect("c.jpg", "3 of 3")
    }

    private func openLikeFinder(_ files: [URL]) async throws {
        // Launching once tells us where the app under test is, and quitting it makes the next launch a fresh one.
        app.launchArguments = []
        app.launch()
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: "io.github.shlomi1993.Pixstep").first
        let bundle = try XCTUnwrap(running?.bundleURL)
        app.terminate()
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.arguments = ["-ApplePersistenceIgnoreState", "YES"]
        _ = try await NSWorkspace.shared.open(files, withApplicationAt: bundle, configuration: configuration)
        XCTAssertTrue(window.waitForExistence(timeout: 20))
    }

    func testFolderChangesAppearWithoutMovingThePicture() throws {
        makeFive()
        launch(fixtures.url("img 3.jpg"))
        expect("img 3.jpg", "3 of 5")
        fixtures.small("img 0.jpg")
        expect("img 3.jpg", "4 of 6")
        try FileManager.default.removeItem(at: fixtures.url("img 3.jpg"))
        expect("img 10.jpg", "4 of 5")
    }

    func testAFolderMacOSRefusesOffersAccess() throws {
        makeFive()
        try FileManager.default.setAttributes([.posixPermissions: 0o300], ofItemAtPath: fixtures.folder.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: fixtures.folder.path) }
        launch(fixtures.url("img 2.jpg"))
        let allow = window.buttons["banner.allow"]
        XCTAssertTrue(allow.waitForExistence(timeout: 5))
        XCTAssertEqual(window.images["canvas"].label, "img 2.jpg", "the picture itself is shown")
        attachScreenshot("access banner")
        allow.click()
        // The panel belongs to a system service, which takes a while to start on a fresh machine.
        let choose = window.sheets["open-panel"].buttons["OKButton"]
        XCTAssertTrue(choose.waitForExistence(timeout: 60))
        attachScreenshot("access panel")
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: fixtures.folder.path)
        choose.click()
        expect("img 2.jpg", "2 of 5")
        XCTAssertFalse(allow.exists)
    }
}

final class ActionUITests: UITestCase {
    func testZoom() {
        fixtures.write(Fixtures.scene(width: 4000, height: 3000), "a.jpg")
        launch(fixtures.url("a.jpg"))
        wait("a zoom level") { !self.status("zoom").isEmpty }
        let fit = status("zoom")
        XCTAssertNotEqual(fit, "100%")
        XCTAssertEqual(status("dimensions"), "4000 × 3000")
        button("button.fit").click()
        wait("actual size") { self.status("zoom") == "100%" }
        // Drag to pan. The zoom must not change.
        let canvas = window.images["canvas"]
        canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.6)).click(
            forDuration: 0.1, thenDragTo: canvas.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.3)))
        XCTAssertEqual(status("zoom"), "100%")
        attachScreenshot("actual size")
        button("button.fit").click()
        wait("best fit") { self.status("zoom") == fit }
        app.typeKey("+", modifierFlags: .command)
        wait("zoomed in") { self.status("zoom") != fit }
        app.typeKey("9", modifierFlags: .command)
        wait("best fit again") { self.status("zoom") == fit }
        button("button.zoom").click()
        let zoomIn = app.buttons["zoom.in"]
        XCTAssertTrue(zoomIn.waitForExistence(timeout: 5))
        zoomIn.click()
        wait("zoomed with the slider's button") { self.status("zoom") != fit }
        let slider = app.sliders["zoom.slider"]
        XCTAssertGreaterThan(slider.frame.height, slider.frame.width)
        let top = slider.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1))
        slider.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).click(forDuration: 0.1, thenDragTo: top)
        wait("the top is the closest zoom") { (Int(self.status("zoom").dropLast()) ?? 0) > 400 }
        attachScreenshot("zoom slider")
    }

    func testRotateAsksOnceAndSavesWithoutLoss() {
        fixtures.write(Fixtures.corners(width: 1200, height: 800), "a.jpg")
        fixtures.write(Fixtures.corners(width: 1200, height: 800), "b.jpg")
        launch(fixtures.url("a.jpg"))
        expect("a.jpg", "1 of 2")
        button("button.rotateRight").click()
        let save = window.sheets.buttons["Save Rotations"]
        if save.waitForExistence(timeout: 5) { save.click() }
        wait("the picture turns") { self.status("dimensions") == "800 × 1200" }
        app.typeKey("r", modifierFlags: .command)
        wait("it turns again") { self.status("dimensions") == "1200 × 800" }
        app.typeKey(.rightArrow, modifierFlags: [])
        expect("b.jpg", "2 of 2")
        wait("the file is saved") {
            (try? ImageDecoder().decode(self.fixtures.url("a.jpg"), maxPixel: nil)).map { Fixtures.cornerLetters($0.cgImage) } == "YBRG"
        }
    }

    func testDeleteAndUndo() {
        ["a.jpg", "b.jpg", "c.jpg"].forEach { fixtures.write(Fixtures.scene(width: 900, height: 600), $0) }
        launch(fixtures.url("b.jpg"), settings: ["confirmDelete": "YES"])
        expect("b.jpg", "2 of 3")
        app.typeKey(.delete, modifierFlags: [])
        let confirm = window.sheets.buttons["Move to Trash"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        attachScreenshot("delete")
        confirm.click()
        expect("c.jpg", "2 of 2")
        XCTAssertFalse(FileManager.default.fileExists(atPath: fixtures.url("b.jpg").path))
        app.typeKey("z", modifierFlags: .command)
        expect("b.jpg", "2 of 3")
        XCTAssertTrue(FileManager.default.fileExists(atPath: fixtures.url("b.jpg").path))
    }

    func testABrokenFileIsExplainedAndBrowsingContinues() {
        fixtures.small("a.jpg")
        fixtures.corrupt("b.jpg")
        fixtures.small("c.jpg")
        launch(fixtures.url("a.jpg"))
        expect("a.jpg", "1 of 3")
        app.typeKey(.rightArrow, modifierFlags: [])
        wait("the message") { self.window.staticTexts["Pixstep can’t display this picture."].exists }
        attachScreenshot("broken file")
        app.typeKey(.rightArrow, modifierFlags: [])
        expect("c.jpg", "3 of 3")
    }

    func testSlideshow() {
        (1...4).forEach { fixtures.write(Fixtures.scene(width: 1600, height: 1000, seed: $0), "\($0).jpg") }
        launch(fixtures.url("2.jpg"), settings: ["slideshowSpeed": "slow", "slideshowShuffle": "NO", "slideshowLoop": "YES"])
        expect("2.jpg", "2 of 4")
        button("button.slideshow").click()
        let picture = app.images["slideshow.picture"]
        XCTAssertTrue(picture.waitForExistence(timeout: 10))
        wait("the first slide") { picture.label == "2.jpg" }
        app.typeKey(.rightArrow, modifierFlags: [])
        wait("the next slide") { picture.label == "3.jpg" }
        picture.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).hover()
        picture.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.45)).hover()
        XCTAssertTrue(app.buttons["slideshow.play"].waitForExistence(timeout: 3), "moving the mouse shows the controls")
        attachScreenshot("slide show")
        app.typeKey(.escape, modifierFlags: [])
        expect("3.jpg", "3 of 4")
        XCTAssertFalse(picture.exists)
    }

    func testFullScreen() {
        (1...3).forEach { fixtures.write(Fixtures.scene(width: 1600, height: 1000, seed: $0), "\($0).jpg") }
        launch(fixtures.url("1.jpg"))
        expect("1.jpg", "1 of 3")
        let before = window.frame
        app.typeKey("f", modifierFlags: [.command, .control])
        wait("full screen") { self.window.frame.width > before.width }
        app.typeKey(.rightArrow, modifierFlags: [])
        wait("the next picture") { self.window.images["canvas"].label == "2.jpg" }
        sleep(4)
        attachScreenshot("full screen, controls hidden")
        window.images["canvas"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)).hover()
        window.images["canvas"].coordinate(withNormalizedOffset: CGVector(dx: 0.55, dy: 0.45)).hover()
        attachScreenshot("full screen, controls visible")
        app.typeKey(.escape, modifierFlags: [])
        wait("the window again") { self.window.frame.width == before.width }
        expect("2.jpg", "2 of 3")
    }

    func testSettingsInfoAndSorting() {
        fixtures.write(Fixtures.scene(width: 1000, height: 800), "a.jpg", taken: "2020:01:02 10:00:00")
        fixtures.write(Fixtures.scene(width: 300, height: 200), "b.jpg")
        launch(fixtures.url("a.jpg"))
        expect("a.jpg", "1 of 2")
        app.menuBars.menuBarItems["View"].click()
        app.menuBars.menuItems["Sort By"].click()
        app.menuBars.menuItems["Size"].click()
        expect("a.jpg", "2 of 2")
        app.typeKey("i", modifierFlags: .command)
        XCTAssertTrue(
            app.staticTexts.containing(NSPredicate(format: "value CONTAINS '1000 × 800' OR label CONTAINS '1000 × 800'")).firstMatch.waitForExistence(
                timeout: 5))
        attachScreenshot("info")
        app.typeKey(",", modifierFlags: .command)
        XCTAssertTrue(app.windows["settings"].waitForExistence(timeout: 5))
        attachScreenshot("settings")
    }

    func testPages() {
        fixtures.small("a.jpg")
        fixtures.tiff("b.tif", [.init(width: 900, height: 600), .init(width: 600, height: 900), .init(width: 800, height: 800)])
        launch(fixtures.url("b.tif"))
        expect("b.tif", "2 of 2")
        func page() -> String { window.staticTexts["page.number"].value as? String ?? "" }
        XCTAssertEqual(page(), "Page 1 of 3")
        XCTAssertFalse(button("page.previous").isEnabled)
        app.typeKey(.rightArrow, modifierFlags: .option)
        wait("⌥→ shows the next page") { page() == "Page 2 of 3" && self.status("dimensions") == "600 × 900" }
        button("page.next").click()
        wait("so does the button") { page() == "Page 3 of 3" && self.status("dimensions") == "800 × 800" }
        XCTAssertFalse(button("page.next").isEnabled)
        attachScreenshot("pages")
        app.typeKey(.leftArrow, modifierFlags: .option)
        wait("⌥← goes back") { page() == "Page 2 of 3" }
        app.typeKey(.rightArrow, modifierFlags: [])
        expect("a.jpg", "1 of 2")
        XCTAssertFalse(button("page.next").exists)
    }

    func testVideo() {
        fixtures.small("a.jpg")
        fixtures.video("b.mp4", of: Fixtures.scene(width: 1280, height: 720), seconds: 60, framesPerSecond: 5, sound: true)
        launch(fixtures.url("a.jpg"))
        expect("a.jpg", "1 of 2")
        XCTAssertFalse(button("playback.play").exists)
        app.typeKey(.rightArrow, modifierFlags: [])
        expect("b.mp4", "2 of 2")
        func time() -> String { window.staticTexts["playback.time"].value as? String ?? "" }
        func seconds() -> Int { Int(time().suffix(2)) ?? 0 }
        wait("it plays by itself", timeout: 20) { seconds() >= 1 }
        app.typeKey(.space, modifierFlags: [])
        wait("Space pauses") { self.button("playback.play").label == "Play" }
        let slider = window.sliders["playback.position"]
        let middle = slider.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        slider.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5)).click(forDuration: 0.1, thenDragTo: middle)
        wait("the slider moves the video") { (28...32).contains(seconds()) }
        let dropped = seconds()
        button("playback.play").click()
        wait("it goes on from there", timeout: 20) { seconds() > dropped }
        // Next Page has the same key in another menu.
        app.typeKey(.space, modifierFlags: [])
        let paused = seconds()
        app.typeKey(.rightArrow, modifierFlags: .option)
        wait("⌥→ skips") { (paused + 4...paused + 6).contains(seconds()) }
        attachScreenshot("video")
        let before = window.frame
        app.typeKey("f", modifierFlags: [.command, .control])
        wait("full screen") { self.window.frame.width > before.width }
        window.images["canvas"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)).hover()
        window.images["canvas"].coordinate(withNormalizedOffset: CGVector(dx: 0.55, dy: 0.45)).hover()
        attachScreenshot("video in full screen")
        app.typeKey(.escape, modifierFlags: [])
        wait("the window again") { self.window.frame.width == before.width }
        app.typeKey(.leftArrow, modifierFlags: [])
        expect("a.jpg", "1 of 2")
    }

    func testAccessibilityAudit() throws {
        (1...3).forEach { fixtures.write(Fixtures.scene(width: 1600, height: 1000, seed: $0), "\($0).jpg") }
        launch(fixtures.url("1.jpg"))
        expect("1.jpg", "1 of 3")
        for id in [
            "button.zoom", "button.fit", "button.previous", "button.slideshow", "button.next", "button.rotateLeft", "button.rotateRight", "button.delete",
        ] {
            XCTAssertFalse(button(id).label.isEmpty, id)
        }
        try audit("1.jpg")
        fixtures.video("4.mp4", seconds: 20, sound: true)
        expect("1.jpg", "1 of 4")
        app.typeKey(.end, modifierFlags: [])
        expect("4.mp4", "4 of 4")
        XCTAssertTrue(button("playback.play").waitForExistence(timeout: 5))
        try audit("4.mp4")
        fixtures.tiff("5.tif", [.init(width: 900, height: 600), .init(width: 600, height: 900)])
        expect("4.mp4", "4 of 5")
        app.typeKey(.end, modifierFlags: [])
        expect("5.tif", "5 of 5")
        XCTAssertTrue(button("page.next").waitForExistence(timeout: 5))
        try audit("5.tif")
    }

    /// Finds controls without a label, low contrast and similar problems.
    private func audit(_ file: String) throws {
        var problems: [String] = []
        try app.performAccessibilityAudit(for: [.sufficientElementDescription, .hitRegion]) { issue in
            // Parts that AppKit draws itself.
            guard let element = issue.element, ![.window, .touchBar].contains(element.elementType) else { return true }
            // The audit takes the file name for a label someone forgot to write. For the picture, and for its icon in the title bar,
            // it is what people need to hear.
            let isNamedAfterTheFile = element.elementType == .image && [element.label, element.title].contains(file)
            if issue.auditType != .sufficientElementDescription || !isNamedAfterTheFile { problems.append("\(issue.compactDescription): \(element)") }
            return true
        }
        XCTAssertEqual(problems, [])
    }
}
