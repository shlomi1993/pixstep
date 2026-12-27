import CoreGraphics
import Foundation

extension Fixtures {
    /// One image in a TIFF file. ImageIO can write several pages, but none of the variations that scanners produce.
    public struct TIFFPage {
        let image: CGImage
        var orientation: Int?
        var isReducedCopy = false
        var xmp: String?

        public init(_ image: CGImage, orientation: Int? = nil, isReducedCopy: Bool = false, xmp: String? = nil) {
            self.image = image
            self.orientation = orientation
            self.isReducedCopy = isReducedCopy
            self.xmp = xmp
        }

        /// The colored corners in a size of its own, so that tests can tell the pages apart.
        public init(width: Int, height: Int, orientation: Int? = nil, isReducedCopy: Bool = false, xmp: String? = nil) {
            self.init(Fixtures.corners(width: width, height: height), orientation: orientation, isReducedCopy: isReducedCopy, xmp: xmp)
        }
    }

    /// Writes an uncompressed RGB file, byte by byte.
    @discardableResult
    public func tiff(_ name: String, _ pages: [TIFFPage], bigEndian: Bool = false) -> URL {
        func bytes(_ value: Int, _ size: Int) -> [UInt8] {
            let little = (0..<size).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) }
            return bigEndian ? little.reversed() : little
        }
        var file: [UInt8] = (bigEndian ? [0x4D, 0x4D] : [0x49, 0x49]) + bytes(42, 2) + bytes(0, 4)
        var pointer = 4
        for page in pages {
            let (width, height) = (page.image.width, page.image.height)
            let pixels = file.count
            file += Self.rgb(page.image)
            let depths = file.count
            file += [8, 8, 8].flatMap { bytes($0, 2) }
            let xmp = file.count
            file += Array((page.xmp ?? "").utf8)
            if file.count % 2 != 0 { file.append(0) }

            // Tag, type (3 is 16 bits, 4 is 32 bits), number of values, and the value or its offset.
            var tags: [(Int, Int, Int, Int)] = [
                (256, 4, 1, width), (257, 4, 1, height), (258, 3, 3, depths), (259, 3, 1, 1), (262, 3, 1, 2), (273, 4, 1, pixels), (277, 3, 1, 3),
                (278, 4, 1, height), (279, 4, 1, width * height * 3),
            ]
            if page.isReducedCopy { tags.append((254, 4, 1, 1)) }
            if let orientation = page.orientation { tags.append((274, 3, 1, orientation)) }
            if let text = page.xmp { tags.append((700, 1, text.utf8.count, xmp)) }
            file.replaceSubrange(pointer..<pointer + 4, with: bytes(file.count, 4))
            file += bytes(tags.count, 2)
            for (tag, type, count, value) in tags.sorted(by: { $0.0 < $1.0 }) {
                file += bytes(tag, 2) + bytes(type, 2) + bytes(count, 4) + (type == 3 && count == 1 ? bytes(value, 2) + [0, 0] : bytes(value, 4))
            }
            pointer = file.count
            file += bytes(0, 4)
        }
        return data(name, Data(file))
    }

    private static func rgb(_ image: CGImage) -> [UInt8] {
        var pixels = [UInt8](repeating: 0, count: image.width * image.height * 4)
        pixels.withUnsafeMutableBytes { memory in
            let context = CGContext(
                data: memory.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        }
        return stride(from: 0, to: pixels.count, by: 4).flatMap { pixels[$0..<$0 + 3] }
    }
}
