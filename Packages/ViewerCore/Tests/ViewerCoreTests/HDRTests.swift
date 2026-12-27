import Foundation
import ViewerTestSupport
import XCTest

@testable import ViewerCore

final class HDRTests: XCTestCase {
    private var fixtures: Fixtures!

    override func setUpWithError() throws { fixtures = try Fixtures() }
    override func tearDown() { fixtures.remove() }

    private func assertBrightness(_ image: CGImage?, _ expected: [Float], _ what: String, line: UInt = #line) throws {
        let found = Fixtures.brightness(try XCTUnwrap(image, what, line: line))
        for (value, wanted) in zip(found, expected) { XCTAssertEqual(value, wanted, accuracy: max(0.03, wanted * 0.05), "\(what): \(found)", line: line) }
    }

    func testEveryFormatKeepsItsHighlights() throws {
        for format in Fixtures.HDRFormat.allCases {
            guard let url = try fixtures.hdr(format.rawValue, format) else { continue }
            let bright = try XCTUnwrap(ImageDecoder.decodeHDR(url, maxPixel: nil), format.rawValue)
            XCTAssertEqual(bright.cgImage.width, 640)
            XCTAssertEqual(bright.cgImage.height, 480)
            XCTAssertGreaterThanOrEqual(bright.cost, 640 * 480 * 8)
            try assertBrightness(bright.cgImage, Fixtures.hdrCorners, format.rawValue)
        }
    }

    /// Displays without HDR still get a picture, in which nothing is brighter than white.
    func testTheNormalVersionStaysWithinWhite() throws {
        for format in Fixtures.HDRFormat.allCases {
            guard let url = try fixtures.hdr(format.rawValue, format) else { continue }
            for maxPixel in [nil, 100] {
                let found = Fixtures.brightness(try ImageDecoder().decode(url, maxPixel: maxPixel).cgImage)
                XCTAssertGreaterThan(found[0], 0.8, "\(format): \(found)")
                XCTAssertLessThanOrEqual(found.max()!, 1.01, "\(format): \(found)")
                XCTAssertEqual(found[2], 0.05, accuracy: 0.03, "\(format), \(maxPixel ?? 0): dark parts stay dark: \(found)")
                if format == .float { XCTAssertEqual(found[1], 1, accuracy: 0.01, "the same at every size") }
            }
        }
    }

    func testOrientationAndSizeMatchTheNormalVersion() throws {
        let corners = Fixtures.hdrCorners
        for format in Fixtures.HDRFormat.allCases where format != .float {
            guard let url = try fixtures.hdr(format.rawValue, format, width: 900, height: 600, orientation: 6) else { continue }
            for maxPixel in [nil, 301, 700] {
                let normal = try ImageDecoder().decode(url, maxPixel: maxPixel)
                let bright = try XCTUnwrap(ImageDecoder.decodeHDR(url, maxPixel: maxPixel), format.rawValue)
                XCTAssertEqual(normal.pixelSize, CGSize(width: 600, height: 900))
                XCTAssertEqual(bright.cgImage.height, normal.cgImage.height, format.rawValue)
                XCTAssertEqual(bright.cgImage.width, normal.cgImage.width, format.rawValue)
                try assertBrightness(bright.cgImage, [corners[3], corners[0], corners[1], corners[2]], "\(format), \(maxPixel ?? 0)")
            }
        }
    }

    func testOtherFilesHaveNoHDRVersion() throws {
        XCTAssertNil(ImageDecoder.decodeHDR(fixtures.small("a.jpg"), maxPixel: nil))
        XCTAssertNil(ImageDecoder.decodeHDR(fixtures.write(Fixtures.corners(width: 60, height: 40), "a.heic", type: "public.heic"), maxPixel: nil))
        XCTAssertNil(ImageDecoder.decodeHDR(fixtures.animatedGIF("a.gif"), maxPixel: nil))
        XCTAssertNil(ImageDecoder.decodeHDR(fixtures.svg("a.svg"), maxPixel: nil))
        XCTAssertNil(ImageDecoder.decodeHDR(fixtures.corrupt("b.jpg"), maxPixel: nil))
        XCTAssertNil(ImageDecoder.decodeHDR(fixtures.url("missing.jpg"), maxPixel: nil))
    }

    func testRotatingAFileKeepsItsHighlights() throws {
        let corners = Fixtures.hdrCorners
        for format in Fixtures.HDRFormat.allCases where format != .float {
            // Small pictures are stored in one piece, large ones in tiles.
            for width in [200, 1100] {
                guard let url = try fixtures.hdr(format.rawValue, format, width: width, height: 800) else { continue }
                let size = try Data(contentsOf: url).count
                for turns in format == .gainMapHEIC ? [1, 1, 1, 1, -1, 2] : [1] {
                    let before = Fixtures.brightness(try XCTUnwrap(ImageDecoder.decodeHDR(url, maxPixel: nil)).cgImage)
                    let normal = Fixtures.brightness(try ImageDecoder().decode(url, maxPixel: nil).cgImage)
                    try RotationWriter.rotate(url, quarterTurns: turns)
                    func turned(_ corners: [Float]) -> [Float] { (0..<4).map { corners[($0 - turns + 8) % 4] } }
                    try assertBrightness(ImageDecoder.decodeHDR(url, maxPixel: nil)?.cgImage, turned(before), "\(format), \(width), \(turns)")
                    try assertBrightness(ImageDecoder().decode(url, maxPixel: nil).cgImage, turned(normal), "\(format), \(width), \(turns)")
                }
                try assertBrightness(
                    ImageDecoder.decodeHDR(url, maxPixel: nil)?.cgImage, [corners[3], corners[0], corners[1], corners[2]], format.rawValue)
                if format == .gainMapHEIC { XCTAssertLessThan(try Data(contentsOf: url).count - size, 100, "only what is needed was added") }
            }
        }
    }

    /// The check after a rotation must not mistake fine detail for a change.
    func testGrainyPhotosCanBeRotatedToo() throws {
        for format in [Fixtures.HDRFormat.gainMapJPEG, .gainMapHEIC] {
            guard let url = try fixtures.hdr(format.rawValue, format, width: 2017, height: 1511, detailed: true) else { continue }
            XCTAssertGreaterThan(Fixtures.brightness(try XCTUnwrap(ImageDecoder.decodeHDR(url, maxPixel: 50)).cgImage).max()!, 1, "it has highlights")
            let before = try pixels(url)
            try RotationWriter.rotate(url, quarterTurns: 1)
            let after = try pixels(url)
            XCTAssertEqual([after.width, after.height], [before.height, before.width])
            // Single pixels show whether the highlights still lie exactly on the picture.
            var worst: Float = 0
            for y in stride(from: 0, to: before.height, by: 7) {
                for x in stride(from: 0, to: before.width, by: 7) {
                    worst = max(worst, abs(before.values[y * before.width + x] - after.values[x * after.width + after.width - 1 - y]))
                }
            }
            XCTAssertLessThan(worst, 0.1, format.rawValue)
            for turns in [2, -1] { XCTAssertNoThrow(try RotationWriter.rotate(url, quarterTurns: turns), "\(format), \(turns)") }
        }
    }

    /// The brightness of every pixel, from the top left.
    private func pixels(_ url: URL) throws -> (values: [Float], width: Int, height: Int) {
        let image = try XCTUnwrap(ImageDecoder.decodeHDR(url, maxPixel: nil)).cgImage
        var values = [Float](repeating: 0, count: image.width * image.height)
        let info = CGImageAlphaInfo.none.rawValue | CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        let context = CGContext(
            data: &values, width: image.width, height: image.height, bitsPerComponent: 32, bytesPerRow: image.width * 4,
            space: CGColorSpace(name: CGColorSpace.extendedLinearGray)!, bitmapInfo: info)
        try XCTUnwrap(context).draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return (values, image.width, image.height)
    }

    func testTheHEICPatchTouchesOnlyWhatItUnderstands() throws {
        guard let url = try fixtures.hdr("a.heic", .gainMapHEIC, orientation: 8) else { throw XCTSkip("needs macOS 15") }
        let data = try Data(contentsOf: url)
        print("TEMPORARY layout: \(data.base64EncodedString())")
        if let plain = try fixtures.hdr("p.heic", .gainMapHEIC, width: 1100, height: 800) { print("TEMPORARY tiles: \(try Data(contentsOf: plain).base64EncodedString())") }
        let turned = try XCTUnwrap(HEIFRotation.data(data, settingOrientation: Orientation(exif: 3)))
        XCTAssertEqual(turned.count, data.count, "this file has room for the change")
        XCTAssertLessThan(zip(data, turned).filter { $0 != $1 }.count, 12)
        XCTAssertEqual(HEIFRotation.data(turned, settingOrientation: Orientation(exif: 8)), data, "and back")
        XCTAssertNil(HEIFRotation.data(data, settingOrientation: Orientation(exif: 2)), "mirrored")
        // Another rotation, or a mirroring, that belongs to something else.
        for kind in ["imir", "irot"] {
            var changed = data
            changed.replaceSubrange(try XCTUnwrap(data.range(of: Data("pixi".utf8))), with: Data(kind.utf8))
            XCTAssertNil(HEIFRotation.data(changed, settingOrientation: Orientation(exif: 3)), kind)
        }
        // Cut off anywhere in its description, it must neither crash nor be patched.
        let end = try XCTUnwrap(data.range(of: Data("mdat".utf8))).lowerBound - 4
        for length in 0..<end { XCTAssertNil(HEIFRotation.data(data.prefix(length), settingOrientation: Orientation(exif: 3)), "\(length)") }
        XCTAssertNil(HEIFRotation.data(try Data(contentsOf: fixtures.small("b.jpg")), settingOrientation: Orientation(exif: 3)))
    }

    func testTheInfoPanelSaysSo() throws {
        let url = try XCTUnwrap(fixtures.hdr("a.heic", .pq))
        XCTAssertEqual(ImageMetadata(item: try FolderScanner.item(for: url))["Brightness"], "High dynamic range (HDR)")
        XCTAssertNil(ImageMetadata(item: try FolderScanner.item(for: fixtures.small("a.jpg")))["Brightness"])
    }
}
