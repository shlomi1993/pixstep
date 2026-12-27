import CoreGraphics
import CoreImage
import Foundation
import IOSurface
import ImageIO

/// High dynamic range: pictures with highlights brighter than plain white, for displays that can show them.
extension ImageDecoder {
    /// The same picture as `decode` gives, but with its highlights in full brightness. Nil if the file has none, or cannot be read.
    ///
    /// Core Image does this on the graphics processor. ImageIO can do it too, but takes several times as long.
    /// - Parameter maxPixel: As for `decode`, so that both versions have the same size.
    public static func decodeHDR(_ url: URL, page: Int = 0, maxPixel: Int?) -> Bitmap? {
        guard let opened = try? OpenedImage(url, page: page), opened.isHDR, canDecodeInFull(opened.storedSize) else { return nil }
        var image = CIImage(cgImageSource: opened.source, index: opened.index, options: [.expandToHDR: true, .applyOrientationProperty: true])
        guard !image.extent.isEmpty, !image.extent.isInfinite else { return nil }
        let scale = CGFloat(target(for: opened, maxPixel: maxPixel)) / max(image.extent.width, image.extent.height)
        if scale < 1 { image = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale), highQualityDownsample: true) }
        let area = CGRect(x: image.extent.minX, y: image.extent.minY, width: image.extent.width.rounded(), height: image.extent.height.rounded())
        return Bitmap(brightWidth: Int(area.width), height: Int(area.height)) { surface, space in
            let destination = CIRenderDestination(ioSurface: surface)
            destination.colorSpace = space
            destination.isClamped = false
            // Without clamping, the edge pixels blend with the emptiness around the picture.
            let task = try? renderer.startTask(toRender: image.clampedToExtent(), from: area, to: destination, at: .zero)
            return (try? task?.waitUntilCompleted()) != nil
        }
    }

    fileprivate static let renderer = CIContext(options: [
        .workingFormat: CIFormat.RGBAh, .workingColorSpace: CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3)!, .cacheIntermediates: false,
    ])
}

extension OpenedImage {
    /// Whether the file can hold highlights brighter than white. Only reads its header.
    var isHDR: Bool {
        guard !SupportedTypes.isRAW(typeIdentifier), !isAnimated else { return false }
        return hasGainMap || lazyColorSpace.map { CGColorSpaceUsesITUR_2100TF($0) || CGColorSpaceUsesExtendedRange($0) } ?? false
    }

    func highlights() -> Highlights { Highlights(source, index) }

    /// The picture's own color space, before it is reduced to the standard range.
    private var lazyColorSpace: CGColorSpace? {
        CGImageSourceCreateImageAtIndex(source, index, [kCGImageSourceShouldCache: false] as CFDictionary)?.colorSpace
    }

    /// Phones store a normal picture, along with a map of how much brighter each part of it is in reality.
    var hasGainMap: Bool {
        // One was Apple's own, the other is the standard, whose constant needs macOS 15.
        source.auxiliaryData(at: index).contains { $0 == kCGImageAuxiliaryDataTypeHDRGainMap as String || $0 == "kCGImageAuxiliaryDataTypeISOGainMap" }
    }
}

/// A tiny version of an HDR picture, to see whether two files show the same.
struct Highlights {
    private static let side = 24
    private var pixels = [Float](repeating: 0, count: side * side * 4)

    init(_ source: CGImageSource, _ index: Int) {
        let image = CIImage(cgImageSource: source, index: index, options: [.expandToHDR: true, .applyOrientationProperty: true])
        guard !image.extent.isEmpty, !image.extent.isInfinite else { return }
        let side = Self.side
        let square = image.transformed(
            by: CGAffineTransform(scaleX: CGFloat(side) / image.extent.width, y: CGFloat(side) / image.extent.height), highQualityDownsample: true)
        ImageDecoder.renderer.render(
            square.clampedToExtent(), toBitmap: &pixels, rowBytes: side * 16, bounds: CGRect(x: 0, y: 0, width: side, height: side), format: .RGBAf,
            colorSpace: CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3)!)
    }

    /// - Parameter turns: Clockwise.
    func isSame(as other: Highlights, afterQuarterTurns turns: Int) -> Bool {
        let last = Self.side - 1
        for row in 0...last {
            for column in 0...last {
                var (x, y) = (column, row)
                for _ in 0..<(((turns % 4) + 4) % 4) { (x, y) = (last - y, x) }
                for channel in 0..<3 {
                    let (old, new) = (pixels[(row * Self.side + column) * 4 + channel], other.pixels[(y * Self.side + x) * 4 + channel])
                    if abs(old - new) > max(0.1, old * 0.1) { return false }
                }
            }
        }
        return true
    }
}

extension CGImageSource {
    /// The kinds of extra data stored with a picture, such as depth and gain maps. Only reads the header.
    func auxiliaryData(at index: Int) -> [String] {
        let file = CGImageSourceCopyProperties(self, nil) as? [CFString: Any]
        let contents = file?[kCGImagePropertyFileContentsDictionary] as? [CFString: Any]
        let images = contents?[kCGImagePropertyImages] as? [[CFString: Any]] ?? []
        guard images.indices.contains(index) else { return [] }
        let found = images[index][kCGImagePropertyAuxiliaryData] as? [[CFString: Any]] ?? []
        return found.compactMap { $0[kCGImagePropertyAuxiliaryDataType] as? String }.sorted()
    }
}
