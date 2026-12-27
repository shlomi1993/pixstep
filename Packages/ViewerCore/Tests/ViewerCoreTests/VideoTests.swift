import UniformTypeIdentifiers
import ViewerTestSupport
import XCTest

@testable import ViewerCore

final class VideoTests: XCTestCase {
    private var fixtures: Fixtures!

    override func setUpWithError() throws { fixtures = try Fixtures() }
    override func tearDown() { fixtures.remove() }

    // MARK: Listing

    func testFoldersListTheVideosMacOSCanPlay() throws {
        let playable = ["a.mp4", "b.MOV", "c.m4v", "d.avi", "e.mpg", "f.3gp"]
        (playable + ["g.mkv", "h.webm", "i.wmv", "j.mp3", "k.m3u8"]).forEach { fixtures.data($0, Data([1])) }
        let items = try FolderScanner.scan(fixtures.folder)
        XCTAssertEqual(Set(items.map(\.name)), Set(playable))
        XCTAssertTrue(items.allSatisfy(\.isVideo))
        XCTAssertFalse(ImageItem(url: fixtures.url("a.jpg"), typeIdentifier: "public.jpeg").isVideo)
    }

    /// The camera format and TypeScript share their extensions.
    func testTypeScriptIsNotAVideo() throws {
        for (name, first, second) in [("recording.ts", 0, 188), ("camera.MTS", 4, 196)] {
            var stream = [UInt8](repeating: 0, count: 400)
            (stream[first], stream[second]) = (0x47, 0x47)
            fixtures.data(name, Data(stream))
        }
        let code = Data(String(repeating: "export const answer = 42\n", count: 40).utf8)
        ["code.ts", "module.mts"].forEach { fixtures.data($0, code) }
        fixtures.data("short.ts", Data("G".utf8))
        XCTAssertEqual(Set(try FolderScanner.scan(fixtures.folder).map(\.name)), ["recording.ts", "camera.MTS"])
        XCTAssertFalse(try FolderScanner.item(for: fixtures.url("code.ts")).isVideo)
    }

    func testAVideoThatCannotBePlayedIsStillKnownAsAVideo() throws {
        for name in ["a.mkv", "b.WebM", "c.wmv", "d.flv"] { XCTAssertTrue(try FolderScanner.item(for: fixtures.data(name, Data([1]))).isVideo, name) }
        // What macOS makes up for an extension it has never heard of, which is what it does with .mkv on a new Mac.
        let made = try XCTUnwrap(UTType(filenameExtension: "neverheardof", conformingTo: .movie))
        XCTAssertTrue(made.isDynamic)
        XCTAssertTrue(SupportedTypes.isVideo(made.identifier))
        XCTAssertEqual(SupportedTypes.kindDescription(for: made.identifier), UTType.movie.localizedDescription)
        XCTAssertFalse(try FolderScanner.item(for: fixtures.data("a.unknown", Data([1]))).isVideo)
    }

    // MARK: First frame

    func testFirstFrame() throws {
        for (name, sound) in [("a.mp4", false), ("b.mov", true)] {
            let frame = try VideoFile.firstFrame(fixtures.video(name, seconds: 1.5, sound: sound), maxPixel: 2000)
            XCTAssertEqual(Fixtures.cornerLetters(frame.cgImage), "RGYB", name)
            XCTAssertEqual(frame.pixelSize, CGSize(width: 320, height: 180), name)
            XCTAssertEqual(try XCTUnwrap(frame.video).duration, 1.5, accuracy: 0.05, name)
            XCTAssertEqual(frame.video?.hasSound, sound, name)
        }
    }

    func testLargeVideosAreReduced() throws {
        let frame = try VideoFile.firstFrame(fixtures.video("a.mp4", seconds: 0.2, width: 1920, height: 1080), maxPixel: 480)
        XCTAssertEqual(frame.cgImage.width, 480)
        XCTAssertEqual(frame.pixelSize, CGSize(width: 1920, height: 1080))
        XCTAssertEqual(frame.resolution, 0.25)
    }

    func testPhoneVideosComeOutUpright() throws {
        for (turns, letters, size) in [(1, "BRGY", CGSize(width: 180, height: 320)), (2, "YBRG", CGSize(width: 320, height: 180))] {
            let frame = try VideoFile.firstFrame(fixtures.video("\(turns).mov", seconds: 0.2, quarterTurns: turns), maxPixel: 2000)
            XCTAssertEqual(Fixtures.cornerLetters(frame.cgImage), letters)
            XCTAssertEqual(frame.pixelSize, size)
        }
    }

    func testAFileWithSoundOnlyIsBlack() throws {
        let frame = try VideoFile.firstFrame(fixtures.video("a.mp4", hasPicture: false, sound: true), maxPixel: 2000)
        XCTAssertEqual(frame.pixelSize, CGSize(width: 640, height: 360))
        XCTAssertTrue(Fixtures.color(of: frame.cgImage, x: 0.5, y: 0.5) == (0, 0, 0))
        XCTAssertEqual(frame.video?.hasSound, true)
    }

    func testBadFilesGiveClearErrors() throws {
        let whole = try Data(contentsOf: fixtures.video("whole.mp4"))
        let locked = fixtures.data("locked.mp4", whole)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: locked.path)
        for (url, expected) in [
            (fixtures.url("missing.mp4"), DecodeError.missing), (fixtures.data("empty.mp4", Data()), .emptyFile), (locked, .accessDenied),
            (fixtures.corrupt("noise.mp4"), .unreadable), (fixtures.data("half.mp4", whole.prefix(whole.count / 2)), .unreadable),
            (fixtures.data("a.mkv", Data([0x1A, 0x45, 0xDF, 0xA3] + [UInt8](repeating: 0, count: 500))), .unreadable),
        ] {
            XCTAssertThrowsError(try VideoFile.firstFrame(url, maxPixel: 2000), url.lastPathComponent) {
                XCTAssertEqual($0 as? DecodeError, expected, url.lastPathComponent)
            }
        }
    }

    // MARK: Details

    func testMetadata() throws {
        fixtures.video("a.mov", seconds: 2, sound: true, taken: "2024-07-31T18:05:09+0300")
        let metadata = ImageMetadata(item: try FolderScanner.item(for: fixtures.url("a.mov")))
        XCTAssertEqual(metadata.sections.map(\.title), ["File", "Video", "Camera", "Location"])
        XCTAssertEqual(metadata["Duration"], "0:02")
        XCTAssertEqual(metadata["Dimensions"], "320 × 180")
        XCTAssertEqual(metadata["Frame rate"], "30 fps")
        XCTAssertEqual(metadata["Codec"], "H.264")
        XCTAssertEqual(metadata["Sound"], "AAC, stereo")
        XCTAssertEqual(metadata["Camera"], "Apple iPhone 15")
        XCTAssertNotNil(metadata["Date taken"])
        XCTAssertEqual(metadata["Coordinates"], "32.08530° N, 34.78180° E")
        XCTAssertEqual(ImageMetadata(item: try FolderScanner.item(for: fixtures.corrupt("b.mp4"))).sections.map(\.title), ["File"])
    }

    func testVideosAndPicturesSortTogetherByDateTaken() throws {
        fixtures.video("new.mov", seconds: 0.2, taken: "2024-07-31T18:05:09Z")
        fixtures.video("old.mov", seconds: 0.2, taken: "2001-01-01T00:00:00Z")
        fixtures.write(Fixtures.corners(width: 8, height: 8), "middle.jpg", taken: "2010:01:01 00:00:00")
        let items = try FolderScanner.scan(fixtures.folder)
        let sorted = SortEngine.sorted(items, by: PictureOrder(.dateTaken), datesTaken: DateTakenIndex().dates(for: items))
        XCTAssertEqual(sorted.map(\.name), ["old.mov", "middle.jpg", "new.mov"])
    }

    func testHowNumbersRead() {
        XCTAssertEqual([0, 7.9, 754, 3723, -1, .nan].map(VideoInfo.text), ["0:00", "0:07", "12:34", "1:02:03", "0:00", "0:00"])
        XCTAssertEqual([120, 78_400, 12_340_000].map(VideoFile.dataRate), ["1 kbit/s", "79 kbit/s", "12.3 Mbit/s"])
        XCTAssertEqual(VideoFile.coordinates("-33.8688+151.2093/"), "33.86880° S, 151.20930° E")
        XCTAssertEqual(VideoFile.coordinates("+40.5-073.9/"), "40.50000° N, 73.90000° W")
        XCTAssertNil(VideoFile.coordinates("somewhere"))
        XCTAssertNil(VideoFile.coordinates("+95+200/"))
    }

    // MARK: Zoom

    func testVideosFillTheWindowAndCanStillBeShownAtActualSize() {
        var v = Viewport(imageSize: CGSize(width: 320, height: 180), viewSize: CGSize(width: 960, height: 700), enlarges: true)
        XCTAssertEqual(v.zoom, 3)
        XCTAssertTrue(v.isFit)
        XCTAssertFalse(v.canPan)
        XCTAssertGreaterThan(v.sliderValue, 0, "there is room to zoom out")
        v.toggleFit()
        XCTAssertEqual(v.zoom, 1)
        XCTAssertFalse(v.isFit)
        v.zoomOut()
        XCTAssertEqual(v.zoom, 1, "never below actual size")
        v.resize(to: CGSize(width: 640, height: 700))
        XCTAssertEqual(v.zoom, 1, "a chosen zoom stays")
        v.toggleFit()
        XCTAssertEqual(v.zoom, 2)
        v.setSliderValue(0)
        XCTAssertEqual(v.zoom, 1)
        // Larger than the window: the same as a picture.
        v = Viewport(imageSize: CGSize(width: 1920, height: 1080), viewSize: CGSize(width: 960, height: 700), enlarges: true)
        XCTAssertEqual(v.zoom, 0.5)
        XCTAssertEqual(v.sliderValue, 0)
    }
}
