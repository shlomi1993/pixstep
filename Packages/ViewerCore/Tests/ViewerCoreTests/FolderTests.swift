import ViewerTestSupport
import XCTest

@testable import ViewerCore

final class FolderScannerTests: XCTestCase {
    private var fixtures: Fixtures!

    override func setUpWithError() throws { fixtures = try Fixtures() }
    override func tearDown() { fixtures.remove() }

    private func names() throws -> Set<String> { Set(try FolderScanner.scan(fixtures.folder).map(\.name)) }

    func testFindsPicturesAndIgnoresEverythingElse() throws {
        ["a.jpg", "b.JPEG", "c.PNG", "d.gif", "e.heic", "f.webp", "g.tif", "h.bmp", "i.ico", "j.cr2", "k.svg", "l.jfif"].forEach {
            fixtures.data($0, Data([1]))
        }
        ["notes.txt", "movie.mov", "doc.pdf", "archive.zip", "noextension", "jpg"].forEach { fixtures.data($0, Data([1])) }
        XCTAssertEqual(try names(), ["a.jpg", "b.JPEG", "c.PNG", "d.gif", "e.heic", "f.webp", "g.tif", "h.bmp", "i.ico", "j.cr2", "k.svg", "l.jfif"])
    }

    func testSkipsHiddenFiles() throws {
        fixtures.data("a.jpg", Data([1]))
        fixtures.data(".b.jpg", Data([1]))
        fixtures.data("._a.jpg", Data([1]))
        var hidden = fixtures.data("c.jpg", Data([1]))
        var values = URLResourceValues()
        values.isHidden = true
        try hidden.setResourceValues(values)
        XCTAssertEqual(try names(), ["a.jpg"])
        XCTAssertEqual(try FolderScanner.item(for: hidden).name, "c.jpg", "but one can be opened by name")
    }

    func testSkipsSubfoldersAndPackagesEvenWithPictureNames() throws {
        fixtures.data("a.jpg", Data([1]))
        for folder in ["sub", "folder.jpg", "Library.photoslibrary", "Thing.app"] {
            try FileManager.default.createDirectory(at: fixtures.url(folder), withIntermediateDirectories: true)
            fixtures.data("\(folder)/inside.jpg", Data([1]))
        }
        XCTAssertEqual(try names(), ["a.jpg"])
    }

    func testFollowsLinksToPicturesOnly() throws {
        let target = fixtures.data("a.jpg", Data([1, 2, 3]))
        let manager = FileManager.default
        try manager.createSymbolicLink(at: fixtures.url("link.jpg"), withDestinationURL: target)
        try manager.createSymbolicLink(at: fixtures.url("broken.jpg"), withDestinationURL: fixtures.url("missing.jpg"))
        try manager.createSymbolicLink(at: fixtures.url("folder.jpg"), withDestinationURL: manager.temporaryDirectory)
        XCTAssertEqual(try names(), ["a.jpg", "link.jpg"])
        XCTAssertEqual(try FolderScanner.item(for: fixtures.url("link.jpg")).size, 3, "attributes come from the target")
    }

    func testReadsAttributes() throws {
        let url = fixtures.data("a.png", Data(repeating: 0, count: 1234))
        let date = Date(timeIntervalSince1970: 1_500_000_000)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
        let item = try XCTUnwrap(FolderScanner.scan(fixtures.folder).first)
        XCTAssertEqual(item.size, 1234)
        XCTAssertEqual(item.modified, date)
        XCTAssertEqual(item.typeIdentifier, "public.png")
        XCTAssertNotNil(item.fileID)
        XCTAssertFalse(item.isDataless)
        XCTAssertEqual(item, try FolderScanner.item(for: url))
    }

    func testErrors() throws {
        XCTAssertThrowsError(try FolderScanner.scan(fixtures.url("missing"))) { XCTAssertEqual($0 as? FileAccessError, .notFound) }
        XCTAssertThrowsError(try FolderScanner.item(for: fixtures.url("missing.jpg"))) { XCTAssertEqual($0 as? FileAccessError, .notFound) }
        XCTAssertThrowsError(try FolderScanner.item(for: fixtures.folder)) { XCTAssertEqual($0 as? FileAccessError, .notFound) }
        let locked = fixtures.url("locked")
        try FileManager.default.createDirectory(at: locked, withIntermediateDirectories: true, attributes: [.posixPermissions: 0])
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: locked.path) }
        XCTAssertThrowsError(try FolderScanner.scan(locked)) { XCTAssertEqual($0 as? FileAccessError, .accessDenied) }
        XCTAssertEqual(FileAccessError(errno: EIO), .other(code: EIO))
    }

    func testHebrewAndDecomposedNamesMatchThePathTheyWereOpenedWith() throws {
        fixtures.data("תמונה א.jpg", Data([1]))
        fixtures.data("cafe\u{301}.jpg", Data([1]))
        var list = Playlist(items: try FolderScanner.scan(fixtures.folder), source: .folder(fixtures.folder))
        XCTAssertTrue(list.select(path: fixtures.url("תמונה א.jpg").path))
        XCTAssertTrue(list.select(path: fixtures.url("caf\u{e9}.jpg").path), "the composed spelling finds the same file")
    }

    func testRefreshingASelectionFollowsRenamesAndDropsDeletedFiles() throws {
        let urls = ["a.jpg", "b.jpg", "c.jpg"].map { fixtures.data($0, Data([1])) }
        let items = try urls.map(FolderScanner.item)
        try FileManager.default.moveItem(at: urls[0], to: fixtures.url("renamed.jpg"))
        try FileManager.default.removeItem(at: urls[1])
        fixtures.data("new.jpg", Data([1]))
        XCTAssertEqual(FolderScanner.refresh(items).map(\.name), ["renamed.jpg", "c.jpg"])
    }

    func testIsFolder() {
        XCTAssertTrue(FolderScanner.isFolder(fixtures.folder))
        XCTAssertFalse(FolderScanner.isFolder(fixtures.data("a.jpg", Data([1]))))
    }

    func testKinds() {
        XCTAssertTrue(SupportedTypes.isRAW("com.canon.cr2-raw-image"))
        XCTAssertFalse(SupportedTypes.isRAW("public.jpeg"))
        XCTAssertFalse(SupportedTypes.kindDescription(for: "public.jpeg").isEmpty)
        XCTAssertEqual(SupportedTypes.kindDescription(for: "no.such.type"), "no.such.type")
    }
}

final class FolderWatcherTests: XCTestCase {
    private var fixtures: Fixtures!

    override func setUpWithError() throws { fixtures = try Fixtures() }
    override func tearDown() { fixtures.remove() }

    private func expectChange(_ what: String, _ change: () throws -> Void) throws {
        let changed = expectation(description: what)
        changed.assertForOverFulfill = false
        // Events from preparing the fixtures may still be on their way. Wait for them to pass before watching.
        Thread.sleep(forTimeInterval: 0.3)
        let watcher = try XCTUnwrap(FolderWatcher(folders: [fixtures.folder], latency: 0.05) { changed.fulfill() })
        Thread.sleep(forTimeInterval: 0.2)
        try change()
        wait(for: [changed], timeout: 10)
        watcher.stop()
    }

    func testReportsNewFiles() throws { try expectChange("added") { fixtures.data("new.jpg", Data([1])) } }

    func testReportsRenames() throws {
        let url = fixtures.data("a.jpg", Data([1]))
        try expectChange("renamed") { try FileManager.default.moveItem(at: url, to: fixtures.url("b.jpg")) }
    }

    func testReportsDeletions() throws {
        let url = fixtures.data("a.jpg", Data([1]))
        try expectChange("deleted") { try FileManager.default.removeItem(at: url) }
    }

    func testReportsContentsChangedInPlace() throws {
        let url = fixtures.data("a.jpg", Data([1]))
        try expectChange("rewritten") {
            let handle = try FileHandle(forWritingTo: url)
            try handle.write(contentsOf: Data([9, 9, 9]))
            try handle.close()
        }
    }

    func testIgnoresChangesInSubfoldersAndAfterStopping() throws {
        try FileManager.default.createDirectory(at: fixtures.url("sub"), withIntermediateDirectories: true)
        Thread.sleep(forTimeInterval: 0.3)
        let unexpected = expectation(description: "no report")
        unexpected.isInverted = true
        let watcher = try XCTUnwrap(FolderWatcher(folders: [fixtures.folder], latency: 0.05) { unexpected.fulfill() })
        Thread.sleep(forTimeInterval: 0.2)
        fixtures.data("sub/deep.jpg", Data([1]))
        Thread.sleep(forTimeInterval: 0.4)
        watcher.stop()
        fixtures.data("late.jpg", Data([1]))
        wait(for: [unexpected], timeout: 0.5)
    }
}

/// Scanning and sorting must not be what the user waits for.
final class FolderPerformanceTests: XCTestCase {
    func testScanAndSortFiveThousandFiles() throws {
        let fixtures = try Fixtures()
        defer { fixtures.remove() }
        try fixtures.many(5000, width: 32, height: 24)
        var samples: [Double] = []
        measure {
            let start = Date()
            let items = SortEngine.sorted((try? FolderScanner.scan(fixtures.folder)) ?? [], by: PictureOrder(.name))
            samples.append(Date().timeIntervalSince(start) * 1000)
            XCTAssertEqual(items.count, 5000)
            XCTAssertEqual(items[1].name, "photo 2.jpg")
        }
        let median = samples.sorted()[samples.count / 2]
        print(String(format: "perf: scan and sort 5,000 files: median %.0f ms, worst %.0f ms", median, samples.max()!))
        // CI allows more time, because its virtual machines are slow and uneven.
        XCTAssertLessThan(median, 500 * (ProcessInfo.processInfo.environment["SPEED_SLACK"].flatMap(Double.init) ?? 1))
    }
}
