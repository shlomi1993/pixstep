import CoreGraphics
import ImageIO
import ViewerTestSupport
import XCTest

@testable import ViewerCore

final class TIFFTests: XCTestCase {
    private var fixtures: Fixtures!
    override func setUpWithError() throws { fixtures = try Fixtures() }
    override func tearDown() { fixtures.remove() }

    private func size(_ image: DecodedImage) -> [Int] { [Int(image.pixelSize.width), Int(image.pixelSize.height)] }
    private func pages(_ url: URL) throws -> [[Int]] {
        let count = try ImageDecoder().decode(url, maxPixel: nil).pageCount
        return try (0..<count).map { size(try ImageDecoder().decode(url, page: $0, maxPixel: nil)) }
    }
    private func corners(_ url: URL, _ page: Int) throws -> String { Fixtures.cornerLetters(try ImageDecoder().decode(url, page: page, maxPixel: nil).cgImage) }

    func testDecodesEachPage() throws {
        for bigEndian in [false, true] {
            let url = fixtures.tiff(
                "a.tif", [.init(width: 64, height: 48), .init(width: 80, height: 40, orientation: 6), .init(width: 50, height: 60)], bigEndian: bigEndian)
            XCTAssertEqual(try pages(url), [[64, 48], [40, 80], [50, 60]])
            XCTAssertEqual(try corners(url, 0), "RGYB")
            XCTAssertEqual(try corners(url, 1), "BRGY", "turned the way its own tag says")
            let last = try ImageDecoder().decode(url, page: 9, maxPixel: nil)
            XCTAssertEqual(last.page, 2, "the file may have lost pages since they were counted")
        }
    }

    func testOtherFilesHaveOnePage() throws {
        for url in [fixtures.small("a.jpg"), fixtures.animatedGIF("a.gif"), fixtures.tiff("a.tif", [.init(width: 64, height: 48)])] {
            XCTAssertEqual(try ImageDecoder().decode(url, page: 1, maxPixel: nil).pageCount, 1, url.lastPathComponent)
        }
    }

    func testReducedCopiesAreNotPages() throws {
        let url = fixtures.tiff(
            "a.tif",
            [.init(width: 64, height: 48), .init(width: 16, height: 12, isReducedCopy: true), .init(width: 80, height: 40)])
        XCTAssertEqual(try pages(url), [[64, 48], [80, 40]])
        let pyramid = fixtures.tiff("b.tif", [.init(width: 64, height: 48), .init(width: 32, height: 24, isReducedCopy: true)])
        XCTAssertEqual(try pages(pyramid), [[64, 48]])
        let previewFirst = fixtures.tiff("c.tif", [.init(width: 16, height: 12, isReducedCopy: true), .init(width: 64, height: 48)], bigEndian: true)
        XCTAssertEqual(try pages(previewFirst), [[64, 48]])
        let onlyReduced = fixtures.tiff("d.tif", [.init(width: 16, height: 12, isReducedCopy: true)])
        XCTAssertEqual(try pages(onlyReduced), [[16, 12]], "better than nothing")
    }

    func testRotatesOnlyThePageAskedFor() throws {
        for bigEndian in [false, true] {
            for tag in [1, nil] {
                let what = "big-endian: \(bigEndian), has a tag: \(tag != nil)"
                let url = fixtures.tiff(
                    "a.tif",
                    [
                        .init(width: 64, height: 48, orientation: tag), .init(width: 16, height: 12, isReducedCopy: true),
                        .init(width: 80, height: 40, orientation: tag), .init(width: 50, height: 60, orientation: tag),
                    ], bigEndian: bigEndian)
                let before = try Data(contentsOf: url)
                try RotationWriter.rotate(url, page: 1, quarterTurns: 1)
                XCTAssertEqual(try pages(url), [[64, 48], [40, 80], [50, 60]], what)
                XCTAssertEqual(try corners(url, 1), "BRGY", what)
                XCTAssertEqual(try corners(url, 2), "RGYB", what)
                let after = try Data(contentsOf: url)
                let changed = zip(before, after).filter { $0 != $1 }.count
                XCTAssertLessThanOrEqual(changed, 4, "\(what): only a tag or an offset changes")
                XCTAssertLessThan(after.count - before.count, 200, "\(what): the pixels are not written again")

                try RotationWriter.rotate(url, page: 0, quarterTurns: 2)
                try RotationWriter.rotate(url, page: 2, quarterTurns: -1)
                try RotationWriter.rotate(url, page: 1, quarterTurns: 1)
                XCTAssertEqual(try pages(url), [[64, 48], [80, 40], [60, 50]], what)
                XCTAssertEqual(try (0..<3).map { try corners(url, $0) }, ["YBRG", "YBRG", "GYBR"], what)
            }
        }
    }

    func testAPageWhoseOrientationIsStoredTwiceStaysAsItIs() throws {
        let xmp = "<x:xmpmeta><rdf:Description tiff:Orientation=\"1\"/></x:xmpmeta>"
        let url = fixtures.tiff("a.tif", [.init(width: 64, height: 48), .init(width: 80, height: 40, orientation: 1, xmp: xmp)])
        let before = try Data(contentsOf: url)
        XCTAssertThrowsError(try RotationWriter.rotate(url, page: 1, quarterTurns: 1)) { XCTAssertEqual($0 as? RotationError, .formatNotSupported) }
        XCTAssertThrowsError(try RotationWriter.rotate(url, page: 2, quarterTurns: 1), "there is no such page")
        XCTAssertEqual(try Data(contentsOf: url), before)
    }

    func testDamagedFilesAreRefused() throws {
        let whole = try Data(contentsOf: fixtures.tiff("a.tif", [.init(width: 8, height: 8), .init(width: 8, height: 8)]))
        XCTAssertEqual(TIFFPages(whole)?.pages.count, 2)
        XCTAssertNil(TIFFPages(Data()))
        XCTAssertNil(TIFFPages(Data("not a TIFF file at all".utf8)))
        for length in stride(from: 0, to: whole.count, by: 7) { XCTAssertNil(TIFFPages(whole.prefix(length)), "cut at \(length)") }
        // The last list of tags points back to the first one.
        var circle = whole
        circle.replaceSubrange(circle.count - 4..<circle.count, with: whole[4..<8])
        XCTAssertNil(TIFFPages(circle))
    }

    func testCopyExportAndDetailsFollowThePage() throws {
        let url = fixtures.tiff("a.tif", [.init(width: 64, height: 48), .init(width: 80, height: 40)])
        let copy = fixtures.url("copy.tif")
        XCTAssertTrue(try ImageExporter.copy(url, to: copy, page: 1, quarterTurns: 1))
        XCTAssertEqual(try pages(copy), [[64, 48], [40, 80]])
        let second = try ImageDecoder().decode(url, page: 1, maxPixel: nil)
        try ImageExporter.export(second, metadataFrom: url, quarterTurns: 0, as: .png, quality: 1, to: fixtures.url("b.png"))
        XCTAssertEqual(try pages(fixtures.url("b.png")), [[80, 40]])
        let item = try FolderScanner.item(for: url)
        XCTAssertNotEqual(item.version, item.at(page: 1).version, "each page has its place in the cache")
        XCTAssertEqual(ImageMetadata(item: item.at(page: 1))["Page"], "2 of 2")
        XCTAssertEqual(ImageMetadata(item: item.at(page: 1))["Dimensions"], "80 × 40")
        XCTAssertNil(ImageMetadata(item: try FolderScanner.item(for: fixtures.small("c.jpg")))["Page"])
    }

    func testTilesComeFromThePage() throws {
        let url = fixtures.tiff("a.tif", [.init(width: 64, height: 48), .init(width: 80, height: 40)])
        let decoder = try XCTUnwrap(RegionDecoder(url: url, page: 1))
        XCTAssertEqual(decoder.storedSize, CGSize(width: 80, height: 40))
        let tile = try XCTUnwrap(decoder.decode(RegionDecoder.Tile(factor: 1, column: 0, row: 0)))
        XCTAssertEqual(Fixtures.cornerLetters(tile.cgImage), "RGYB")
    }
}
