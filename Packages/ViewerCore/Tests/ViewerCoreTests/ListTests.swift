import XCTest

@testable import ViewerCore

private func item(_ path: String, id: UInt64? = nil, size: Int64 = 0, modified: Double = 0, created: Double = 0, type: String = "public.jpeg") -> ImageItem {
    ImageItem(
        url: URL(fileURLWithPath: path.hasPrefix("/") ? path : "/pics/" + path), fileID: id.map { FileID(device: 1, inode: $0) }, size: size,
        modified: Date(timeIntervalSince1970: modified), created: Date(timeIntervalSince1970: created), typeIdentifier: type)
}

final class SortEngineTests: XCTestCase {
    private func names(_ items: [ImageItem], _ key: SortKey, ascending: Bool = true, taken: [String: Date] = [:]) -> [String] {
        SortEngine.sorted(items, by: PictureOrder(key, ascending: ascending), datesTaken: taken).map(\.name)
    }

    func testNaturalOrderPutsImg2BeforeImg10() {
        XCTAssertEqual(names(["img10.jpg", "img2.jpg", "img1.jpg"].map { item($0) }, .name), ["img1.jpg", "img2.jpg", "img10.jpg"])
    }

    func testCaseDoesNotSeparateNames() {
        XCTAssertEqual(names(["b.jpg", "A.jpg", "C.jpg", "a2.jpg"].map { item($0) }, .name), ["A.jpg", "a2.jpg", "b.jpg", "C.jpg"])
    }

    func testHebrewNamesSortAlphabeticallyAndNaturally() {
        let hebrew = ["תמונה 10.jpg", "תמונה 2.jpg", "אבא.jpg", "גן.jpg", "בית.jpg"]
        XCTAssertEqual(names(hebrew.map { item($0) }, .name), ["אבא.jpg", "בית.jpg", "גן.jpg", "תמונה 2.jpg", "תמונה 10.jpg"])
    }

    func testMixedScriptsAndAccentsAreStable() {
        let mixed = ["été.jpg", "ete.jpg", "zoo.jpg", "שלום.jpg", "日本.jpg", "😀.jpg", "etf.jpg"].map { item($0) }
        let sorted = names(mixed, .name)
        XCTAssertEqual(sorted.filter { $0.first!.isASCII || $0.hasPrefix("é") }, ["ete.jpg", "été.jpg", "etf.jpg", "zoo.jpg"])
        for _ in 0..<5 { XCTAssertEqual(names(mixed.shuffled(), .name), sorted) }
    }

    func testDescendingReversesNames() {
        XCTAssertEqual(names(["1.jpg", "2.jpg", "10.jpg"].map { item($0) }, .name, ascending: false), ["10.jpg", "2.jpg", "1.jpg"])
    }

    func testDatesAndSize() {
        let items = [
            item("a.jpg", size: 30, modified: 3, created: 1), item("b.jpg", size: 10, modified: 1, created: 3),
            item("c.jpg", size: 20, modified: 2, created: 2),
        ]
        XCTAssertEqual(names(items, .dateModified), ["b.jpg", "c.jpg", "a.jpg"])
        XCTAssertEqual(names(items, .dateCreated), ["a.jpg", "c.jpg", "b.jpg"])
        XCTAssertEqual(names(items, .size, ascending: false), ["a.jpg", "c.jpg", "b.jpg"])
    }

    func testTiesUseTheNameInBothDirections() {
        let items = ["img10.jpg", "img2.jpg", "img1.jpg"].map { item($0, size: 5, modified: 7) }
        XCTAssertEqual(names(items, .size), ["img1.jpg", "img2.jpg", "img10.jpg"])
        XCTAssertEqual(names(items, .dateModified, ascending: false), ["img1.jpg", "img2.jpg", "img10.jpg"])
    }

    func testSameNameInDifferentFoldersUsesThePath() {
        let items = [item("/b/x.jpg"), item("/a/x.jpg")]
        XCTAssertEqual(SortEngine.sorted(items, by: PictureOrder()).map(\.url.path), ["/a/x.jpg", "/b/x.jpg"])
    }

    func testDateTakenFallsBackToDateModified() {
        let items = [item("a.jpg", modified: 100), item("b.jpg", modified: 50), item("c.jpg", modified: 1)]
        XCTAssertEqual(names(items, .dateTaken, taken: ["/pics/c.jpg": Date(timeIntervalSince1970: 75)]), ["b.jpg", "c.jpg", "a.jpg"])
    }

    func testKindGroupsTypes() {
        let items = [item("a.png", type: "public.png"), item("b.jpg"), item("c.png", type: "public.png"), item("d.jpg")]
        XCTAssertEqual(names(items, .kind), ["b.jpg", "d.jpg", "a.png", "c.png"])
    }
}

final class SortMemoryTests: XCTestCase {
    private var defaults: UserDefaults!
    private let suite = "SortMemoryTests"

    override func setUp() {
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() { defaults.removePersistentDomain(forName: suite) }

    func testRemembersPerFolderAndFallsBackToTheDefault() {
        let memory = SortMemory(defaults: defaults)
        let (a, b) = (URL(fileURLWithPath: "/a"), URL(fileURLWithPath: "/b|odd"))
        XCTAssertEqual(memory.order(for: a), PictureOrder(.name))
        memory.setOrder(PictureOrder(.size, ascending: false), for: a)
        memory.setOrder(PictureOrder(.kind), for: b)
        memory.defaultOrder = PictureOrder(.dateTaken)
        let reloaded = SortMemory(defaults: defaults)
        XCTAssertEqual(reloaded.order(for: a), PictureOrder(.size, ascending: false))
        XCTAssertEqual(reloaded.order(for: b), PictureOrder(.kind))
        XCTAssertEqual(reloaded.order(for: URL(fileURLWithPath: "/c")), PictureOrder(.dateTaken))
        memory.forgetFolders()
        XCTAssertEqual(memory.order(for: a), PictureOrder(.dateTaken))
    }

    func testKeepsOnlyTheMostRecentFolders() {
        let memory = SortMemory(defaults: defaults)
        for i in 0..<510 { memory.setOrder(PictureOrder(.size), for: URL(fileURLWithPath: "/f\(i)")) }
        XCTAssertEqual(memory.order(for: URL(fileURLWithPath: "/f0")).key, .name)
        XCTAssertEqual(memory.order(for: URL(fileURLWithPath: "/f509")).key, .size)
    }

    func testDamagedSettingsAreIgnored() {
        defaults.set("nonsense", forKey: "defaultSort")
        defaults.set(["bad|/a", "size,desc|/b"], forKey: "sortByFolder")
        let memory = SortMemory(defaults: defaults)
        XCTAssertEqual(memory.order(for: URL(fileURLWithPath: "/a")), PictureOrder())
        XCTAssertEqual(memory.order(for: URL(fileURLWithPath: "/b")), PictureOrder(.size, ascending: false))
    }
}

final class PlaylistTests: XCTestCase {
    private let folder = Playlist.Source.folder(URL(fileURLWithPath: "/pics"))

    private func list(_ names: [String], at index: Int = 0, wraps: Bool = true) -> Playlist {
        Playlist(items: names.enumerated().map { item($1, id: UInt64($0 + 1)) }, currentIndex: index, source: folder, wraps: wraps)
    }

    func testNextAndPreviousWrap() {
        var p = list(["a", "b", "c"], at: 2)
        XCTAssertTrue(p.move(.next))
        XCTAssertEqual(p.current?.name, "a")
        XCTAssertTrue(p.move(.previous))
        XCTAssertEqual(p.current?.name, "c")
        XCTAssertEqual(p.position, 3)
    }

    func testStopsAtTheEndsWithoutWrapping() {
        var p = list(["a", "b"], at: 1, wraps: false)
        XCTAssertFalse(p.canGoNext)
        XCTAssertFalse(p.move(.next))
        XCTAssertEqual(p.current?.name, "b")
        p.move(.previous)
        XCTAssertFalse(p.canGoPrevious)
        XCTAssertFalse(p.move(.previous))
    }

    func testFirstLastAndLargeOffsets() {
        var p = list(["a", "b", "c", "d"], at: 1)
        XCTAssertTrue(p.move(.last))
        XCTAssertEqual(p.current?.name, "d")
        XCTAssertFalse(p.move(.last))
        p.move(.first)
        p.move(by: 9)
        XCTAssertEqual(p.current?.name, "b")
        p.move(by: -6)
        XCTAssertEqual(p.current?.name, "d")
        p.wraps = false
        p.move(by: -100)
        XCTAssertEqual(p.current?.name, "a")
    }

    func testEmptyAndSingleLists() {
        var empty = list([])
        XCTAssertNil(empty.current)
        XCTAssertNil(empty.position)
        XCTAssertFalse(empty.move(.next))
        XCTAssertFalse(empty.move(.last))
        XCTAssertNil(empty.removeCurrent())
        XCTAssertFalse(empty.canGoNext)
        var one = list(["a"])
        XCTAssertFalse(one.canGoNext)
        XCTAssertFalse(one.move(.next))
        XCTAssertEqual(one.neighbors(ahead: 3, behind: 1), [])
    }

    func testRemovingTheCurrentPictureShowsTheNextOne() {
        var p = list(["a", "b", "c"], at: 1)
        XCTAssertEqual(p.removeCurrent()?.name, "b")
        XCTAssertEqual(p.current?.name, "c")
        p.removeCurrent()
        XCTAssertEqual(p.current?.name, "a", "wraps to the first")
        p.removeCurrent()
        XCTAssertNil(p.current)
        var stops = list(["a", "b"], at: 1, wraps: false)
        stops.removeCurrent()
        XCTAssertEqual(stops.current?.name, "a")
    }

    func testFilesAddedBeforeTheCurrentOneMoveItsPositionButNotThePicture() {
        var p = list(["b", "d"], at: 1)
        XCTAssertEqual(p.update(with: [item("a", id: 8), item("b", id: 1), item("c", id: 9), item("d", id: 2)]), .unchanged)
        XCTAssertEqual(p.current?.name, "d")
        XCTAssertEqual(p.position, 4)
    }

    func testRenamedPictureIsFollowed() {
        var p = list(["a", "b", "c"], at: 1)
        XCTAssertEqual(p.update(with: [item("a", id: 1), item("c", id: 3), item("z", id: 2)]), .refreshed)
        XCTAssertEqual(p.current?.name, "z")
        XCTAssertEqual(p.position, 3)
    }

    func testChangedContentsAreReported() {
        var p = list(["a", "b"], at: 0)
        XCTAssertEqual(p.update(with: [item("a", id: 1, size: 99), item("b", id: 2)]), .refreshed)
        XCTAssertEqual(p.current?.size, 99)
    }

    func testDeletedPictureIsReplacedByItsNextSurvivor() {
        var p = list(["a", "b", "c", "d"], at: 1)
        XCTAssertEqual(p.update(with: [item("a", id: 1), item("d", id: 4)]), .replaced, "b and c are both gone")
        XCTAssertEqual(p.current?.name, "d")
    }

    func testDeletedLastPictureFallsBackToThePreviousSurvivor() {
        var p = list(["a", "b", "c"], at: 2)
        p.update(with: [item("a", id: 1), item("b", id: 2)])
        XCTAssertEqual(p.current?.name, "b")
    }

    func testEverythingDeletedThenFilesComeBack() {
        var p = list(["a"])
        XCTAssertEqual(p.update(with: []), .replaced)
        XCTAssertNil(p.current)
        XCTAssertEqual(p.update(with: []), .unchanged)
        XCTAssertEqual(p.update(with: [item("n", id: 5)]), .replaced)
        XCTAssertEqual(p.current?.name, "n")
    }

    func testAllFilesReplacedKeepsThePositionInRange() {
        var p = list(["a", "b", "c"], at: 2)
        p.update(with: [item("x", id: 7), item("y", id: 8)])
        XCTAssertEqual(p.current?.name, "y")
    }

    func testResortingKeepsThePicture() {
        var p = list(["a", "b", "c"], at: 0)
        XCTAssertEqual(p.update(with: p.items.reversed()), .unchanged)
        XCTAssertEqual(p.current?.name, "a")
        XCTAssertEqual(p.position, 3)
    }

    func testReplaceKeepsOrderAndPosition() {
        var p = list(["a", "b", "c"], at: 2)
        p.replace(item("b", id: 9, size: 5))
        p.replace(item("unknown"))
        XCTAssertEqual(p.items.map(\.size), [0, 5, 0])
        XCTAssertEqual(p.position, 3)
    }

    func testSelectByPath() {
        var p = list(["a", "b"])
        XCTAssertTrue(p.select(path: "/pics/b"))
        XCTAssertEqual(p.position, 2)
        XCTAssertFalse(p.select(path: "/pics/none"))
    }

    func testNeighborsFavorTheDirectionOfTravel() {
        let p = list(["a", "b", "c", "d", "e", "f"], at: 0)
        XCTAssertEqual(p.neighbors(ahead: 3, behind: 1).map(\.name), ["b", "c", "d", "f"])
        XCTAssertEqual(p.neighbors(ahead: 2, behind: 1, movingForward: false).map(\.name), ["f", "e", "b"])
    }

    func testNeighborsNeverRepeatAndRespectTheEnds() {
        XCTAssertEqual(list(["a", "b"]).neighbors(ahead: 3, behind: 2).map(\.name), ["b"])
        XCTAssertEqual(list(["a", "b", "c"], at: 2, wraps: false).neighbors(ahead: 3, behind: 1).map(\.name), ["b"])
        XCTAssertEqual(list(["a", "b", "c"]).neighbors(ahead: 0, behind: 0), [])
    }
}

final class SlideshowSequenceTests: XCTestCase {
    /// Predictable, so shuffles can be checked.
    private struct Seeded: RandomNumberGenerator {
        var state: UInt64 = 42
        mutating func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return state
        }
    }

    private var random = Seeded()

    func testInOrderWithLoop() {
        var s = SlideshowSequence(count: 3, start: 1, using: &random)
        XCTAssertEqual(s.current, 1)
        XCTAssertEqual(s.upcoming, 2)
        XCTAssertEqual((0..<4).map { _ in s.advance(using: &random) }, [2, 0, 1, 2])
        XCTAssertEqual(s.upcoming, 0)
        XCTAssertEqual(s.goBack(), 1)
    }

    func testEndsWithoutLoop() {
        var s = SlideshowSequence(count: 2, start: 0, loops: false, using: &random)
        XCTAssertEqual(s.goBack(), 0, "stays at the start")
        XCTAssertEqual(s.advance(using: &random), 1)
        XCTAssertNil(s.upcoming)
        XCTAssertNil(s.advance(using: &random))
    }

    func testShuffleShowsEveryPictureOncePerRoundWithoutRepeatingAcrossRounds() {
        var s = SlideshowSequence(count: 20, start: 7, shuffled: true, using: &random)
        XCTAssertEqual(s.current, 7, "starts with the picture on screen")
        var shown = [7]
        for _ in 0..<59 { shown.append(s.advance(using: &random)!) }
        for round in 0..<3 { XCTAssertEqual(Set(shown[(round * 20)..<(round * 20 + 20)]).count, 20) }
        XCTAssertFalse(zip(shown, shown.dropFirst()).contains { $0 == $1 })
        XCTAssertNotEqual(Array(shown[0..<20]), Array(shown[20..<40]))
    }

    func testTogglingShuffleKeepsThePicture() {
        var s = SlideshowSequence(count: 10, start: 4, using: &random)
        s.setShuffled(true, using: &random)
        XCTAssertEqual(s.current, 4)
        XCTAssertNotEqual(s.order, Array(0..<10))
        s.setShuffled(false, using: &random)
        XCTAssertEqual(s.current, 4)
        XCTAssertEqual(s.advance(using: &random), 5)
    }

    func testEmptyShowAndSpeeds() {
        var s = SlideshowSequence(count: 0, start: 0, using: &random)
        XCTAssertNil(s.current)
        XCTAssertNil(s.advance(using: &random))
        XCTAssertNil(s.goBack())
        XCTAssertEqual(SlideshowSpeed.allCases.map(\.seconds), [10, 5, 3])
    }
}

final class ViewportTests: XCTestCase {
    private let view = CGSize(width: 1000, height: 500)

    func testFitShrinksButNeverEnlarges() {
        XCTAssertEqual(Viewport(imageSize: CGSize(width: 4000, height: 1000), viewSize: view).zoom, 0.25)
        XCTAssertEqual(Viewport(imageSize: CGSize(width: 100, height: 100), viewSize: view).zoom, 1)
        XCTAssertEqual(Viewport(imageSize: .zero, viewSize: view).zoom, 1)
    }

    func testZoomKeepsThePointUnderTheCursor() {
        var v = Viewport(imageSize: CGSize(width: 4000, height: 2000), viewSize: view)
        let anchor = CGPoint(x: 200, y: -100)
        func pictureX() -> CGFloat { (anchor.x - v.offset.x) / v.zoom }
        let before = pictureX()
        v.setZoom(1, anchor: anchor)
        XCTAssertEqual(pictureX(), before, accuracy: 0.001)
        XCTAssertFalse(v.isFit)
        v.setZoom(0.01)
        XCTAssertTrue(v.isFit, "cannot go below fit")
        XCTAssertEqual(v.offset, .zero)
        v.setZoom(1000)
        XCTAssertEqual(v.zoom, Viewport.maximumZoom)
    }

    func testPanStopsAtTheEdges() {
        var v = Viewport(imageSize: CGSize(width: 2000, height: 400), viewSize: view)
        XCTAssertFalse(v.canPan)
        v.pan(by: CGPoint(x: 50, y: 50))
        XCTAssertEqual(v.offset, .zero)
        v.setZoom(1)
        XCTAssertTrue(v.canPan)
        v.pan(by: CGPoint(x: 9999, y: 50))
        XCTAssertEqual(v.offset, CGPoint(x: 500, y: 0))
        XCTAssertEqual(v.visibleFraction.minX, 0, accuracy: 0.001)
        XCTAssertEqual(v.visibleFraction.width, 0.5, accuracy: 0.001)
    }

    func testResizeFollowsFitButKeepsAChosenZoom() {
        var v = Viewport(imageSize: CGSize(width: 2000, height: 1000), viewSize: view)
        v.resize(to: CGSize(width: 500, height: 500))
        XCTAssertEqual(v.zoom, 0.25)
        v.setZoom(1)
        v.resize(to: CGSize(width: 800, height: 500))
        XCTAssertEqual(v.zoom, 1)
        v.setZoom(0.3)
        v.resize(to: CGSize(width: 4000, height: 4000))
        XCTAssertTrue(v.isFit, "the window grew past the picture")
    }

    func testRotatingAFittedPictureRefits() {
        var v = Viewport(imageSize: CGSize(width: 2000, height: 1000), viewSize: view)
        v.setImageSize(CGSize(width: 1000, height: 2000))
        XCTAssertEqual(v.zoom, 0.25)
        XCTAssertEqual(v.imageFrame, CGRect(x: 375, y: 0, width: 250, height: 500))
    }

    func testToggleAndSteps() {
        var big = Viewport(imageSize: CGSize(width: 4000, height: 2000), viewSize: view)
        big.toggleFit()
        XCTAssertEqual(big.zoom, 1)
        big.toggleFit()
        XCTAssertTrue(big.isFit)
        big.zoomIn()
        XCTAssertEqual(big.zoom, 0.25 * Viewport.step)
        big.zoomOut()
        XCTAssertTrue(big.isFit)
        var small = Viewport(imageSize: CGSize(width: 10, height: 10), viewSize: view)
        small.toggleFit()
        XCTAssertEqual(small.zoom, 2)
    }

    func testSliderCoversTheWholeRange() {
        var v = Viewport(imageSize: CGSize(width: 4000, height: 2000), viewSize: view)
        XCTAssertEqual(v.sliderValue, 0, accuracy: 0.0001)
        v.setSliderValue(1)
        XCTAssertEqual(v.zoom, 16, accuracy: 0.0001)
        v.setSliderValue(0.5)
        XCTAssertEqual(v.zoom, 2, accuracy: 0.0001)
        XCTAssertEqual(v.sliderValue, 0.5, accuracy: 0.0001)
        v.setSliderValue(-1)
        XCTAssertTrue(v.isFit)
    }
}
