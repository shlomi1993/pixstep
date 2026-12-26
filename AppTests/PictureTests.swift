import AppKit
import ImageIO
import SwiftUI
import ViewerCore
import ViewerTestSupport
import XCTest

@testable import Pixstep

final class CanvasTests: ViewerTestCase {
    /// Colors just inside the corners of the picture as drawn, clockwise from the top left.
    private func cornersOnScreen() -> String {
        let shot = snapshot()
        let frame = canvas.viewport.imageFrame
        let crop = CGRect(x: frame.minX, y: canvas.bounds.height - frame.maxY, width: frame.width, height: frame.height).integral
        return Fixtures.cornerLetters(shot.cropping(to: crop)!)
    }

    func testFitsLargePicturesAndNeverEnlargesSmallOnes() {
        fixtures.write(Fixtures.corners(width: 4000, height: 2000), "big.jpg")
        fixtures.write(Fixtures.corners(width: 100, height: 60), "small.jpg")
        open(fixtures.url("big.jpg"))
        XCTAssertEqual(canvas.viewport.displayedSize.width, canvas.bounds.width, accuracy: 0.5)
        XCTAssertEqual(cornersOnScreen(), "RGYB")
        press(Self.right)
        settle()
        XCTAssertEqual(canvas.viewport.zoom, 1)
        XCTAssertEqual(model.zoomText, "100%")
        XCTAssertEqual(model.dimensionsText, "100 × 60")
    }

    func testZoomKeysButtonsAndSlider() {
        fixtures.write(Fixtures.corners(width: 4000, height: 2000), "big.jpg")
        open(fixtures.url("big.jpg"))
        let fit = canvas.viewport.zoom
        press(24, "=")
        XCTAssertEqual(canvas.viewport.zoom, fit * Viewport.step, accuracy: 0.0001)
        press(27, "-")
        XCTAssertTrue(canvas.viewport.isFit)
        press(29, "0", [.control, .option])
        XCTAssertEqual(canvas.viewport.zoom, 1)
        XCTAssertTrue(canvas.pan(x: 50, y: 0))
        press(29, "0", .control)
        XCTAssertTrue(canvas.viewport.isFit)
        XCTAssertFalse(canvas.pan(x: 50, y: 0))
        canvas.zoom(.slider(1))
        XCTAssertEqual(model.zoomText, "1600%")
        canvas.zoom(.toggle)
        XCTAssertTrue(canvas.viewport.isFit)
    }

    func testTheZoomSliderIsVerticalAndFollowsTheZoom() throws {
        fixtures.write(Fixtures.corners(width: 4000, height: 2000), "big.jpg")
        open(fixtures.url("big.jpg"))
        let chrome = ChromeState()
        chrome.perform = viewer.perform
        let popup = NSHostingView(rootView: ZoomSlider(model: model, chrome: chrome))
        popup.frame.size = popup.fittingSize
        viewer.window?.contentView?.addSubview(popup)
        func find(_ view: NSView) -> NSSlider? {
            for child in view.subviews { if let found = child as? NSSlider ?? find(child) { return found } }
            return nil
        }
        waitUntil("the slider appears") { find(popup) != nil }
        let slider = try XCTUnwrap(find(popup))
        XCTAssertTrue(slider.isVertical)
        XCTAssertGreaterThan(slider.frame.height, 100)
        XCTAssertEqual(slider.doubleValue, 0, accuracy: 0.001)
        canvas.zoom(.actualSize)
        waitUntil("it follows the zoom") { slider.doubleValue == self.model.viewport.sliderValue && slider.doubleValue > 0 }
        XCTAssertEqual(slider.accessibilityValueDescription(), "100%")
        slider.doubleValue = 1
        slider.sendAction(slider.action, to: slider.target)
        XCTAssertEqual(model.zoomText, "1600%")
    }

    func testMovingOnResetsTheZoom() {
        fixtures.write(Fixtures.corners(width: 3000, height: 2000), "a.jpg")
        fixtures.write(Fixtures.corners(width: 3000, height: 2000), "b.jpg")
        open(fixtures.url("a.jpg"))
        canvas.zoom(.actualSize)
        press(Self.right)
        settle()
        XCTAssertTrue(canvas.viewport.isFit)
    }

    func testResizingTheWindowKeepsThePictureFitted() {
        fixtures.write(Fixtures.corners(width: 4000, height: 2000), "a.jpg")
        open(fixtures.url("a.jpg"))
        viewer.window?.setContentSize(NSSize(width: 600, height: 500))
        viewer.window?.contentView?.layoutSubtreeIfNeeded()
        XCTAssertEqual(canvas.viewport.displayedSize.width, 600, accuracy: 0.5)
    }

    func testEXIFOrientationIsHonored() {
        fixtures.write(Fixtures.corners(width: 400, height: 200), "o.jpg", orientation: 6)
        open(fixtures.url("o.jpg"))
        XCTAssertEqual(model.dimensionsText, "200 × 400")
        XCTAssertEqual(cornersOnScreen(), "BRGY")
    }

    func testTurningTheViewShowsTheRightCorners() {
        fixtures.write(Fixtures.corners(width: 400, height: 200), "a.jpg")
        set("viewOnly", Preferences.Key.rotation)
        open(fixtures.url("a.jpg"))
        for expected in ["BRGY", "YBRG", "GYBR", "RGYB"] {
            press(47, ".", .control)
            XCTAssertEqual(cornersOnScreen(), expected)
        }
        press(43, ",", .control)
        XCTAssertEqual(cornersOnScreen(), "GYBR")
        XCTAssertEqual(model.dimensionsText, "200 × 400")
    }

    func testZoomingInLoadsFullResolution() {
        fixtures.write(Fixtures.scene(width: 8000, height: 6000), "a.jpg")
        open(fixtures.url("a.jpg"))
        XCTAssertLessThan(canvas.image!.resolution, 1)
        canvas.zoom(.actualSize)
        waitUntil("the full picture arrives") { self.canvas.image?.resolution == 1 }
        XCTAssertEqual(canvas.viewport.zoom, 1)
    }

    /// Every orientation, because tiles are placed in stored coordinates and turned by layers.
    func testTilesOfLargePicturesMatchTheReducedPicture() {
        for orientation in [1, 3, 5, 6, 8] {
            let url = fixtures.write(Fixtures.corners(width: 9000, height: 6000), "large\(orientation).jpg", orientation: orientation)
            open(url)
            let expected = cornersOnScreen()
            canvas.zoom(.slider(0.35))
            let tiles = canvas.tiles
            waitUntil("tiles load") { tiles.tileCount > 0 && !tiles.isWorking }
            XCTAssertGreaterThan(tiles.tileCount, 1)
            canvas.hidesBaseForTesting = true
            XCTAssertEqual(centerQuadrants(), expected, "orientation \(orientation)")
            viewer.close()
        }
    }

    /// The four quarters around the middle of the window. With the picture centered they show its four colors.
    private func centerQuadrants() -> String {
        let shot = snapshot()
        let side = 120
        return Fixtures.cornerLetters(shot.cropping(to: CGRect(x: shot.width / 2 - side, y: shot.height / 2 - side, width: side * 2, height: side * 2))!)
    }

    func testAnimatedGIFPlays() {
        fixtures.animatedGIF("a.gif", frames: 3, delay: 0.03)
        open(fixtures.url("a.gif"))
        let first = Fixtures.color(of: snapshot(), x: 0.5, y: 0.5)
        waitUntil("another frame is shown") { Fixtures.color(of: self.snapshot(), x: 0.5, y: 0.5) != first }
    }

    func testSVG() {
        fixtures.svg("a.svg")
        open(fixtures.url("a.svg"))
        XCTAssertEqual(model.dimensionsText, "400 × 200")
        let color = Fixtures.color(of: snapshot(), x: 0.5, y: 0.5)
        XCTAssertGreaterThan(color.red, 200)
        XCTAssertLessThan(color.blue, 100)
    }
}

/// A folder with every kind of trouble in it.
final class RobustnessTests: ViewerTestCase {
    func testBrowsingContinuesPastEveryKindOfFile() throws {
        fixtures.write(Fixtures.scene(width: 1200, height: 900), "01 photo.jpg")
        fixtures.data("02 empty.jpg", Data())
        fixtures.corrupt("03 corrupt.jpg")
        try fixtures.truncated("04 truncated.jpg")
        fixtures.data("05 text.png", Data("not a picture".utf8))
        fixtures.animatedGIF("06 animated.gif")
        fixtures.write(Fixtures.scene(width: 500, height: 700), "07.heic", type: "public.heic")
        fixtures.write(Fixtures.scene(width: 500, height: 700), "08.tiff", type: "public.tiff")
        fixtures.write(Fixtures.scene(width: 500, height: 700), "09.bmp", type: "com.microsoft.bmp")
        fixtures.write(Fixtures.scene(width: 1, height: 1), "10 one pixel.png", type: "public.png")
        fixtures.write(Fixtures.scene(width: 6000, height: 40), "11 panorama.jpg")
        fixtures.svg("12.svg")
        fixtures.data("13 broken.svg", Data("<svg".utf8))
        let locked = fixtures.small("14 locked.jpg")
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: locked.path)

        open(fixtures.url("01 photo.jpg"))
        XCTAssertEqual(model.playlist.count, 14)
        let failing: [String: DecodeError] = [
            "02 empty.jpg": .emptyFile, "03 corrupt.jpg": .unreadable, "05 text.png": .unreadable, "13 broken.svg": .unreadable, "14 locked.jpg": .accessDenied,
        ]
        for _ in 0..<2 {
            for _ in 0..<14 {
                let name = model.current!.name
                if let expected = failing[name] {
                    guard case .failed(let error) = model.phase else { return XCTFail("\(name) should show an error") }
                    XCTAssertEqual(error, expected, name)
                    XCTAssertNil(canvas.image, "the previous picture must not stay behind an error")
                    XCTAssertFalse(error.explanation.isEmpty)
                } else {
                    XCTAssertNotNil(model.image, name)
                }
                viewer.rotateRight(nil)
                canvas.zoom(.zoomIn)
                viewer.window?.attachedSheet.map { viewer.window?.endSheet($0, returnCode: .cancel) }
                press(Self.right)
                settle()
            }
        }
        XCTAssertEqual(viewer.window?.title, "01 photo.jpg")
    }

    func testAMissingFileSaysSo() {
        fixtures.small("a.jpg")
        open(fixtures.url("gone.jpg"))
        // The folder still has a picture, so the list moves on to it.
        waitUntil("the neighbor is shown") { self.model.current?.name == "a.jpg" }
    }

    /// 400 megapixels. Decoded in full it would need more than 4 GB.
    func testAHugePictureStaysWithinMemory() {
        fixtures.small("next.jpg")
        let empty = Self.footprint()
        autoreleasepool { _ = fixtures.write(Fixtures.scene(width: 20000, height: 20000), "huge.jpg") }
        let before = min(empty, Self.footprint())
        open(fixtures.url("huge.jpg"))
        XCTAssertEqual(model.dimensionsText, "20000 × 20000")
        canvas.zoom(.actualSize)
        let tiles = canvas.tiles
        waitUntil("tiles load", timeout: 30) { tiles.tileCount > 0 && !tiles.isWorking }
        for _ in 0..<5 { _ = canvas.pan(x: 700, y: 300) }
        waitUntil("more tiles load", timeout: 30) { !tiles.isWorking }
        let used = Self.footprint() - before
        print("perf: 20000x20000 at 100%: \(used) MB above baseline (\(before) MB), \(tiles.tileCount) tiles")
        XCTAssertLessThan(used, 700)
        press(Self.right)
        settle()
        XCTAssertEqual(viewer.window?.title, "next.jpg")
    }

    /// Memory charged to this process, in MB.
    static func footprint() -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        _ = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return Int(info.phys_footprint >> 20)
    }
}
