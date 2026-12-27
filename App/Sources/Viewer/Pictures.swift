import AppKit
import ViewerCore

/// The loader for pictures and first frames of videos, shared by all windows, so that they also share one memory limit.
enum Pictures {
    static let decoder = ImageDecoder(renderVector: renderSVG)

    static let loader = ImageLoader(
        // A stand-in is only worth it where decoding takes noticeably long.
        preview: { item in
            !item.isVideo && item.size > 12_000_000 || SupportedTypes.isRAW(item.typeIdentifier) ? decoder.embeddedPreview(item.url, page: item.page) : nil
        },
        decode: { item in
            let size = displayPixels.withLock { $0 }
            return item.isVideo ? try VideoFile.firstFrame(item.url, maxPixel: size) : try decoder.decode(item.url, page: item.page, maxPixel: size)
        })

    /// The longest side of the largest attached display. Pictures are decoded to about this size.
    private static let displayPixels = Locked<Int>(3456)

    @MainActor static func updateDisplaySize() {
        let longest = NSScreen.screens.map { max($0.frame.width, $0.frame.height) * $0.backingScaleFactor }.max() ?? 3456
        displayPixels.withLock { $0 = min(max(Int(longest), 1920), 6016) }
    }

    /// NSImage can draw SVG files, ImageIO cannot.
    private static let renderSVG: ImageDecoder.VectorRenderer = { url, maxPixel in
        guard let image = NSImage(contentsOf: url), image.isValid, image.size.width > 0, image.size.height > 0 else { return nil }
        // Vector pictures have no pixels of their own. Two per point keeps their nominal size on a Retina display.
        let pixelSize = CGSize(width: image.size.width * 2, height: image.size.height * 2)
        let scale = min(CGFloat(maxPixel) / max(pixelSize.width, pixelSize.height), 4)
        let (width, height) = (max(1, Int(pixelSize.width * scale)), max(1, Int(pixelSize.height * scale)))
        guard
            let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        let graphics = NSGraphicsContext(cgContext: context, flipped: false)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = graphics
        image.draw(in: NSRect(x: 0, y: 0, width: width, height: height))
        NSGraphicsContext.restoreGraphicsState()
        return context.makeImage().map { DecodedImage(cgImage: $0, pixelSize: pixelSize, typeIdentifier: SupportedTypes.svg) }
    }
}
