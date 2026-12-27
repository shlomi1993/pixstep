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
    public let bitmap: Bitmap
    /// The full picture's size in pixels, upright. Larger than `cgImage` when that is a reduced version.
    public let pixelSize: CGSize
    public let orientation: Orientation
    public let typeIdentifier: String
    public let isAnimated: Bool
    /// Counted from 0. Only TIFF files have more than one page.
    public let page: Int
    public let pageCount: Int
    /// Set if this is the first frame of a video.
    public let video: VideoInfo?

    public var cgImage: CGImage { bitmap.cgImage }

    init(bitmap: Bitmap, pixelSize: CGSize, from file: OpenedImage) {
        self.bitmap = bitmap
        self.pixelSize = pixelSize
        orientation = file.orientation
        typeIdentifier = file.typeIdentifier
        isAnimated = file.isAnimated
        page = file.page
        pageCount = file.pageCount
        video = nil
    }

    /// Copies the pixels into memory made for display. Call it in the background.
    public init(
        cgImage: CGImage, pixelSize: CGSize, orientation: Orientation = .up, typeIdentifier: String = "public.image", isAnimated: Bool = false,
        video: VideoInfo? = nil
    ) {
        bitmap = Bitmap(cgImage)
        self.pixelSize = pixelSize
        self.orientation = orientation
        self.typeIdentifier = typeIdentifier
        self.isAnimated = isAnimated
        page = 0
        pageCount = 1
        self.video = video
    }

    /// Memory used, in bytes.
    public var cost: Int { bitmap.cost }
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

    /// - Parameters:
    ///   - page: Counted from 0. The last page is used if there are fewer.
    ///   - maxPixel: The longest side wanted, or nil for full size. Pictures only slightly larger are decoded
    ///     in full, because that is faster than resizing and makes zooming sharp at once.
    public func decode(_ url: URL, page: Int = 0, maxPixel: Int?) throws -> DecodedImage {
        if SupportedTypes.identifier(forExtension: url.pathExtension) == SupportedTypes.svg {
            try Self.checkFile(url)
            guard let image = renderVector?(url, maxPixel ?? 4096) else { throw DecodeError.unreadable }
            return image
        }
        let opened = try OpenedImage(url, page: page)
        let target = Self.target(for: opened, maxPixel: maxPixel)
        let usesPreview = SupportedTypes.isRAW(opened.typeIdentifier) && maxPixel != nil
        if !usesPreview, target == opened.longestSide, opened.storedSize != .zero, let bitmap = opened.wholeImage(), !bitmap.looksEmpty {
            return DecodedImage(bitmap: bitmap, pixelSize: opened.orientation.orientedSize(opened.storedSize), from: opened)
        }
        var image: CGImage?
        if usesPreview {
            // Cameras embed a full-size JPEG in RAW files. It appears in a fraction of the time developing the RAW data takes.
            image = opened.thumbnail(maxPixel: target, mode: kCGImageSourceCreateThumbnailFromImageIfAbsent)
            if let found = image, max(found.width, found.height) < min(target, 1600) { image = nil }
        }
        guard let image = image ?? opened.thumbnail(maxPixel: target, mode: kCGImageSourceCreateThumbnailFromImageAlways) else {
            throw DecodeError.unreadable
        }
        let size = opened.storedSize == .zero ? CGSize(width: image.width, height: image.height) : opened.orientation.orientedSize(opened.storedSize)
        return DecodedImage(bitmap: Bitmap(image), pixelSize: size, from: opened)
    }

    /// The longest side to decode.
    static func target(for file: OpenedImage, maxPixel: Int?) -> Int {
        guard let maxPixel, Double(file.longestSide) > Double(maxPixel) * 1.5 || !canDecodeInFull(file.storedSize) else { return file.longestSide }
        return min(file.longestSide, maxPixel)
    }

    /// The small preview many cameras embed, if there is one. Takes a few milliseconds even for very large files.
    public func embeddedPreview(_ url: URL, page: Int = 0) -> DecodedImage? {
        guard let opened = try? OpenedImage(url, page: page), opened.storedSize != .zero, let image = opened.thumbnail(maxPixel: 1024, mode: nil) else {
            return nil
        }
        // Some cameras pad the preview with black bars to a different shape. That would flash on screen, so skip it.
        let size = opened.orientation.orientedSize(opened.storedSize)
        guard abs((CGFloat(image.width) / CGFloat(image.height)) / (size.width / size.height) - 1) < 0.02 else { return nil }
        return DecodedImage(bitmap: Bitmap(image), pixelSize: size, from: opened)
    }

    static func checkFile(_ url: URL) throws {
        var info = stat()
        guard stat(url.path, &info) == 0 else { throw errno == EPERM || errno == EACCES ? DecodeError.accessDenied : .missing }
        guard info.st_size > 0 else { throw DecodeError.emptyFile }
        guard access(url.path, R_OK) == 0 else { throw DecodeError.accessDenied }
    }
}

/// A picture file that was opened and has at least one readable frame header.
struct OpenedImage {
    let source: CGImageSource
    let page: Int
    /// 1 for everything but TIFF.
    let pageCount: Int
    let index: Int
    let storedSize: CGSize
    let orientation: Orientation
    let typeIdentifier: String
    private let isFloat: Bool

    var longestSide: Int { storedSize == .zero ? 16384 : Int(max(storedSize.width, storedSize.height)) }
    var isAnimated: Bool { AnimationInfo.isAnimated(source) }

    init(_ url: URL, page: Int = 0) throws {
        try ImageDecoder.checkFile(url)
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard var source = CGImageSourceCreateWithURL(url as CFURL, options), let type = CGImageSourceGetType(source) as String?,
            CGImageSourceGetCount(source) > 0
        else { throw DecodeError.unreadable }
        typeIdentifier = type
        if type == SupportedTypes.tiff {
            source = Self.pagesOnly(source, TIFFPages(url)) { try? Data(contentsOf: url) }
            pageCount = CGImageSourceGetCount(source)
            self.page = min(max(page, 0), pageCount - 1)
            index = self.page
        } else {
            (self.page, pageCount) = (0, 1)
            index = Self.bestIndex(source, type: type)
        }
        self.source = source
        let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any] ?? [:]
        let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.doubleValue ?? 0
        let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.doubleValue ?? 0
        storedSize = width > 0 && height > 0 ? CGSize(width: width, height: height) : .zero
        isFloat = (properties[kCGImagePropertyIsFloat] as? NSNumber)?.boolValue ?? false
        orientation = Orientation(exif: (properties[kCGImagePropertyOrientation] as? NSNumber)?.uint32Value)
    }

    /// The picture in full size and upright. The fastest way, but blank instead of nil for damaged data.
    func wholeImage() -> Bitmap? {
        lazyImage().flatMap { Bitmap(drawing: $0, orientation: orientation) }
    }

    /// Pixels are decoded only when part of it is drawn.
    /// - Parameter factor: 1, 2, 4 or 8, to leave out pixels.
    func lazyImage(factor: Int = 1) -> CGImage? {
        var options = standardRange
        options[kCGImageSourceShouldCache] = false
        if factor > 1 { options[kCGImageSourceSubsampleFactor] = factor }
        return CGImageSourceCreateImageAtIndex(source, index, options as CFDictionary)
    }

    /// Makes highlights brighter than white darker with care. Without this they would all turn white. ImageIO only does it to
    /// reduced versions of floating point files, which would then look different from the whole picture.
    private var standardRange: [CFString: Any] { isFloat ? [:] : [kCGImageSourceDecodeRequest: kCGImageSourceDecodeToSDR] }

    func thumbnail(maxPixel: Int, mode: CFString?) -> CGImage? {
        var options = standardRange
        options[kCGImageSourceThumbnailMaxPixelSize] = maxPixel
        options[kCGImageSourceCreateThumbnailWithTransform] = true
        options[kCGImageSourceShouldCacheImmediately] = true
        // Both must be set explicitly: leaving them out decodes the whole picture when it has no embedded preview.
        options[kCGImageSourceCreateThumbnailFromImageAlways] = false
        options[kCGImageSourceCreateThumbnailFromImageIfAbsent] = false
        if let mode { options[mode] = true }
        return CGImageSourceCreateThumbnailAtIndex(source, index, options as CFDictionary)
    }

    /// Leaves out the reduced copies that some programs store along with a page.
    static func pagesOnly(_ source: CGImageSource, _ file: TIFFPages?, data: () -> Data?) -> CGImageSource {
        guard let file, file.hasOtherImages, let data = data() else { return source }
        return CGImageSourceCreateWithData(file.pagesOnly(data) as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) ?? source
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
