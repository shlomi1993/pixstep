import IOSurface
import ImageIO
import ViewerTestSupport
import XCTest

@testable import ViewerCore

final class OrientationTests: XCTestCase {
    func testQuarterTurns() {
        XCTAssertEqual(Orientation.up.rotated(quarterTurns: 1), .right)
        XCTAssertEqual(Orientation.up.rotated(quarterTurns: -1), .left)
        XCTAssertEqual(Orientation.right.rotated(quarterTurns: 2), .left)
        for orientation in Orientation.allCases {
            XCTAssertEqual(orientation.rotated(quarterTurns: 4), orientation)
            XCTAssertEqual(orientation.rotated(quarterTurns: 1).rotated(quarterTurns: -1), orientation)
            XCTAssertNotEqual(orientation.rotated(quarterTurns: 1).swapsAxes, orientation.swapsAxes)
        }
        XCTAssertEqual(Orientation(exif: nil), .up)
        XCTAssertEqual(Orientation(exif: 77), .up)
    }

    /// The transform of a rotated orientation must equal the original transform followed by a clockwise turn.
    func testTransformsAgreeWithRotation() {
        let size = CGSize(width: 40, height: 30)
        for orientation in Orientation.allCases {
            let shown = orientation.orientedSize(size)
            for point in [CGPoint(x: 0, y: 0), CGPoint(x: 40, y: 0), CGPoint(x: 7, y: 11)] {
                let once = point.applying(orientation.transform(storedSize: size))
                XCTAssertTrue(CGRect(origin: .zero, size: shown).insetBy(dx: -0.01, dy: -0.01).contains(once))
                let turned = point.applying(orientation.rotated(quarterTurns: 1).transform(storedSize: size))
                XCTAssertEqual(turned.x, shown.height - once.y, accuracy: 0.001)
                XCTAssertEqual(turned.y, once.x, accuracy: 0.001)
            }
        }
    }
}

final class ImageDecoderTests: XCTestCase {
    private var fixtures: Fixtures!
    private let decoder = ImageDecoder()

    override func setUpWithError() throws { fixtures = try Fixtures() }
    override func tearDown() { fixtures.remove() }

    func testEveryWritableFormat() throws {
        for (name, type) in [
            ("a.jpg", "public.jpeg"), ("a.png", "public.png"), ("a.gif", "com.compuserve.gif"), ("a.bmp", "com.microsoft.bmp"), ("a.tiff", "public.tiff"),
            ("a.heic", "public.heic"),
        ] {
            let image = try decoder.decode(fixtures.write(Fixtures.corners(width: 300, height: 200), name, type: type), maxPixel: 1000)
            XCTAssertEqual(image.pixelSize, CGSize(width: 300, height: 200), name)
            XCTAssertEqual(Fixtures.cornerLetters(image.cgImage), "RGYB", name)
            XCTAssertEqual(image.cgImage.bitsPerPixel, 32, name)
            XCTAssertFalse(image.isAnimated, name)
        }
    }

    func testEveryOrientationComesOutUpright() throws {
        let letters: [Int: String] = [1: "RGYB", 2: "GRBY", 3: "YBRG", 4: "BYGR", 5: "RBYG", 6: "BRGY", 7: "YGRB", 8: "GYBR"]
        for (value, expected) in letters {
            let url = fixtures.write(Fixtures.corners(width: 160, height: 80), "o\(value).jpg", orientation: value)
            let image = try decoder.decode(url, maxPixel: 1000)
            XCTAssertEqual(Fixtures.cornerLetters(image.cgImage), expected, "orientation \(value)")
            XCTAssertEqual(image.pixelSize, value >= 5 ? CGSize(width: 80, height: 160) : CGSize(width: 160, height: 80))
        }
    }

    func testLargePicturesAreReducedAndSlightlyLargerOnesAreNot() throws {
        let url = fixtures.write(Fixtures.scene(width: 1200, height: 800), "a.jpg")
        let reduced = try decoder.decode(url, maxPixel: 300)
        XCTAssertEqual(reduced.cgImage.width, 300)
        XCTAssertEqual(reduced.pixelSize.width, 1200)
        XCTAssertEqual(reduced.resolution, 0.25)
        XCTAssertEqual(try decoder.decode(url, maxPixel: 1000).resolution, 1)
        XCTAssertEqual(try decoder.decode(url, maxPixel: nil).resolution, 1)
    }

    func testUnusualPixelFormatsBecomeDisplayReady() throws {
        let gray = CGContext(data: nil, width: 40, height: 30, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)!
        gray.setFillColor(gray: 0.5, alpha: 1)
        gray.fill(CGRect(x: 0, y: 0, width: 40, height: 30))
        let deep = CGContext(
            data: nil, width: 40, height: 30, bitsPerComponent: 16, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.displayP3)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        deep.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 0.5))
        deep.fill(CGRect(x: 0, y: 0, width: 40, height: 30))
        for (name, image) in [("gray.png", gray.makeImage()!), ("deep.png", deep.makeImage()!)] {
            let result = try decoder.decode(fixtures.write(image, name, type: "public.png"), maxPixel: 100).cgImage
            XCTAssertEqual(result.bitsPerPixel, 32, name)
            XCTAssertEqual(result.colorSpace?.model, .rgb, name)
        }
    }

    func testKeepsTheEmbeddedColorProfile() throws {
        let url = fixtures.write(Fixtures.corners(width: 60, height: 40, colorSpace: CGColorSpace.displayP3), "p3.jpg")
        XCTAssertEqual(try decoder.decode(url, maxPixel: 100).cgImage.colorSpace?.isWideGamutRGB, true)
    }

    /// The window server and the exporter must see the same pixels, without a second copy.
    func testDisplayAndExportShareOneCopy() throws {
        let transparent = CGContext(
            data: nil, width: 30, height: 20, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        for (image, isOpaque) in [(Fixtures.corners(width: 301, height: 201), true), (transparent.makeImage()!, false)] {
            let bitmap = Bitmap(image)
            let surface = try XCTUnwrap(bitmap.contents as? IOSurface)
            XCTAssertEqual([surface.width, surface.height], [image.width, image.height])
            XCTAssertEqual(surface.baseAddress.load(fromByteOffset: 3, as: UInt8.self), isOpaque ? 255 : 0, "alpha as the window server sees it")
            XCTAssertEqual(bitmap.cgImage.alphaInfo, isOpaque ? .noneSkipFirst : .premultipliedFirst)
            XCTAssertNotNil(IOSurfaceCopyValue(unsafeBitCast(surface, to: IOSurfaceRef.self), kIOSurfaceColorSpace))
            XCTAssertGreaterThanOrEqual(bitmap.cost, image.width * image.height * 4)
        }
        // The pixels outlive everything but the image.
        let image = autoreleasepool { Bitmap(Fixtures.corners(width: 300, height: 200)).cgImage }
        XCTAssertEqual(Fixtures.cornerLetters(image), "RGYB")
    }

    /// Turning while decoding must move pixels, not blend them.
    func testOrientationIsAppliedPixelByPixel() throws {
        let width = 7, height = 5
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        let pixels = context.data!.bindMemory(to: UInt32.self, capacity: width * height)
        for i in 0..<(width * height) { pixels[i] = 0xFF00_0000 | UInt32(i * 7) << 16 | UInt32(255 - i * 5) << 8 | UInt32(i * 3) }
        for value in 1...8 {
            let orientation = Orientation(exif: UInt32(value))
            let bitmap = try XCTUnwrap(Bitmap(drawing: context.makeImage()!, orientation: orientation))
            let surface = try XCTUnwrap(bitmap.contents as? IOSurface)
            let transform = orientation.transform(storedSize: CGSize(width: width, height: height))
            for y in 0..<height {
                for x in 0..<width {
                    let to = CGPoint(x: Double(x) + 0.5, y: Double(y) + 0.5).applying(transform)
                    let found = surface.baseAddress.load(fromByteOffset: Int(to.y) * surface.bytesPerRow + Int(to.x) * 4, as: UInt32.self)
                    XCTAssertEqual(found, pixels[y * width + x], "orientation \(value) at \(x), \(y)")
                }
            }
        }
    }

    func testBadFilesGiveClearErrors() throws {
        func error(_ url: URL) -> DecodeError? {
            do { _ = try decoder.decode(url, maxPixel: 100) } catch { return error as? DecodeError }
            return nil
        }
        XCTAssertEqual(error(fixtures.data("empty.jpg", Data())), .emptyFile)
        XCTAssertEqual(error(fixtures.corrupt("bad.jpg")), .unreadable)
        XCTAssertEqual(error(fixtures.data("text.png", Data("hello".utf8))), .unreadable)
        XCTAssertEqual(error(fixtures.url("missing.jpg")), .missing)
        XCTAssertEqual(error(fixtures.svg("a.svg")), .unreadable, "no renderer was supplied")
        let locked = fixtures.small("locked.jpg")
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: locked.path)
        XCTAssertEqual(error(locked), .accessDenied)
    }

    func testTruncatedJPEGShowsWhatIsThere() throws {
        let image = try decoder.decode(fixtures.truncated("half.jpg"), maxPixel: 2000)
        XCTAssertEqual(image.pixelSize, CGSize(width: 800, height: 600))
    }

    func testWrongExtensionStillOpens() throws {
        XCTAssertEqual(
            try decoder.decode(fixtures.write(Fixtures.corners(width: 20, height: 20), "really-png.jpg", type: "public.png"), maxPixel: 100).typeIdentifier,
            "public.png")
    }

    func testIconsUseTheirLargestVersion() throws {
        let url = fixtures.url("app.ico")
        let destination = CGImageDestinationCreateWithURL(url as CFURL, "com.microsoft.ico" as CFString, 3, nil)!
        for side in [16, 128, 32] { CGImageDestinationAddImage(destination, Fixtures.corners(width: side, height: side), nil) }
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        XCTAssertEqual(try decoder.decode(url, maxPixel: 500).pixelSize.width, 128)
    }

    func testSVGUsesTheSuppliedRenderer() throws {
        let decoder = ImageDecoder { _, maxPixel in
            DecodedImage(cgImage: Fixtures.corners(width: maxPixel, height: 10), pixelSize: CGSize(width: maxPixel, height: 10))
        }
        XCTAssertEqual(try decoder.decode(fixtures.svg("a.svg"), maxPixel: 77).cgImage.width, 77)
    }

    func testEmbeddedPreview() throws {
        XCTAssertNil(decoder.embeddedPreview(fixtures.small("plain.jpg")))
        let url = fixtures.write(
            Fixtures.scene(width: 1600, height: 1200), "camera.jpg", properties: [kCGImageDestinationEmbedThumbnail: true])
        let preview = try XCTUnwrap(decoder.embeddedPreview(url))
        XCTAssertLessThan(preview.cgImage.width, 400)
        XCTAssertEqual(preview.pixelSize.width, 1600)
        XCTAssertNil(decoder.embeddedPreview(fixtures.corrupt("bad.jpg")))
    }

    func testAnimatedGIF() throws {
        let url = fixtures.animatedGIF("a.gif", frames: 5, delay: 0.07)
        XCTAssertTrue(try decoder.decode(url, maxPixel: 500).isAnimated)
        let frames = try XCTUnwrap(AnimationFrames(url: url))
        XCTAssertEqual(frames.info.delays.count, 5)
        XCTAssertEqual(frames.info.delays[0], 0.07, accuracy: 0.001)
        XCTAssertEqual(frames.info.loopCount, 0)
        XCTAssertEqual(frames.frame(4)?.cgImage.width, 120)
        XCTAssertNil(frames.frame(99))
        XCTAssertNil(AnimationFrames(url: fixtures.small("still.jpg")))
        XCTAssertEqual(AnimationInfo.effectiveDelay(0), 0.1)
        XCTAssertEqual(AnimationInfo.effectiveDelay(nil), 0.1)
        XCTAssertEqual(AnimationInfo.effectiveDelay(0.02), 0.02)
    }

    func testFullDecodeLimits() {
        XCTAssertTrue(ImageDecoder.canDecodeInFull(CGSize(width: 8000, height: 6000)))
        XCTAssertFalse(ImageDecoder.canDecodeInFull(CGSize(width: 9000, height: 10)))
        XCTAssertFalse(ImageDecoder.canDecodeInFull(CGSize(width: 8000, height: 8000)))
    }
}

final class RegionDecoderTests: XCTestCase {
    private var fixtures: Fixtures!

    override func setUpWithError() throws { fixtures = try Fixtures() }
    override func tearDown() { fixtures.remove() }

    func testFactors() {
        XCTAssertEqual(RegionDecoder.factor(forScale: 2), 1)
        XCTAssertEqual(RegionDecoder.factor(forScale: 0.51), 1)
        XCTAssertEqual(RegionDecoder.factor(forScale: 0.5), 2)
        XCTAssertEqual(RegionDecoder.factor(forScale: 0.2), 4)
        XCTAssertEqual(RegionDecoder.factor(forScale: 0.01), 8)
    }

    func testTilesCoverTheAreaNearestFirst() throws {
        let decoder = try XCTUnwrap(RegionDecoder(url: fixtures.write(Fixtures.corners(width: 3000, height: 2000), "a.jpg")))
        let all = decoder.tiles(covering: CGRect(x: -50, y: -50, width: 9000, height: 9000), factor: 1)
        XCTAssertEqual(all.count, 6)
        XCTAssertEqual(all.reduce(0) { $0 + decoder.frame(of: $1).width * decoder.frame(of: $1).height }, 6_000_000)
        XCTAssertEqual(all.first?.column, 1)
        XCTAssertEqual(decoder.tiles(covering: CGRect(x: 10, y: 10, width: 5, height: 5), factor: 1).count, 1)
        XCTAssertEqual(decoder.tiles(covering: CGRect(x: 5000, y: 0, width: 5, height: 5), factor: 1), [])
    }

    func testTilesShowTheRightPart() throws {
        for (name, type) in [("a.jpg", "public.jpeg"), ("a.png", "public.png")] {
            let decoder = try XCTUnwrap(RegionDecoder(url: fixtures.write(Fixtures.corners(width: 4096, height: 2048), name, type: type)))
            for factor in [1, 2] {
                let tiles = decoder.tiles(covering: CGRect(origin: .zero, size: decoder.storedSize), factor: factor)
                for tile in tiles {
                    let image = try XCTUnwrap(decoder.decode(tile)).cgImage
                    let frame = decoder.frame(of: tile)
                    XCTAssertEqual(image.width, Int(frame.width) / factor)
                    let color = Fixtures.color(of: image, x: 0.25, y: 0.25)
                    let isLeft = frame.minX + frame.width / 4 < 2048
                    let isTop = frame.minY + frame.height / 4 < 1024
                    XCTAssertEqual(color.red > 128, isLeft == isTop, "\(name) \(tile)")
                    XCTAssertEqual(color.blue > 128, isLeft && !isTop, "\(name) \(tile)")
                }
            }
        }
        XCTAssertNil(RegionDecoder(url: fixtures.corrupt("bad.jpg")))
    }
}

final class ImageCacheTests: XCTestCase {
    private func key(_ name: String) -> ImageItem.Version { ImageItem(url: URL(fileURLWithPath: "/\(name)")).version }
    private let image = DecodedImage(cgImage: Fixtures.corners(width: 100, height: 10), pixelSize: CGSize(width: 100, height: 10))

    func testDropsTheLeastRecentlyUsed() {
        let cache = ImageCache(costLimit: image.cost * 3)
        ["a", "b", "c"].forEach { cache.insert(.image(image), for: key($0)) }
        XCTAssertNotNil(cache.entry(for: key("a")), "using a makes b the oldest")
        cache.insert(.image(image), for: key("d"))
        XCTAssertFalse(cache.contains(key("b")))
        XCTAssertTrue(["a", "c", "d"].allSatisfy { cache.contains(key($0)) })
        XCTAssertEqual(cache.totalCost, image.cost * 3)
    }

    func testKeepsTheNewestEvenIfTooLargeAndReplacesCorrectly() {
        let cache = ImageCache(costLimit: 1)
        cache.insert(.image(image), for: key("a"))
        cache.insert(.image(image), for: key("b"))
        XCTAssertEqual(cache.count, 1)
        XCTAssertTrue(cache.contains(key("b")))
        cache.insert(.failure(.unreadable), for: key("b"))
        XCTAssertEqual(cache.totalCost, 0)
        cache.insert(.image(image), for: key("b"))
        cache.remove(key("b"))
        XCTAssertEqual(cache.totalCost, 0)
        cache.insert(.image(image), for: key("c"))
        cache.removeAll()
        XCTAssertEqual(cache.count, 0)
    }

    func testChangedFilesMiss() {
        let url = URL(fileURLWithPath: "/a")
        let cache = ImageCache(costLimit: 1 << 20)
        cache.insert(.image(image), for: ImageItem(url: url, size: 1).version)
        XCTAssertNil(cache.entry(for: ImageItem(url: url, size: 2).version))
        XCTAssertGreaterThanOrEqual(ImageCache.recommendedLimit, 256 << 20)
        XCTAssertLessThanOrEqual(ImageCache.recommendedLimit, 1 << 30)
    }
}

final class ImageLoaderTests: XCTestCase {
    /// A decoder that waits for permission, so tests control what is running and what is queued.
    private final class Gate: @unchecked Sendable {
        let semaphore = DispatchSemaphore(value: 0)
        let decoded = Locked<[String]>([])
        let started = Locked<[String]>([])
        let image = DecodedImage(cgImage: Fixtures.corners(width: 8, height: 8), pixelSize: CGSize(width: 8, height: 8))

        func decode(_ item: ImageItem) throws -> DecodedImage {
            started.withLock { $0.append(item.name) }
            semaphore.wait()
            decoded.withLock { $0.append(item.name) }
            if item.name.hasPrefix("bad") { throw DecodeError.unreadable }
            return image
        }

        func open(_ count: Int = 1000) { (0..<count).forEach { _ in semaphore.signal() } }

        func waitForStart(_ count: Int) {
            let limit = Date(timeIntervalSinceNow: 5)
            while started.withLock({ $0.count }) < count, Date() < limit { usleep(500) }
        }
    }

    private let gate = Gate()
    private func item(_ name: String, dataless: Bool = false) -> ImageItem { ImageItem(url: URL(fileURLWithPath: "/\(name)"), isDataless: dataless) }
    private func makeLoader(preview: ImageLoader.Preview? = nil) -> ImageLoader {
        ImageLoader(cache: ImageCache(costLimit: 1 << 20), prefetchWorkers: 1, preview: preview, decode: { [gate] in try gate.decode($0) })
    }

    func testLoadsThenHitsTheCache() {
        let loader = makeLoader()
        gate.open()
        for round in 0..<2 {
            let done = expectation(description: "round \(round)")
            loader.load(item("a")) { event in if case .finished(.success) = event { done.fulfill() } }
            wait(for: [done], timeout: 5)
        }
        XCTAssertEqual(gate.decoded.withLock { $0 }, ["a"])
        XCTAssertNotNil(loader.cached(item("a")))
    }

    func testADamagedFileIsPrefetchedOnceButTriedAgainWhenTheUserGoesToIt() {
        let loader = makeLoader()
        gate.open()
        for _ in 0..<2 {
            loader.prefetch([item("bad")], owner: 1)
            loader.waitUntilIdle()
        }
        XCTAssertEqual(gate.decoded.withLock { $0.count }, 1)
        XCTAssertNil(loader.cached(item("bad")))
        let done = expectation(description: "failed")
        loader.load(item("bad")) { event in if case .finished(.failure(.unreadable)) = event { done.fulfill() } }
        wait(for: [done], timeout: 5)
        XCTAssertEqual(gate.decoded.withLock { $0.count }, 2, "it may have been completed since")
    }

    func testPrefetchDropsWhatIsNoLongerWanted() {
        let loader = makeLoader()
        loader.prefetch(["a", "b", "c", "d"].map { item($0) }, owner: 1)
        gate.waitForStart(1)
        loader.prefetch(["d", "e"].map { item($0) }, owner: 1)
        gate.open()
        loader.waitUntilIdle()
        XCTAssertEqual(gate.decoded.withLock { $0 }, ["a", "d", "e"], "a had started; b and c were dropped")
        XCTAssertEqual(loader.pendingCount, 0)
    }

    func testTwoWindowsDoNotCancelEachOther() {
        let loader = makeLoader()
        loader.prefetch([item("x"), item("shared")], owner: 1)
        gate.waitForStart(1)
        loader.prefetch([item("shared"), item("y")], owner: 2)
        loader.prefetch([], owner: 1)
        gate.open()
        loader.waitUntilIdle()
        XCTAssertEqual(Set(gate.decoded.withLock { $0 }), ["x", "shared", "y"])
    }

    func testAPrefetchedPictureTheUserReachesJumpsTheQueue() {
        let loader = makeLoader()
        loader.prefetch(["a", "b", "c"].map { item($0) }, owner: 1)
        gate.waitForStart(1)
        let done = expectation(description: "c")
        loader.load(item("c")) { event in if case .finished = event { done.fulfill() } }
        gate.waitForStart(2)
        gate.open()
        wait(for: [done], timeout: 5)
        loader.waitUntilIdle()
        // The order they finish in is up to the scheduler.
        XCTAssertEqual(gate.started.withLock { $0 }, ["a", "c", "b"], "c overtook b and was decoded once")
    }

    func testHoldingAKeyDownSkipsPicturesThatHaveNotStarted() {
        let loader = makeLoader()
        var last: ImageLoader.Request?
        for i in 0..<50 {
            last?.cancel()
            last = loader.load(item("p\(i)")) { _ in }
            if i == 1 { gate.waitForStart(1) }
        }
        gate.open()
        loader.waitUntilIdle()
        let decoded = gate.decoded.withLock { $0 }
        XCTAssertLessThanOrEqual(decoded.count, 4)
        XCTAssertTrue(decoded.contains("p49"))
        XCTAssertEqual(loader.pendingCount, 0)
    }

    func testICloudFilesAreNotPrefetched() {
        let loader = makeLoader()
        gate.open()
        loader.prefetch([item("cloud", dataless: true), item("local")], owner: 1)
        loader.waitUntilIdle()
        XCTAssertEqual(gate.decoded.withLock { $0 }, ["local"])
    }

    /// A download can take minutes. Files that are on this Mac must not wait for it.
    func testICloudFilesDoNotHoldUpOthers() {
        let waiting = DispatchSemaphore(value: 0)
        let image = gate.image
        let loader = ImageLoader(cache: ImageCache(), callbackQueue: .global()) { item in
            if item.isDataless { waiting.wait() }
            return image
        }
        ["one", "two", "three"].forEach { loader.load(item($0, dataless: true)) { _ in } }
        let done = expectation(description: "the local file is shown")
        loader.load(item("local")) { _ in done.fulfill() }
        wait(for: [done], timeout: 5)
        (1...3).forEach { _ in waiting.signal() }
        loader.waitUntilIdle()
    }

    func testPreviewArrivesFirst() {
        let gate = gate
        let loader = makeLoader { _ in gate.image }
        gate.open()
        let events = Locked<[String]>([])
        let done = expectation(description: "done")
        loader.load(item("a")) { event in
            switch event {
            case .preview: events.withLock { $0.append("preview") }
            case .finished:
                events.withLock { $0.append("finished") }
                done.fulfill()
            }
        }
        wait(for: [done], timeout: 5)
        XCTAssertEqual(events.withLock { $0 }, ["preview", "finished"])
    }
}

final class RotationWriterTests: XCTestCase {
    private var fixtures: Fixtures!

    override func setUpWithError() throws { fixtures = try Fixtures() }
    override func tearDown() { fixtures.remove() }

    private func pixels(_ url: URL) -> Data {
        CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithURL(url as CFURL, nil)!, 0, nil)!.dataProvider!.data! as Data
    }

    func testRotatesEverySupportedFormatWithoutChangingPixels() throws {
        for (name, type) in [("a.jpg", "public.jpeg"), ("a.png", "public.png"), ("a.tiff", "public.tiff"), ("a.heic", "public.heic")] {
            XCTAssertTrue(RotationWriter.canSave(typeIdentifier: type))
            let url = fixtures.write(Fixtures.corners(width: 203, height: 101), name, type: type)
            let before = pixels(url)
            try RotationWriter.rotate(url, quarterTurns: 1)
            XCTAssertEqual(pixels(url), before, "\(name): stored pixels are identical")
            let image = try ImageDecoder().decode(url, maxPixel: 1000)
            XCTAssertEqual(image.pixelSize, CGSize(width: 101, height: 203), name)
            XCTAssertEqual(Fixtures.cornerLetters(image.cgImage), "BRGY", name)
            try RotationWriter.rotate(url, quarterTurns: -1)
            XCTAssertEqual(Fixtures.cornerLetters(try ImageDecoder().decode(url, maxPixel: 1000).cgImage), "RGYB", name)
        }
    }

    func testChangesOnlyTwoBytesWhenTheTagExists() throws {
        let url = fixtures.write(Fixtures.corners(width: 64, height: 32), "a.jpg", orientation: 6, taken: "2024:01:02 03:04:05")
        // ImageIO also writes the orientation to XMP on some systems; the short path needs a plain file.
        try XCTSkipIf(JPEGOrientationTag(Data(contentsOf: url)) == nil, "the fixture stores its orientation twice")
        let before = try Data(contentsOf: url)
        try RotationWriter.rotate(url, quarterTurns: 1)
        let after = try Data(contentsOf: url)
        XCTAssertEqual(before.count, after.count)
        XCTAssertLessThanOrEqual(zip(before, after).filter { $0 != $1 }.count, 2)
        XCTAssertNotNil(ImageMetadata.dateTaken(of: ImageItem(url: url, typeIdentifier: "public.jpeg")))
    }

    func testFindsTheTagInBothByteOrders() {
        func jpeg(_ tiff: [UInt8], extra: [UInt8] = []) -> Data {
            let body = Array("Exif\0\0".utf8) + tiff
            return Data([0xFF, 0xD8, 0xFF, 0xE1, 0, UInt8(body.count + 2)] + body + extra + [0xFF, 0xDA, 0, 2])
        }
        let big: [UInt8] = [0x4D, 0x4D, 0, 42, 0, 0, 0, 8, 0, 1, 0x01, 0x12, 0, 3, 0, 0, 0, 1, 0, 6, 0, 0, 0, 0, 0, 0]
        let little: [UInt8] = [0x49, 0x49, 42, 0, 8, 0, 0, 0, 1, 0, 0x12, 0x01, 3, 0, 1, 0, 0, 0, 6, 0, 0, 0, 0, 0, 0, 0]
        for (bytes, isBig) in [(big, true), (little, false)] {
            let data = jpeg(bytes)
            XCTAssertEqual(JPEGOrientationTag(data)?.bigEndian, isBig)
            let patched = RotationWriter.patchedJPEG(data, type: "public.jpeg", orientation: .down)!
            XCTAssertEqual(zip(data, patched).filter { $0 != $1 }.map(\.1), [3])
        }
        XCTAssertNil(JPEGOrientationTag(jpeg(Array(big.prefix(9)))), "cut short")
        XCTAssertNil(JPEGOrientationTag(jpeg([0, 0] + big.dropFirst(2))), "no byte order")
        XCTAssertNil(JPEGOrientationTag(Data([1, 2, 3])))
        let xmp = Array("http://ns.adobe.com/xap/1.0/\0<tiff:Orientation>6".utf8)
        XCTAssertNil(JPEGOrientationTag(jpeg(big, extra: [0xFF, 0xE1, 0, UInt8(xmp.count + 2)] + xmp)), "stored twice")
    }

    func testRefusesWhatItCannotDoSafely() throws {
        let gif = fixtures.animatedGIF("a.gif")
        let bytes = try Data(contentsOf: gif)
        XCTAssertThrowsError(try RotationWriter.rotate(gif, quarterTurns: 1)) { XCTAssertEqual($0 as? RotationError, .formatNotSupported) }
        XCTAssertEqual(try Data(contentsOf: gif), bytes)
        XCTAssertFalse(RotationWriter.canSave(typeIdentifier: "com.compuserve.gif"))

        let locked = fixtures.small("locked.jpg")
        try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: locked.path)
        XCTAssertThrowsError(try RotationWriter.rotate(locked, quarterTurns: 1)) { XCTAssertEqual($0 as? RotationError, .notWritable) }
        XCTAssertNoThrow(try RotationWriter.rotate(locked, quarterTurns: 4), "a full turn needs no write")
        XCTAssertThrowsError(try RotationWriter.rotate(fixtures.corrupt("bad.jpg"), quarterTurns: 1))
        XCTAssertFalse(try FileManager.default.contentsOfDirectory(atPath: fixtures.folder.path).contains { $0.hasSuffix(".tmp") })
    }

    /// ImageIO throws a C++ exception on some of these. It must arrive as an ordinary error.
    func testDamagedFilesNeverCrash() throws {
        let good = try Data(contentsOf: fixtures.write(Fixtures.scene(width: 200, height: 150), "good.jpg"))
        var state: UInt64 = 1
        func random(_ limit: Int) -> Int {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int(state >> 33) % limit
        }
        for _ in 0..<400 {
            var bytes = good
            for _ in 0...random(20) { bytes[random(min(bytes.count, 1500))] = UInt8(random(256)) }
            let url = fixtures.data("damaged.jpg", bytes)
            _ = try? RotationWriter.rotate(url, quarterTurns: 1)
            _ = try? ImageDecoder().decode(url, maxPixel: 100)
        }
        _ = try? RotationWriter.rotate(fixtures.truncated("half.jpg"), quarterTurns: 1)
    }

    func testKeepsAttributesAndLinks() throws {
        let url = fixtures.small("a.jpg")
        let created = Date(timeIntervalSince1970: 1_400_000_000)
        try FileManager.default.setAttributes([.creationDate: created, .posixPermissions: 0o640], ofItemAtPath: url.path)
        let link = fixtures.url("link.jpg")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: url)
        try RotationWriter.rotate(link, quarterTurns: 1)
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        XCTAssertEqual(attributes[.creationDate] as? Date, created)
        XCTAssertEqual(attributes[.posixPermissions] as? Int, 0o640)
        XCTAssertEqual(try FileManager.default.destinationOfSymbolicLink(atPath: link.path), url.path)
        XCTAssertEqual(try ImageDecoder().decode(link, maxPixel: 100).orientation, .right)
    }
}

final class MetadataAndExportTests: XCTestCase {
    private var fixtures: Fixtures!

    override func setUpWithError() throws { fixtures = try Fixtures() }
    override func tearDown() { fixtures.remove() }

    private func photo() -> URL {
        fixtures.write(
            Fixtures.scene(width: 1200, height: 800), "photo.jpg", orientation: 6,
            properties: [
                kCGImagePropertyDPIWidth: 300, kCGImagePropertyDPIHeight: 300,
                kCGImagePropertyExifDictionary: [
                    kCGImagePropertyExifDateTimeOriginal: "2024:07:31 18:05:09", kCGImagePropertyExifExposureTime: 0.004, kCGImagePropertyExifFNumber: 2.8,
                    kCGImagePropertyExifISOSpeedRatings: [400], kCGImagePropertyExifFocalLength: 35, kCGImagePropertyExifLensModel: "35mm",
                ] as [CFString: Any],
                kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFMake: "Canon", kCGImagePropertyTIFFModel: "Canon EOS R5"],
                kCGImagePropertyGPSDictionary: [
                    kCGImagePropertyGPSLatitude: 32.08, kCGImagePropertyGPSLatitudeRef: "N", kCGImagePropertyGPSLongitude: 34.78,
                    kCGImagePropertyGPSLongitudeRef: "E",
                ] as [CFString: Any],
            ])
    }

    func testReadsMetadata() throws {
        let info = ImageMetadata(item: try FolderScanner.item(for: photo()))
        XCTAssertEqual(info["Name"], "photo.jpg")
        XCTAssertEqual(info["Dimensions"], "800 × 1200 (1.0 MP)")
        XCTAssertEqual(info["Resolution"], "300 dpi")
        XCTAssertEqual(info["Camera"], "Canon EOS R5")
        XCTAssertEqual(info["Exposure"], "1/250 s")
        XCTAssertEqual(info["Aperture"], "f/2.8")
        XCTAssertEqual(info["ISO"], "400")
        XCTAssertEqual(info["Focal length"], "35 mm")
        XCTAssertEqual(info["Lens"], "35mm")
        XCTAssertEqual(info["Coordinates"], "32.08000° N, 34.78000° E")
        XCTAssertNotNil(info["Date taken"])
        XCTAssertNil(info["Nonsense"])
        XCTAssertEqual(ImageMetadata(item: try FolderScanner.item(for: fixtures.animatedGIF("a.gif", frames: 3)))["Frames"], "3")
        XCTAssertEqual(ImageMetadata(item: try FolderScanner.item(for: fixtures.corrupt("bad.jpg"))).sections.map(\.title), ["File"])
    }

    func testDates() throws {
        let parts = Calendar(identifier: .gregorian).dateComponents(
            [.year, .month, .day, .hour, .minute, .second], from: try XCTUnwrap(ImageMetadata.parseEXIFDate("2024:07:31 18:05:09")))
        XCTAssertEqual([parts.year, parts.month, parts.day, parts.hour, parts.minute, parts.second], [2024, 7, 31, 18, 5, 9])
        for bad in ["", "0000:00:00 00:00:00", "2024:13:01 00:00:00", "yesterday"] { XCTAssertNil(ImageMetadata.parseEXIFDate(bad), bad) }
    }

    func testDateTakenIndexReadsEachFileOnce() throws {
        fixtures.write(Fixtures.corners(width: 20, height: 20), "a.jpg", taken: "2020:01:01 10:00:00")
        fixtures.small("b.jpg")
        let items = try FolderScanner.scan(fixtures.folder)
        let index = DateTakenIndex()
        let first = index.dates(for: items)
        XCTAssertEqual(Array(first.keys), [fixtures.url("a.jpg").path])
        try FileManager.default.removeItem(at: fixtures.url("a.jpg"))
        XCTAssertEqual(index.dates(for: items), first, "answered from memory")
    }

    func testExportsEveryFormat() throws {
        let source = photo()
        let image = try ImageDecoder().decode(source, maxPixel: nil)
        for format in ExportFormat.allCases {
            let url = fixtures.url("out.\(format.fileExtension)")
            try ImageExporter.export(image, metadataFrom: source, quarterTurns: 1, as: format, quality: 0.8, to: url)
            let result = try ImageDecoder().decode(url, maxPixel: nil)
            XCTAssertEqual(result.typeIdentifier, format.typeIdentifier)
            XCTAssertEqual(result.pixelSize, CGSize(width: 1200, height: 800), "\(format): turned once more, and upright")
            XCTAssertEqual(result.orientation, .up)
            XCTAssertFalse(format.title.isEmpty)
        }
        XCTAssertEqual(ImageMetadata(item: try FolderScanner.item(for: fixtures.url("out.jpg")))["Camera"], "Canon EOS R5")
        XCTAssertThrowsError(
            try ImageExporter.export(image, metadataFrom: nil, quarterTurns: 0, as: .png, quality: 1, to: URL(fileURLWithPath: "/no/such/folder/x.png")))
    }

    func testCopyKeepsTheBytesOrOnlyTurnsTheCopy() throws {
        let source = fixtures.write(Fixtures.corners(width: 80, height: 40), "a.jpg", orientation: 1)
        let original = try Data(contentsOf: source)
        XCTAssertTrue(try ImageExporter.copy(source, to: fixtures.url("same.jpg"), quarterTurns: 4))
        XCTAssertEqual(try Data(contentsOf: fixtures.url("same.jpg")), original)
        // Replaces a file that is already there.
        XCTAssertTrue(try ImageExporter.copy(source, to: fixtures.url("same.jpg"), quarterTurns: 1))
        XCTAssertEqual(Fixtures.cornerLetters(try ImageDecoder().decode(fixtures.url("same.jpg"), maxPixel: nil).cgImage), "BRGY")
        XCTAssertEqual(try Data(contentsOf: source), original)
        XCTAssertFalse(try ImageExporter.copy(fixtures.animatedGIF("a.gif"), to: fixtures.url("b.gif"), quarterTurns: 1), "GIF has nowhere to store it")
        XCTAssertTrue(FileManager.default.fileExists(atPath: fixtures.url("b.gif").path))
        // A link becomes a real file.
        try FileManager.default.createSymbolicLink(at: fixtures.url("link.jpg"), withDestinationURL: source)
        try ImageExporter.copy(fixtures.url("link.jpg"), to: fixtures.url("real.jpg"), quarterTurns: 0)
        XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: fixtures.url("real.jpg").path)[.type] as? FileAttributeType, .typeRegular)
    }

    func testAFailedCopyOrExportLeavesTheTargetAlone() throws {
        let target = fixtures.data("target.jpg", Data("precious".utf8))
        XCTAssertThrowsError(try ImageExporter.copy(fixtures.url("missing.jpg"), to: target, quarterTurns: 0))
        XCTAssertEqual(try Data(contentsOf: target), Data("precious".utf8))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: fixtures.folder.path), ["target.jpg"], "nothing left behind")
    }

    func testSameFileIsRecognizedUnderAnotherName() throws {
        let a = fixtures.small("a.jpg")
        fixtures.small("b.jpg")
        XCTAssertTrue(ImageExporter.isSameFile(a, a))
        XCTAssertFalse(ImageExporter.isSameFile(a, fixtures.url("b.jpg")))
        XCTAssertFalse(ImageExporter.isSameFile(a, fixtures.url("missing.jpg")))
        try FileManager.default.createSymbolicLink(at: fixtures.url("link.jpg"), withDestinationURL: a)
        XCTAssertTrue(ImageExporter.isSameFile(a, fixtures.url("link.jpg")))
        let isCaseSensitive = try fixtures.folder.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey]).volumeSupportsCaseSensitiveNames ?? false
        if !isCaseSensitive { XCTAssertTrue(ImageExporter.isSameFile(a, fixtures.url("A.JPG"))) }
    }

    func testRotationAndTransparency() throws {
        let corners = Fixtures.corners(width: 80, height: 40)
        XCTAssertEqual(Fixtures.cornerLetters(try XCTUnwrap(ImageExporter.render(corners, quarterTurns: 1))), "BRGY")
        XCTAssertEqual(Fixtures.cornerLetters(try XCTUnwrap(ImageExporter.render(corners, quarterTurns: -1))), "GYBR")
        XCTAssertEqual(Fixtures.cornerLetters(try XCTUnwrap(ImageExporter.render(corners, quarterTurns: 2))), "YBRG")
        let clear = CGContext(
            data: nil, width: 10, height: 10, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!.makeImage()!
        let flattened = try XCTUnwrap(ImageExporter.render(clear, quarterTurns: 0, keepsAlpha: false))
        XCTAssertGreaterThan(Fixtures.color(of: flattened, x: 0.5, y: 0.5).red, 250, "white, not black")
    }
}
