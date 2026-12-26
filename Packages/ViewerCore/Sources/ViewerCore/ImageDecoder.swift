import CoreGraphics
import Foundation
import ImageIO

public enum DecodeError: Error, Equatable, Sendable {
    case missing
    case accessDenied
    case emptyFile
    /// Damaged, or not a picture at all.
    case unreadable
}

/// A picture ready to be displayed, already upright.
public struct DecodedImage: @unchecked Sendable {
    public let cgImage: CGImage
    /// The full picture's size in pixels, upright. Larger than `cgImage` when that is a reduced version.
    public let pixelSize: CGSize
    public let orientation: Orientation
    public let typeIdentifier: String
    public let isAnimated: Bool

    public init(cgImage: CGImage, pixelSize: CGSize, orientation: Orientation = .up, typeIdentifier: String = "public.image", isAnimated: Bool = false) {
        self.cgImage = cgImage
        self.pixelSize = pixelSize
        self.orientation = orientation
        self.typeIdentifier = typeIdentifier
        self.isAnimated = isAnimated
    }

    /// Memory used, in bytes.
    public var cost: Int { cgImage.bytesPerRow * cgImage.height }
    /// Displayed pixels per picture pixel. 1 means nothing was left out.
    public var resolution: CGFloat { pixelSize.width > 0 ? min(1, CGFloat(cgImage.width) / pixelSize.width) : 1 }
}

/// Reads picture files with ImageIO.
public struct ImageDecoder: Sendable {
    /// Draws an SVG file so that its longer side has about this many pixels. ViewerCore has no AppKit, so the app supplies it.
    public typealias VectorRenderer = @Sendable (_ url: URL, _ maxPixel: Int) -> DecodedImage?

    /// Pictures with more pixels than this are never decoded in full. They are zoomed with `RegionDecoder`.
    public static let fullDecodeLimit = 50_000_000
    /// The longest side that fits in one layer on every supported GPU.
    public static let fullDecodeMaxSide = 8192

    private let renderVector: VectorRenderer?

    public init(renderVector: VectorRenderer? = nil) { self.renderVector = renderVector }

    public static func canDecodeInFull(_ size: CGSize) -> Bool {
        size.width * size.height <= CGFloat(fullDecodeLimit) && max(size.width, size.height) <= CGFloat(fullDecodeMaxSide)
    }

    /// - Parameter maxPixel: The longest side wanted, or nil for full size. Pictures only slightly larger are decoded
    ///   in full, because that is faster than resizing and makes zooming sharp at once.
    public func decode(_ url: URL, maxPixel: Int?) throws -> DecodedImage {
        if SupportedTypes.identifier(forExtension: url.pathExtension) == SupportedTypes.svg {
            try Self.checkFile(url)
            guard let image = renderVector?(url, maxPixel ?? 4096) else { throw DecodeError.unreadable }
            return image
        }
        let opened = try OpenedImage(url)
        var target = opened.longestSide
        if let maxPixel, Double(target) > Double(maxPixel) * 1.5 || !Self.canDecodeInFull(opened.storedSize) { target = min(target, maxPixel) }

        var image: CGImage?
        if SupportedTypes.isRAW(opened.typeIdentifier), maxPixel != nil {
            // Cameras embed a full-size JPEG in RAW files. It appears in a fraction of the time developing the RAW data takes.
            image = opened.thumbnail(maxPixel: target, mode: kCGImageSourceCreateThumbnailFromImageIfAbsent)
            if let found = image, max(found.width, found.height) < min(target, 1600) { image = nil }
        }
        guard let image = image ?? opened.thumbnail(maxPixel: target, mode: kCGImageSourceCreateThumbnailFromImageAlways) else {
            throw DecodeError.unreadable
        }
        let size = opened.storedSize == .zero ? CGSize(width: image.width, height: image.height) : opened.orientation.orientedSize(opened.storedSize)
        return DecodedImage(
            cgImage: Self.displayReady(image), pixelSize: size, orientation: opened.orientation, typeIdentifier: opened.typeIdentifier,
            isAnimated: opened.isAnimated)
    }

    /// The small preview many cameras embed, if there is one. Takes a few milliseconds even for very large files.
    public func embeddedPreview(_ url: URL) -> DecodedImage? {
        guard let opened = try? OpenedImage(url), opened.storedSize != .zero, let image = opened.thumbnail(maxPixel: 1024, mode: nil) else { return nil }
        // Some cameras pad the preview with black bars to a different shape. That would flash on screen, so skip it.
        let size = opened.orientation.orientedSize(opened.storedSize)
        guard abs((CGFloat(image.width) / CGFloat(image.height)) / (size.width / size.height) - 1) < 0.02 else { return nil }
        return DecodedImage(
            cgImage: Self.displayReady(image), pixelSize: size, orientation: opened.orientation, typeIdentifier: opened.typeIdentifier,
            isAnimated: opened.isAnimated)
    }

    static func checkFile(_ url: URL) throws {
        var info = stat()
        guard stat(url.path, &info) == 0 else { throw errno == EPERM || errno == EACCES ? DecodeError.accessDenied : .missing }
        guard info.st_size > 0 else { throw DecodeError.emptyFile }
        guard access(url.path, R_OK) == 0 else { throw DecodeError.accessDenied }
    }

    /// Converts unusual pixel formats to the one Core Animation uploads without converting on the main thread.
    static func displayReady(_ image: CGImage) -> CGImage {
        let isRGB = image.colorSpace?.model == .rgb
        if isRGB, image.bitsPerComponent == 8, image.bitsPerPixel == 32 { return image }
        let wide = image.bitsPerComponent > 8 || image.colorSpace?.model == .cmyk || image.colorSpace?.isWideGamutRGB == true
        let fallback = CGColorSpace(name: wide ? CGColorSpace.displayP3 : CGColorSpace.sRGB)!
        let space = isRGB && image.colorSpace?.supportsOutput == true && image.colorSpace.map { !CGColorSpaceUsesExtendedRange($0) } == true ? image.colorSpace! : fallback
        return redraw(image, in: space) ?? redraw(image, in: fallback) ?? image
    }

    private static func redraw(_ image: CGImage, in space: CGColorSpace) -> CGImage? {
        let opaque = [.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo)
        let alpha: CGImageAlphaInfo = opaque ? .noneSkipFirst : .premultipliedFirst
        guard
            let context = CGContext(
                data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                bitmapInfo: alpha.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return context.makeImage()
    }
}

/// A picture file that was opened and has at least one readable frame header.
struct OpenedImage {
    let source: CGImageSource
    let index: Int
    let storedSize: CGSize
    let orientation: Orientation
    let typeIdentifier: String

    var longestSide: Int { storedSize == .zero ? 16384 : Int(max(storedSize.width, storedSize.height)) }
    var isAnimated: Bool { AnimationInfo.isAnimated(source) }

    init(_ url: URL) throws {
        try ImageDecoder.checkFile(url)
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, options), let type = CGImageSourceGetType(source) as String?,
            CGImageSourceGetCount(source) > 0
        else { throw DecodeError.unreadable }
        self.source = source
        typeIdentifier = type
        index = Self.bestIndex(source, type: type)
        let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any] ?? [:]
        let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue ?? 0
        let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue ?? 0
        storedSize = width > 0 && height > 0 ? CGSize(width: width, height: height) : .zero
        orientation = Orientation(exif: (properties[kCGImagePropertyOrientation] as? NSNumber)?.uint32Value)
    }

    func thumbnail(maxPixel: Int, mode: CFString?) -> CGImage? {
        var options: [CFString: Any] = [
            kCGImageSourceThumbnailMaxPixelSize: maxPixel, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceShouldCacheImmediately: true,
        ]
        // Both must be set explicitly: leaving them out decodes the whole picture when it has no embedded preview.
        options[kCGImageSourceCreateThumbnailFromImageAlways] = false
        options[kCGImageSourceCreateThumbnailFromImageIfAbsent] = false
        if let mode { options[mode] = true }
        return CGImageSourceCreateThumbnailAtIndex(source, index, options as CFDictionary)
    }

    /// Icon files hold the same picture in several sizes. Everything else uses the main picture.
    private static func bestIndex(_ source: CGImageSource, type: String) -> Int {
        guard ["com.microsoft.ico", "com.microsoft.cur", "com.apple.icns"].contains(type) else { return CGImageSourceGetPrimaryImageIndex(source) }
        let widths = (0..<CGImageSourceGetCount(source)).map { index -> Int in
            let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
            return (properties?[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
        }
        return widths.indices.max { widths[$0] < widths[$1] } ?? 0
    }
}
