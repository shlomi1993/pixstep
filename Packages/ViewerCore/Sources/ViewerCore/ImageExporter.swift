import CoreGraphics
import Foundation
import ImageIO

public enum ExportFormat: String, CaseIterable, Identifiable, Sendable {
    case jpeg, png, heic, tiff, bmp

    public var id: String { rawValue }
    public var title: String { self == .bmp ? "BMP" : rawValue.uppercased() }
    public var fileExtension: String { self == .jpeg ? "jpg" : rawValue }
    public var hasQuality: Bool { self == .jpeg || self == .heic }

    public var typeIdentifier: String {
        switch self {
        case .jpeg: return "public.jpeg"
        case .png: return "public.png"
        case .heic: return "public.heic"
        case .tiff: return "public.tiff"
        case .bmp: return "com.microsoft.bmp"
        }
    }
    fileprivate var hasAlpha: Bool { self != .jpeg && self != .bmp }
}

public enum ExportError: Error { case unreadable, cannotWrite }

/// Writes copies of a picture. A file that is being replaced stays as it was until the new one is complete.
public enum ImageExporter {
    /// Copies a file as it is, without re-encoding.
    /// - Parameters:
    ///   - page: The one that was turned.
    ///   - quarterTurns: A rotation that exists only on screen, to store in the copy.
    /// - Returns: False if the format cannot store the rotation, so the copy has the original's.
    @discardableResult
    public static func copy(_ source: URL, to target: URL, page: Int = 0, quarterTurns: Int) throws -> Bool {
        let manager = FileManager.default
        let temporary = target.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).tmp")
        defer { try? manager.removeItem(at: temporary) }
        // A copy of a link would only be another link.
        try manager.copyItem(at: source.resolvingSymlinksInPath(), to: temporary)
        let isTurned = quarterTurns % 4 == 0 || (try? RotationWriter.rotate(temporary, page: page, quarterTurns: quarterTurns)) != nil
        if manager.fileExists(atPath: target.path) {
            _ = try manager.replaceItemAt(target, withItemAt: temporary, options: .usingNewMetadataOnly)
        } else {
            try manager.moveItem(at: temporary, to: target)
        }
        return isTurned
    }

    /// Whether two paths lead to one file, for example names that differ only in case.
    public static func isSameFile(_ a: URL, _ b: URL) -> Bool {
        func identity(_ url: URL) -> FileID? { (try? FolderScanner.item(for: url))?.fileID }
        return a.path == b.path || identity(a).map { $0 == identity(b) } ?? false
    }

    /// Converts a picture to another format. The result is upright and keeps the metadata.
    /// - Parameter quarterTurns: A rotation that exists only on screen, to include in the result.
    public static func export(_ image: DecodedImage, metadataFrom source: URL?, quarterTurns: Int, as format: ExportFormat, quality: Double, to url: URL) throws
    {
        let data = NSMutableData()
        guard let prepared = render(image.cgImage, quarterTurns: quarterTurns, keepsAlpha: format.hasAlpha),
            let destination = CGImageDestinationCreateWithData(data, format.typeIdentifier as CFString, 1, nil)
        else { throw ExportError.unreadable }
        var properties = source.flatMap { metadata($0, page: image.page) } ?? [:]
        if format.hasQuality { properties[kCGImageDestinationLossyCompressionQuality] = quality }
        CGImageDestinationAddImage(destination, prepared, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw ExportError.cannotWrite }
        try data.write(to: url, options: .atomic)
    }

    /// Turns a picture clockwise and, if needed, puts it on white.
    public static func render(_ image: CGImage, quarterTurns: Int, keepsAlpha: Bool = true) -> CGImage? {
        let turns = ((quarterTurns % 4) + 4) % 4
        let opaque = [.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo)
        if turns == 0, keepsAlpha || opaque { return image }
        let width = turns % 2 == 0 ? image.width : image.height
        let height = turns % 2 == 0 ? image.height : image.width
        let space = image.colorSpace?.model == .rgb && image.colorSpace?.supportsOutput == true ? image.colorSpace! : CGColorSpace(name: CGColorSpace.sRGB)!
        let alpha: CGImageAlphaInfo = keepsAlpha && !opaque ? .premultipliedFirst : .noneSkipFirst
        guard
            let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                bitmapInfo: alpha.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        if !keepsAlpha {
            context.setFillColor(CGColor(gray: 1, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        }
        context.translateBy(x: CGFloat(width) / 2, y: CGFloat(height) / 2)
        context.rotate(by: -CGFloat(turns) * .pi / 2)
        context.draw(image, in: CGRect(x: -CGFloat(image.width) / 2, y: -CGFloat(image.height) / 2, width: CGFloat(image.width), height: CGFloat(image.height)))
        return context.makeImage()
    }

    private static func metadata(_ url: URL, page: Int) -> [CFString: Any]? {
        guard let opened = try? OpenedImage(url, page: page),
            var properties = CGImageSourceCopyPropertiesAtIndex(opened.source, opened.index, nil) as? [CFString: Any]
        else { return nil }
        // The pixels are already upright.
        properties[kCGImagePropertyOrientation] = 1
        if var tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
            tiff[kCGImagePropertyTIFFOrientation] = 1
            properties[kCGImagePropertyTIFFDictionary] = tiff
        }
        return properties
    }
}
