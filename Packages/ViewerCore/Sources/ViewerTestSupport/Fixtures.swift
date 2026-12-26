import CoreGraphics
import Foundation
import ImageIO

/// A temporary folder of generated pictures. Delete it with `remove()`.
public final class Fixtures {
    public let folder: URL

    public init(name: String = "Pictures", in parent: URL = FileManager.default.temporaryDirectory) throws {
        folder = parent.appendingPathComponent("PixstepTests-\(UUID().uuidString)/\(name)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    public func remove() { try? FileManager.default.removeItem(at: folder.deletingLastPathComponent()) }

    public func url(_ name: String) -> URL { folder.appendingPathComponent(name) }

    // MARK: Pictures

    /// Four colored corners, so that every rotation and mirroring looks different.
    /// Top left red, top right green, bottom left blue, bottom right yellow.
    public static func corners(width: Int, height: Int, colorSpace: CFString = CGColorSpace.sRGB) -> CGImage {
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: colorSpace)!,
            bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        let (w, h) = (CGFloat(width) / 2, CGFloat(height) / 2)
        for (x, y, color) in [
            (0, h, CGColor(red: 1, green: 0, blue: 0, alpha: 1)), (w, h, CGColor(red: 0, green: 1, blue: 0, alpha: 1)),
            (0, 0, CGColor(red: 0, green: 0, blue: 1, alpha: 1)), (w, 0, CGColor(red: 1, green: 1, blue: 0, alpha: 1)),
        ] {
            context.setFillColor(color)
            context.fill(CGRect(x: x, y: y, width: w.rounded(.up), height: h.rounded(.up)))
        }
        return context.makeImage()!
    }

    /// Something that looks a little like a photo and compresses like one. The seed changes the colors and shapes.
    public static func scene(width: Int, height: Int, seed: Int = 0) -> CGImage {
        let context = CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        let (w, h) = (CGFloat(width), CGFloat(height))
        var state = UInt64(truncatingIfNeeded: seed) &* 2_654_435_761 &+ 12345
        func random() -> CGFloat {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return CGFloat(state >> 40) / CGFloat(1 << 24)
        }
        func color(_ hue: CGFloat, _ brightness: CGFloat, _ alpha: CGFloat = 1) -> CGColor {
            func channel(_ shift: CGFloat) -> CGFloat { brightness * (0.6 + 0.4 * cos(2 * .pi * (hue + shift))) }
            return CGColor(srgbRed: channel(0), green: channel(0.33), blue: channel(0.67), alpha: alpha)
        }
        let hue = random()
        let sky = CGGradient(colorsSpace: nil, colors: [color(hue, 1), color(hue + 0.25, 0.75)] as CFArray, locations: nil)!
        context.drawLinearGradient(
            sky, start: CGPoint(x: 0, y: h * 0.3), end: CGPoint(x: w * 0.3, y: h), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        context.setFillColor(CGColor(srgbRed: 1, green: 0.97, blue: 0.85, alpha: 0.95))
        let sun = min(w, h) * 0.12
        context.fillEllipse(in: CGRect(x: w * (0.15 + 0.7 * random()), y: h * 0.68, width: sun, height: sun))
        for layer in 0..<5 {
            let base = h * (0.52 - 0.1 * CGFloat(layer))
            context.setFillColor(color(hue + 0.45 + 0.03 * CGFloat(layer), 0.75 - 0.13 * CGFloat(layer)))
            context.move(to: .zero)
            let (phase, waves) = (random() * 6, 1.5 + random() * 2.5)
            for step in 0...60 {
                let x = CGFloat(step) / 60
                context.addLine(to: CGPoint(x: x * w, y: base + h * 0.07 * sin(phase + x * waves * 2 * .pi) + h * 0.025 * sin(phase * 3 + x * 23)))
            }
            context.addLine(to: CGPoint(x: w, y: 0))
            context.fillPath()
        }
        return context.makeImage()!
    }

    // MARK: Files

    @discardableResult
    public func write(
        _ image: CGImage, _ name: String, type: String = "public.jpeg", orientation: Int? = nil, taken: String? = nil, properties extra: [CFString: Any] = [:]
    ) -> URL {
        let url = url(name)
        let destination = CGImageDestinationCreateWithURL(url as CFURL, type as CFString, 1, nil)!
        var properties: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: 0.85]
        if let orientation { properties[kCGImagePropertyOrientation] = orientation }
        if let taken { properties[kCGImagePropertyExifDictionary] = [kCGImagePropertyExifDateTimeOriginal: taken] }
        properties.merge(extra) { $1 }
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        precondition(CGImageDestinationFinalize(destination), "could not write \(name)")
        return url
    }

    @discardableResult
    public func small(_ name: String, width: Int = 64, height: Int = 48) -> URL { write(Self.corners(width: width, height: height), name) }

    @discardableResult
    public func animatedGIF(_ name: String, frames: Int = 4, delay: Double = 0.05, width: Int = 120, height: Int = 90) -> URL {
        let url = url(name)
        let destination = CGImageDestinationCreateWithURL(url as CFURL, "com.compuserve.gif" as CFString, frames, nil)!
        CGImageDestinationSetProperties(destination, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        for frame in 0..<frames {
            let properties = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFUnclampedDelayTime: delay]] as CFDictionary
            CGImageDestinationAddImage(destination, Self.scene(width: width, height: height, seed: frame), properties)
        }
        precondition(CGImageDestinationFinalize(destination))
        return url
    }

    @discardableResult
    public func data(_ name: String, _ bytes: Data) -> URL {
        let url = url(name)
        try! bytes.write(to: url)
        return url
    }

    @discardableResult
    public func svg(_ name: String) -> URL {
        data(
            name,
            Data(
                """
                <svg xmlns="http://www.w3.org/2000/svg" width="200" height="100" viewBox="0 0 200 100">
                <rect width="200" height="100" fill="#2563eb"/><circle cx="100" cy="50" r="40" fill="#fbbf24"/></svg>
                """.utf8))
    }

    /// A JPEG header followed by noise.
    @discardableResult
    public func corrupt(_ name: String) -> URL { data(name, Data([0xFF, 0xD8, 0xFF, 0xE0]) + Data((0..<2000).map { UInt8(truncatingIfNeeded: $0 &* 37) })) }

    /// The first part of a valid JPEG, as left by an interrupted copy.
    @discardableResult
    public func truncated(_ name: String) throws -> URL {
        let whole = write(Self.scene(width: 800, height: 600), name)
        let bytes = try Data(contentsOf: whole)
        return data(name, bytes.prefix(bytes.count / 2))
    }

    /// Many small files with the same contents. Cloning makes this fast even for thousands.
    @discardableResult
    public func many(_ count: Int, prefix: String = "photo ", width: Int = 1600, height: Int = 1200, variants: Int = 8) throws -> [URL] {
        let masters = (0..<variants).map { write(Self.scene(width: width, height: height, seed: $0), ".master\($0).jpg") }
        let urls = (1...count).map { url("\(prefix)\($0).jpg") }
        for (index, url) in urls.enumerated() { try FileManager.default.copyItem(at: masters[index % variants], to: url) }
        masters.forEach { try? FileManager.default.removeItem(at: $0) }
        return urls
    }

    // MARK: Reading pixels

    /// The color at a position given from 0 to 1, measured from the top left.
    public static func color(of image: CGImage, x: Double, y: Double) -> (red: Int, green: Int, blue: Int) {
        var pixel = [UInt8](repeating: 0, count: 4)
        let context = CGContext(
            data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.interpolationQuality = .none
        let (w, h) = (Double(image.width), Double(image.height))
        context.draw(image, in: CGRect(x: -(x * w).rounded(.down), y: -((1 - y) * h).rounded(.down), width: w, height: h))
        return (Int(pixel[0]), Int(pixel[1]), Int(pixel[2]))
    }

    /// The corner colors, clockwise from the top left, as letters: R, G, B or Y.
    public static func cornerLetters(_ image: CGImage) -> String {
        [(0.2, 0.2), (0.8, 0.2), (0.8, 0.8), (0.2, 0.8)].map { x, y in
            let c = color(of: image, x: x, y: y)
            switch (c.red > 128, c.green > 128, c.blue > 128) {
            case (true, false, false): return "R"
            case (false, true, false): return "G"
            case (false, false, true): return "B"
            case (true, true, false): return "Y"
            default: return "?"
            }
        }.joined()
    }
}
