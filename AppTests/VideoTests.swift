import AVFoundation
import AppKit
import ViewerCore
import ViewerTestSupport
import XCTest

@testable import Pixstep

@MainActor
private func find<T: NSView>(_ type: T.Type, _ id: String, in view: NSView?) -> T? {
    guard let view else { return nil }
    if let found = view as? T, found.accessibilityIdentifier() == id { return found }
    return view.subviews.lazy.compactMap { find(type, id, in: $0) }.first
}

class VideoTestCase: ViewerTestCase {
    var playback: Playback { model.playback }

    /// Opens a video without playing it, so that nothing moves unless the test says so.
    func openPaused(_ name: String) {
        set(false, Preferences.Key.playsVideos)
        open(fixtures.url(name))
        waitForPlayer()
    }

    func waitForPlayer() { waitUntil("the player is ready") { self.playback.player?.currentItem?.status == .readyToPlay } }

    func wait(_ seconds: TimeInterval) { RunLoop.main.run(until: Date(timeIntervalSinceNow: seconds)) }

    /// Where the player really is, not what the bar says.
    var position: TimeInterval { playback.player?.currentTime().seconds ?? -1 }
}

final class VideoTests: VideoTestCase {
    // MARK: Browsing

    func testArrowsStepThroughPicturesAndVideosTogether() {
        fixtures.small("1.jpg")
        fixtures.video("2.mp4", seconds: 5)
        fixtures.small("3.jpg")
        fixtures.video("10.mov", seconds: 5)
        open(fixtures.url("1.jpg"))
        XCTAssertEqual(status, "1.jpg | 1 of 4")
        XCTAssertFalse(model.showsPlayback)
        let height = canvas.frame.height
        press(Self.right)
        settle()
        XCTAssertEqual(status, "2.mp4 | 2 of 4")
        XCTAssertTrue(model.showsPlayback)
        XCTAssertLessThan(canvas.frame.height, height, "the playback bar takes its place")
        XCTAssertEqual(model.dimensionsText, "320 × 180")
        waitUntil("it plays by itself") { self.position > 0.1 }
        XCTAssertNotNil(canvas.videoLayer?.superlayer)
        press(Self.right)
        settle()
        XCTAssertEqual(status, "3.jpg | 3 of 4")
        XCTAssertNil(playback.player, "it stops when moving on")
        XCTAssertNil(canvas.videoLayer)
        XCTAssertFalse(model.showsPlayback)
        XCTAssertEqual(canvas.frame.height, height)
        press(Self.right)
        settle()
        XCTAssertEqual(status, "10.mov | 4 of 4")
        press(Self.left)
        press(Self.left)
        settle()
        XCTAssertEqual(status, "2.mp4 | 2 of 4")
    }

    /// Only the video the user stops at gets a player.
    func testHoldingTheArrowKeyDoesNotStartEveryVideo() throws {
        let first = fixtures.video("video 1.mp4", seconds: 5)
        for index in 2...30 { try FileManager.default.copyItem(at: first, to: fixtures.url("video \(index).mp4")) }
        open(first)
        waitForPlayer()
        var players = 0
        for _ in 1..<30 {
            press(Self.right, isRepeat: true)
            wait(0.033)
            if playback.player != nil { players += 1 }
        }
        XCTAssertLessThan(players, 10, "a slow machine may stop at a few")
        settle()
        XCTAssertEqual(status, "video 30.mp4 | 30 of 30")
        waitUntil("the last one plays") { self.position > 0.1 }
    }

    func testPlayersAreFreedWhenMovingOn() throws {
        let first = fixtures.video("1.mp4", seconds: 5)
        for index in 2...6 { try FileManager.default.copyItem(at: first, to: fixtures.url("\(index).mp4")) }
        open(first)
        weak var player: AVPlayer?
        for _ in 1..<6 {
            autoreleasepool {
                waitForPlayer()
                player = playback.player
                XCTAssertNotNil(player)
                press(Self.right)
                settle()
            }
            waitUntil("the old player is gone") { player == nil }
        }
    }

    func testAVideoThatCannotBePlayedSaysSo() {
        fixtures.small("a.jpg")
        fixtures.corrupt("b.mp4")
        fixtures.data("c.mkv", Data([0x1A, 0x45, 0xDF, 0xA3]))
        open(fixtures.url("b.mp4"))
        guard case .failed(.unreadable) = model.phase else { return XCTFail("\(model.phase)") }
        XCTAssertEqual(status, "b.mp4 | 2 of 2", "a video macOS cannot play is not in the list")
        XCTAssertFalse(model.showsPlayback)
        press(Self.space)
        settle()
        XCTAssertEqual(status, "a.jpg | 1 of 2", "Space moves on")
        viewer.close()
        open(fixtures.url("c.mkv"))
        guard case .failed(.unreadable) = model.phase else { return XCTFail("\(model.phase)") }
        XCTAssertTrue(model.current!.isVideo, "opened by name, it is explained")
    }

    func testAnInterruptedDownloadPlaysAsFarAsItGoes() {
        fixtures.interruptedVideo("a.mp4")
        open(fixtures.url("a.mp4"))
        XCTAssertTrue(model.isVideo, "the first frame is there")
        waitUntil("it plays") { self.position > 0.1 }
        waitUntil("it says that the rest is missing") { self.model.banner != nil }
        XCTAssertFalse(playback.isPlaying)
        XCTAssertLessThan(playback.time, 3)
        XCTAssertTrue(model.isVideo, "the last frame stays")
    }

    // MARK: Playing

    func testSpacePlaysAndPauses() {
        fixtures.video("a.mp4", seconds: 5)
        fixtures.small("b.jpg")
        openPaused("a.mp4")
        XCTAssertFalse(playback.isPlaying, "the setting is off")
        XCTAssertEqual(position, 0)
        press(Self.space)
        XCTAssertTrue(playback.isPlaying)
        press(Self.space, isRepeat: true)
        XCTAssertTrue(playback.isPlaying, "holding it does not flicker")
        waitUntil("it plays") { self.position > 0.2 && self.playback.time > 0.2 }
        press(Self.space)
        let stopped = position
        wait(0.2)
        XCTAssertEqual(position, stopped, accuracy: 0.05)
        XCTAssertEqual(status, "a.mp4 | 1 of 2")
        press(Self.space, "", .shift)
        settle()
        XCTAssertEqual(status, "b.jpg | 2 of 2")
        press(Self.space)
        settle()
        XCTAssertEqual(status, "a.mp4 | 1 of 2", "on a picture, Space still means next")
    }

    func testPausingBeforeThePlayerExists() {
        fixtures.video("a.mp4", seconds: 5)
        open(fixtures.url("a.mp4"))
        XCTAssertNil(playback.player)
        XCTAssertTrue(playback.isPlaying)
        press(Self.space)
        playback.seek(to: 2)
        waitForPlayer()
        waitUntil("it goes to the chosen position") { abs(self.position - 2) < 0.05 }
        XCTAssertEqual(playback.player?.rate, 0)
    }

    /// On a slow drive this can last seconds. Space must not jump to the next file then.
    func testKeysPressedWhileTheFirstFrameLoads() throws {
        fixtures.small("a.jpg")
        open(fixtures.url("a.jpg"))
        // From another folder, so that it was not loaded in advance.
        let other = try Fixtures()
        defer { other.remove() }
        other.small("a.jpg")
        other.small("c.jpg")
        model.open([other.video("b.mp4", seconds: 5)])
        guard case .loading = model.phase else { return XCTFail("already loaded, so this tests nothing") }
        press(Self.space)
        press(125)
        settle()
        XCTAssertEqual(status, "b.mp4 | 2 of 3")
        XCTAssertEqual(playback.volume, 0.9, accuracy: 0.001)
    }

    func testStopsAtTheEndAndStartsAgain() {
        fixtures.video("a.mp4", seconds: 1)
        open(fixtures.url("a.mp4"))
        XCTAssertEqual(playback.duration, 1, accuracy: 0.05)
        waitUntil("it ends") { !self.playback.isPlaying }
        XCTAssertEqual(playback.time, playback.duration)
        XCTAssertEqual(status, "a.mp4 | 1 of 1")
        press(Self.space)
        XCTAssertLessThan(playback.time, 0.5, "from the beginning")
        waitUntil("it plays again") { self.position > 0.1 && self.position < 0.9 }
    }

    func testSkippingStaysWithinTheVideo() {
        fixtures.video("a.mp4", seconds: 8)
        openPaused("a.mp4")
        viewer.skipForward(nil)
        waitUntil("5 seconds") { abs(self.position - 5) < 0.05 }
        viewer.skipBack(nil)
        viewer.skipBack(nil)
        waitUntil("the start") { self.position == 0 }
        press(Self.space)
        viewer.skipForward(nil)
        viewer.skipForward(nil)
        XCTAssertEqual(playback.time, playback.duration)
        XCTAssertFalse(playback.isPlaying, "past the end")
    }

    func testThePositionSliderSeeksAndFollows() throws {
        fixtures.video("a.mp4", seconds: 4)
        openPaused("a.mp4")
        var slider: NSSlider!
        waitUntil("the slider appears") {
            slider = find(NSSlider.self, "playback.position", in: self.viewer.window?.contentView)
            return slider != nil && slider.isEnabled
        }
        XCTAssertGreaterThan(slider.frame.width, 300)
        slider.doubleValue = 0.5
        slider.sendAction(slider.action, to: slider.target)
        waitUntil("the video is in the middle") { abs(self.position - 2) < 0.05 }
        waitUntil("the description follows") { slider.accessibilityValueDescription() == "0:02 of 0:04" }
        playback.seek(to: 1)
        waitUntil("the slider follows") { abs(slider.doubleValue - 0.25) < 0.01 }
        XCTAssertTrue(viewer.window?.firstResponder === canvas, "the arrow keys still browse")
    }

    func testDraggingThePositionSliderWithTheMouse() throws {
        guard #available(macOS 16, *) else { throw XCTSkip("macOS 15 ignores the events made here. The UI tests drag with the real mouse.") }
        fixtures.video("a.mp4", seconds: 10)
        open(fixtures.url("a.mp4"))
        waitUntil("it plays") { self.position > 0.1 }
        let window = try XCTUnwrap(viewer.window)
        var slider: NSSlider!
        waitUntil("the slider appears") {
            slider = find(NSSlider.self, "playback.position", in: window.contentView)
            return slider != nil && slider.isEnabled
        }
        func event(_ type: NSEvent.EventType, _ x: CGFloat) -> NSEvent {
            let point = slider.convert(NSPoint(x: slider.bounds.width * x, y: slider.bounds.midY), to: nil)
            return NSEvent.mouseEvent(
                with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        for x in [0.3, 0.4, 0.5, 0.6] { NSApp.postEvent(event(.leftMouseDragged, x), atStart: false) }
        NSApp.postEvent(event(.leftMouseUp, 0.6), atStart: false)
        window.sendEvent(event(.leftMouseDown, 0.2))
        while let next = NSApp.nextEvent(matching: [.leftMouseDragged, .leftMouseUp], until: Date(timeIntervalSinceNow: 0.2), inMode: .default, dequeue: true) {
            NSApp.sendEvent(next)
        }
        XCTAssertEqual(playback.time, 6, accuracy: 0.4)
        XCTAssertTrue(playback.isPlaying)
        let released = playback.time
        waitUntil("it goes on from there") { self.position > released + 0.3 && self.position < released + 2 }
        XCTAssertTrue(window.firstResponder === canvas, "the arrow keys still browse")
    }

    /// Dragging sends many positions. The video holds still until the button is released, then goes on.
    func testScrubbing() {
        fixtures.video("a.mp4", seconds: 6)
        open(fixtures.url("a.mp4"))
        waitUntil("it plays") { self.position > 0.1 }
        for step in 1...20 { playback.scrub(to: Double(step) * 0.2, isFinished: false) }
        waitUntil("it reaches the newest position") { abs(self.position - 4) < 0.05 }
        wait(0.2)
        XCTAssertEqual(position, 4, accuracy: 0.05)
        XCTAssertEqual(playback.time, 4)
        playback.scrub(to: 4, isFinished: true)
        waitUntil("it goes on") { self.position > 4.1 && self.playback.time > 4.1 }
        playback.scrub(to: 6, isFinished: false)
        XCTAssertTrue(playback.isPlaying, "still holding the slider")
        playback.scrub(to: 6, isFinished: true)
        XCTAssertFalse(playback.isPlaying)
    }

    func testVolumeKeysAndMute() {
        fixtures.video("a.mp4", seconds: 5, sound: true)
        fixtures.video("b.mp4", seconds: 5)
        openPaused("a.mp4")
        XCTAssertTrue(playback.hasSound)
        XCTAssertEqual(playback.player?.volume, 1)
        press(125)
        press(125)
        XCTAssertEqual(playback.volume, 0.8, accuracy: 0.001)
        press(46, "m")
        XCTAssertEqual(playback.player?.isMuted, true)
        press(Self.right)
        settle()
        XCTAssertFalse(playback.hasSound)
        waitForPlayer()
        XCTAssertEqual(playback.player?.isMuted, true, "the next video stays muted")
        press(126)
        XCTAssertEqual(playback.volume, 0.9, accuracy: 0.001)
        XCTAssertEqual(playback.player?.isMuted, false, "changing the volume turns the sound on")
        XCTAssertEqual(Preferences.volume, 0.9, accuracy: 0.001)
    }

    func testOnlyOneWindowPlays() throws {
        fixtures.video("a.mp4", seconds: 5)
        fixtures.video("b.mp4", seconds: 5)
        open(fixtures.url("a.mp4"))
        let first = model.playback
        waitUntil("the first plays") { self.position > 0.1 }
        open(fixtures.url("b.mp4"))
        XCTAssertEqual(app.viewers.count, 2)
        XCTAssertFalse(first === playback)
        XCTAssertTrue(playback.isPlaying)
        XCTAssertFalse(first.isPlaying)
        first.play()
        XCTAssertFalse(playback.isPlaying)
    }

    // MARK: The view

    func testVideosFillTheWindowAndCanBeZoomed() {
        fixtures.video("a.mp4", seconds: 5)
        openPaused("a.mp4")
        XCTAssertEqual(canvas.viewport.displayedSize.width, canvas.bounds.width, accuracy: 0.5)
        XCTAssertEqual(canvas.videoLayer?.frame.size, CGSize(width: 320 / canvas.window!.backingScaleFactor, height: 180 / canvas.window!.backingScaleFactor))
        canvas.zoom(.toggle)
        XCTAssertEqual(model.zoomText, "100%")
        canvas.zoom(.toggle)
        XCTAssertTrue(canvas.viewport.isFit)
        canvas.zoom(.zoomIn)
        XCTAssertTrue(canvas.viewport.canPan)
        press(125)
        XCTAssertEqual(playback.volume, 1, "the arrow keys move a zoomed video")
    }

    func testTurningOnlyTurnsTheView() throws {
        set(Preferences.RotationPolicy.save.rawValue, Preferences.Key.rotation)
        let url = fixtures.video("a.mp4", seconds: 5)
        fixtures.small("b.jpg")
        let before = try Data(contentsOf: url)
        openPaused("a.mp4")
        viewer.rotateRight(nil)
        XCTAssertEqual(model.dimensionsText, "180 × 320")
        XCTAssertEqual(canvas.viewport.displayedSize.height, canvas.bounds.height, accuracy: 0.5)
        XCTAssertNotNil(model.banner, "says that it is not saved")
        press(Self.right)
        finishSaving()
        XCTAssertEqual(try Data(contentsOf: url), before)
    }

    func testCommandsThatNeedAPictureAreOff() throws {
        fixtures.video("a.mp4", seconds: 5)
        openPaused("a.mp4")
        func isEnabled(_ action: Selector) -> Bool { viewer.validateMenuItem(NSMenuItem(title: "", action: action, keyEquivalent: "")) }
        typealias Viewer = ViewerWindowController
        for action in [#selector(Viewer.printPicture(_:)), #selector(Viewer.exportPicture(_:)), #selector(Viewer.setAsDesktopPicture(_:))] {
            XCTAssertFalse(isEnabled(action), "\(action)")
        }
        for action in [
            #selector(Viewer.togglePlaying(_:)), #selector(Viewer.skipForward(_:)), #selector(Viewer.rotateRight(_:)), #selector(Viewer.saveAs(_:)),
            #selector(Viewer.sharePicture(_:)), #selector(Viewer.deletePicture(_:)), #selector(Viewer.zoomOut(_:)),
        ] { XCTAssertTrue(isEnabled(action), "\(action)") }
        XCTAssertFalse(isEnabled(#selector(Viewer.toggleMuted(_:))), "it has no sound")
        viewer.copy(nil)
        XCTAssertEqual(pasteboard.pasteboardItems?.first?.types, [.fileURL])
        viewer.printPicture(nil)
        viewer.exportPicture(nil)
        XCTAssertNil(viewer.window?.attachedSheet)
    }

    // MARK: Changes on disk

    func testARenamedVideoGoesOnPlayingAndAReplacedOneStartsAgain() throws {
        fixtures.video("a.mp4", seconds: 20)
        fixtures.video("other.mp4", seconds: 10)
        open(fixtures.url("a.mp4"))
        waitUntil("it plays") { self.position > 0.3 }
        let player = playback.player
        try FileManager.default.moveItem(at: fixtures.url("a.mp4"), to: fixtures.url("b.mp4"))
        waitUntil("the new name appears") { self.model.current?.name == "b.mp4" }
        wait(0.3)
        XCTAssertTrue(playback.player === player)
        XCTAssertGreaterThan(position, 0.3)
        XCTAssertEqual(canvas.accessibilityLabel(), "b.mp4")
        _ = try FileManager.default.replaceItemAt(fixtures.url("b.mp4"), withItemAt: fixtures.url("other.mp4"))
        waitUntil("the new video is loaded") { abs(self.playback.duration - 10) < 0.1 }
        waitUntil("and plays") { self.position > 0.1 }
        XCTAssertFalse(playback.player === player)
    }

    /// While a video is being copied into the folder, it cannot be read until the last part arrives.
    func testAVideoThatIsStillBeingCopiedAppearsWhenItIsComplete() throws {
        let whole = try Data(contentsOf: fixtures.video("source.mp4", seconds: 5))
        try FileManager.default.removeItem(at: fixtures.url("source.mp4"))
        let url = fixtures.data("a.mp4", whole.prefix(100))
        open(url)
        var changes: [Bool] = []
        let observer = model.$showsPlayback.dropFirst().sink { changes.append($0) }
        for part in 1...3 {
            let size = model.current?.size
            try whole.prefix(whole.count * part / 4).write(to: url)
            waitUntil("the change is noticed") { self.model.current?.size != size }
            wait(0.2)
            guard case .failed = model.phase else { return XCTFail("part \(part) cannot be readable") }
        }
        XCTAssertFalse(changes.contains(true), "the playback bar does not flicker")
        try whole.write(to: url)
        waitUntil("it plays") { self.position > 0.1 }
        XCTAssertTrue(model.showsPlayback)
        observer.cancel()
    }

    /// macOS reports a change when the writer closes the file. A recorder or a slow copy keeps it open.
    func testAVideoSeenWhileItWasEmptyPlaysOnceItIsComplete() throws {
        let whole = try Data(contentsOf: fixtures.video("source.mp4", seconds: 5))
        try FileManager.default.removeItem(at: fixtures.url("source.mp4"))
        fixtures.small("a.jpg")
        open(fixtures.url("a.jpg"))
        let file = try FileHandle(forWritingTo: fixtures.data("b.mp4", Data()))
        defer { try? file.close() }
        waitUntil("it joins the list") { self.model.playlist.count == 2 }
        // Neighbors are loaded in advance, so this one has failed before anybody went to it.
        Pictures.loader.waitUntilIdle()
        try file.write(contentsOf: whole)
        press(Self.right)
        waitUntil("it plays") { self.position > 0.1 }
        XCTAssertEqual(canvas.accessibilityLabel(), "b.mp4")
    }

    func testDeletingAPlayingVideoShowsTheNextFile() {
        set(false, Preferences.Key.confirmsDelete)
        fixtures.video("a.mp4", seconds: 5)
        fixtures.small("b.jpg")
        open(fixtures.url("a.mp4"))
        waitUntil("it plays") { self.position > 0.1 }
        press(Self.delete)
        settle()
        XCTAssertEqual(status, "b.jpg | 1 of 1")
        XCTAssertNil(playback.player)
        viewer.window?.undoManager?.undo()
        settle()
        XCTAssertEqual(status, "a.mp4 | 1 of 2")
        waitUntil("it plays") { self.position > 0.1 }
        viewer.close()
        XCTAssertNil(playback.player, "closing the window stops it")
    }
}

final class VideoSlideshowTests: VideoTestCase {
    private func startSlideshow(_ name: String) -> SlideshowController {
        set("none", Preferences.Key.transition)
        set("fast", Preferences.Key.speed)
        open(fixtures.url(name))
        viewer.startSlideshow(in: NSRect(x: 40, y: 40, width: 320, height: 200))
        waitUntil("it starts") { self.viewer.slideshow?.current != nil }
        return viewer.slideshow!
    }

    func testTheSlideshowPlaysVideosToTheirEnd() {
        fixtures.video("1.mp4", seconds: 4)
        fixtures.small("2.jpg")
        let show = startSlideshow("1.mp4")
        XCTAssertFalse(playback.isPlaying, "the window stays quiet")
        let start = Date()
        waitUntil("the video is over", timeout: 8) { show.current?.name == "2.jpg" }
        XCTAssertGreaterThan(Date().timeIntervalSince(start), 3.5, "longer than a picture stays")
        waitUntil("the picture stays for its time", timeout: 5) { show.current?.name == "1.mp4" }
        show.togglePlaying()
        wait(0.3)
        show.next()
        XCTAssertEqual(show.current?.name, "2.jpg")
        show.end()
    }

    func testTheWindowStaysQuietIfItsVideoLoadsDuringTheSlideshow() throws {
        fixtures.small("1.jpg")
        set("none", Preferences.Key.transition)
        open(fixtures.url("1.jpg"))
        // From another folder, so that it was not loaded in advance.
        let other = try Fixtures()
        defer { other.remove() }
        model.open([other.video("2.mp4", seconds: 1), other.small("3.jpg")])
        guard case .loading = model.phase else { return XCTFail("already loaded, so this tests nothing") }
        viewer.startSlideshow(in: NSRect(x: 40, y: 40, width: 320, height: 200))
        settle()
        XCTAssertTrue(model.isVideo)
        XCTAssertFalse(playback.isPlaying)
        waitUntil("the slide show plays it to its end", timeout: 4) { self.viewer.slideshow?.current?.name == "3.jpg" }
        viewer.slideshow?.end()
        settle()
        press(Self.left)
        settle()
        XCTAssertTrue(playback.isPlaying, "afterwards videos play as before")
    }

    func testTheSlideshowGoesOnAfterAnInterruptedDownload() {
        fixtures.interruptedVideo("1.mp4")
        fixtures.small("2.jpg")
        let show = startSlideshow("1.mp4")
        waitUntil("the next one comes", timeout: 8) { show.current?.name == "2.jpg" }
        show.end()
    }

    func testPausingTheSlideshowPausesTheVideo() {
        fixtures.video("1.mp4", seconds: 1)
        fixtures.small("2.jpg")
        let show = startSlideshow("1.mp4")
        show.togglePlaying()
        wait(1.6)
        XCTAssertEqual(show.current?.name, "1.mp4")
        show.togglePlaying()
        waitUntil("it goes on to the picture", timeout: 5) { show.current?.name == "2.jpg" }
        show.end()
    }
}
