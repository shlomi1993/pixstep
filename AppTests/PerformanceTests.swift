import AppKit
import ViewerCore
import ViewerTestSupport
import XCTest

@testable import Pixstep

/// The speed budgets. Lines that begin with "perf:" are collected by scripts/test.sh.
final class PerformanceTests: ViewerTestCase {
    /// Milliseconds allowed.
    private static func budget(_ milliseconds: Double) -> Double { milliseconds * slack }

    private func milliseconds(_ body: () -> Void) -> Double {
        let start = CACurrentMediaTime()
        body()
        return (CACurrentMediaTime() - start) * 1000
    }

    private func report(_ name: String, _ samples: [Double]) -> (median: Double, worst: Double) {
        let sorted = samples.sorted()
        let result = (sorted[sorted.count / 2], sorted.last!)
        print(String(format: "perf: %@: median %.1f ms, worst %.1f ms, %d samples", name, result.0, result.1, samples.count))
        return result
    }

    /// Key press to the finished picture handed to the display, for 12-megapixel photos.
    func testACachedNeighborAppearsWithinFiftyMilliseconds() throws {
        try fixtures.many(12, width: 4000, height: 3000, variants: 4)
        open(fixtures.url("photo 1.jpg"))
        var samples: [Double] = []
        measure {
            let next = model.playlist.neighbors(ahead: 1, behind: 0, movingForward: true)[0]
            waitUntil("the neighbor is cached") { Pictures.loader.cached(next) != nil }
            samples.append(
                milliseconds {
                    press(Self.right)
                    CATransaction.flush()
                })
            XCTAssertEqual(canvas.item?.path, next.path, "shown at once, with no loading in between")
        }
        XCTAssertLessThan(report("cached neighbor, 12 MP", samples).worst, Self.budget(50))
    }

    /// Opening from Finder: the time until the picture is there, before the folder has been read.
    func testOpeningAPhotoInAFolderOfFiveThousand() throws {
        let urls = try fixtures.many(5000, width: 4000, height: 3000, variants: 4)
        var (picture, folder): ([Double], [Double]) = ([], [])
        for index in 0..<5 {
            let start = CACurrentMediaTime()
            app.application(NSApp, open: [urls[index * 900 + 7]])
            let model = app.viewers.last!.model
            waitUntil("the picture is there") { model.image != nil }
            picture.append((CACurrentMediaTime() - start) * 1000)
            waitUntil("the folder is read") { !model.isIndexing }
            folder.append((CACurrentMediaTime() - start) * 1000)
            XCTAssertEqual(model.positionText, "\(index * 900 + 8) of 5000")
            app.viewers.last!.close()
        }
        XCTAssertLessThan(report("open a 12 MP photo", picture).median, Self.budget(400))
        XCTAssertLessThan(report("open a 12 MP photo and list 5,000 files", folder).median, Self.budget(1000))
    }

    /// From Finder's request to the first frame, and until the video moves.
    func testOpeningA4KVideo() {
        let scene = Fixtures.scene(width: 3840, height: 2160)
        var (frame, playing): ([Double], [Double]) = ([], [])
        for index in 1...5 {
            // A new file each time, because the first frame is remembered.
            let url = fixtures.video("\(index).mp4", of: scene, seconds: 1)
            let start = CACurrentMediaTime()
            app.application(NSApp, open: [url])
            let model = app.viewers.last!.model
            waitUntil("the first frame is there") { model.isVideo }
            frame.append((CACurrentMediaTime() - start) * 1000)
            waitUntil("it plays") { model.playback.player.map { $0.currentTime().seconds > 0 } ?? false }
            playing.append((CACurrentMediaTime() - start) * 1000)
            app.viewers.last!.close()
        }
        XCTAssertLessThan(report("open a 4K video", frame).median, Self.budget(500))
        XCTAssertLessThan(report("open a 4K video until it plays", playing).median, Self.budget(1000))
    }

    /// From Finder's request until the highlights are there. The normal version shows long before that.
    func testOpeningAnHDRPhoto() throws {
        guard let first = try fixtures.hdr("1.jpg", .gainMapJPEG, width: 4000, height: 3000) else { throw XCTSkip("needs macOS 15") }
        HDRLayer.headroom = { _ in 4 }
        defer { HDRLayer.headroom = { _ in 1 } }
        var samples: [Double] = []
        for index in 2...6 {
            let url = fixtures.url("\(index).jpg")
            try FileManager.default.copyItem(at: first, to: url)
            let start = CACurrentMediaTime()
            app.application(NSApp, open: [url])
            let canvas = app.viewers.last!.canvas
            waitUntil("it lights up") { canvas.hdrLayer.contents != nil }
            samples.append((CACurrentMediaTime() - start) * 1000)
            app.viewers.last!.close()
        }
        XCTAssertLessThan(report("open a 12 MP HDR photo until it lights up", samples).median, Self.budget(600))
    }

    /// The arrow key held down at the fastest macOS repeat rate, 30 per second.
    func testHoldingTheArrowKeyThroughFiveThousandPhotos() throws {
        try fixtures.many(5000, width: 4000, height: 3000, variants: 4)
        open(fixtures.url("photo 1.jpg"))
        let steps = 240
        var (blocked, shown): ([Double], Int) = ([], 0)
        let start = CACurrentMediaTime()
        for step in 1...steps {
            blocked.append(
                milliseconds {
                    press(Self.right, isRepeat: step > 1)
                    CATransaction.flush()
                })
            let next = start + Double(step) / 30
            while CACurrentMediaTime() < next { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.001)) }
            if canvas.item == model.current { shown += 1 }
        }
        settle()
        XCTAssertEqual(status, "photo 241.jpg | 241 of 5000", "no key press is lost")
        XCTAssertEqual(canvas.item, model.current)
        let result = report("key repeat through 12 MP photos, main thread per step", blocked)
        print("perf: key repeat: \(shown) of \(steps) pictures were on screen before the next key, \(RobustnessTests.footprint()) MB in use")
        XCTAssertLessThan(result.median, Self.budget(1000.0 / 60))
        XCTAssertLessThan(result.worst, Self.budget(100))
        if Self.slack == 1 { XCTAssertGreaterThan(shown, steps / 2) }
    }

    /// Dragging and zooming must keep up with a 120 Hz display.
    func testPanningAndZooming() {
        fixtures.write(Fixtures.scene(width: 6000, height: 4000), "a.jpg")
        open(fixtures.url("a.jpg"))
        canvas.zoom(.actualSize)
        waitUntil("the full picture is there") { self.canvas.image?.resolution == 1 }
        var samples: [Double] = []
        for step in 0..<120 {
            samples.append(
                milliseconds {
                    if step % 2 == 0 { _ = canvas.pan(x: 10, y: -6) } else { canvas.zoom(.slider(0.4 + CGFloat(step) / 400)) }
                    CATransaction.flush()
                })
        }
        XCTAssertLessThan(report("one pan or zoom step", samples).median, Self.budget(1000.0 / 120))
    }
}

extension ImageItem { fileprivate var path: String { url.path } }
