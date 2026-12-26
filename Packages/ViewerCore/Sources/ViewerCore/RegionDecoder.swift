import CoreGraphics
import Foundation
import ImageIO

/// Decodes parts of a very large picture without ever holding all of it in memory.
///
/// Works in stored pixels, before orientation is applied. ImageIO decodes only the blocks a cropped image needs,
/// as long as the crop happens before drawing.
public final class RegionDecoder: @unchecked Sendable {
    public struct Tile: Hashable, Sendable {
        /// 1, 2, 4 or 8: how many stored pixels one tile pixel covers on each axis.
        public let factor: Int
        public let column: Int
        public let row: Int
    }

    /// Pixels on each side of a tile.
    public static let tileSize = 1024

    public let storedSize: CGSize
    public let orientation: Orientation
    private let opened: OpenedImage
    private let reduced = Locked<[Int: CGImage]>([:])

    public init?(url: URL) {
        guard let opened = try? OpenedImage(url), opened.storedSize != .zero else { return nil }
        self.opened = opened
        storedSize = opened.storedSize
        orientation = opened.orientation
    }

    /// The coarsest factor that still has at least one tile pixel per screen pixel.
    /// - Parameter scale: Screen pixels per stored pixel.
    public static func factor(forScale scale: CGFloat) -> Int {
        [8, 4, 2].first { 1 / CGFloat($0) >= scale } ?? 1
    }

    /// The area a tile covers, in stored pixels.
    public func frame(of tile: Tile) -> CGRect {
        let side = CGFloat(Self.tileSize * tile.factor)
        return CGRect(x: CGFloat(tile.column) * side, y: CGFloat(tile.row) * side, width: side, height: side)
            .intersection(CGRect(origin: .zero, size: storedSize))
    }

    /// The tiles that cover an area, nearest to its center first.
    public func tiles(covering area: CGRect, factor: Int) -> [Tile] {
        let area = area.intersection(CGRect(origin: .zero, size: storedSize))
        guard !area.isNull, area.width > 0, area.height > 0 else { return [] }
        let side = CGFloat(Self.tileSize * factor)
        let columns = Int(area.minX / side)...Int((area.maxX - 0.001) / side)
        let rows = Int(area.minY / side)...Int((area.maxY - 0.001) / side)
        let tiles = rows.flatMap { row in columns.map { Tile(factor: factor, column: $0, row: row) } }
        func distance(_ tile: Tile) -> CGFloat {
            let frame = frame(of: tile)
            return hypot(frame.midX - area.midX, frame.midY - area.midY)
        }
        return tiles.sorted { distance($0) < distance($1) }
    }

    public func decode(_ tile: Tile) -> CGImage? {
        let area = frame(of: tile)
        guard !area.isNull, let image = image(factor: tile.factor) else { return nil }
        // ImageIO rounds the reduced size, so use the size it really returned.
        let scaleX = CGFloat(image.width) / storedSize.width
        let scaleY = CGFloat(image.height) / storedSize.height
        let crop = CGRect(x: area.minX * scaleX, y: area.minY * scaleY, width: area.width * scaleX, height: area.height * scaleY).integral
        guard let part = image.cropping(to: crop) else { return nil }
        let space = image.colorSpace?.model == .rgb && image.colorSpace?.supportsOutput == true ? image.colorSpace! : CGColorSpace(name: CGColorSpace.sRGB)!
        let width = max(1, Int((area.width / CGFloat(tile.factor)).rounded()))
        let height = max(1, Int((area.height / CGFloat(tile.factor)).rounded()))
        guard
            let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        context.interpolationQuality = tile.factor == 1 ? .none : .medium
        context.draw(part, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }

    /// A lazy image: pixels are decoded only when part of it is drawn.
    private func image(factor: Int) -> CGImage? {
        reduced.withLock { cache in
            if let known = cache[factor] { return known }
            var options: [CFString: Any] = [kCGImageSourceShouldCache: false]
            if factor > 1 { options[kCGImageSourceSubsampleFactor] = factor }
            let image = CGImageSourceCreateImageAtIndex(opened.source, opened.index, options as CFDictionary)
            cache[factor] = image
            return image
        }
    }
}
