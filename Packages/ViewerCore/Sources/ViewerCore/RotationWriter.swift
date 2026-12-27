import Foundation
import ImageIO
import ImageIOGuard

public enum RotationError: Error, Equatable, Sendable {
    /// The format has no orientation tag that can be changed without re-encoding.
    case formatNotSupported
    case notWritable
    case failed
    /// The new file did not match the old one, so it was thrown away.
    case verificationFailed
}

/// Saves a rotation by changing the orientation tag. Never re-encodes a picture.
public enum RotationWriter {
    private static let supported: Set<String> = ["public.jpeg", "public.png", "public.tiff", "public.heic", "public.heif"]

    public static func canSave(typeIdentifier: String) -> Bool { supported.contains(typeIdentifier) }

    /// Turns the picture clockwise by a number of quarter turns and replaces the file. If anything goes wrong, the original stays.
    /// - Parameter page: Counted from 0, in a file with several pages. The others stay as they are.
    public static func rotate(_ url: URL, page: Int = 0, quarterTurns: Int) throws {
        guard quarterTurns % 4 != 0 else { return }
        // Write through a link to the real file, rather than replacing the link.
        let url = url.resolvingSymlinksInPath()
        guard let opened = try? OpenedImage(url, page: page), opened.page == page, canSave(typeIdentifier: opened.typeIdentifier) else {
            throw RotationError.formatNotSupported
        }
        let (source, index, type) = (opened.source, opened.index, opened.typeIdentifier)
        guard FileManager.default.isWritableFile(atPath: url.path), FileManager.default.isWritableFile(atPath: url.deletingLastPathComponent().path) else {
            throw RotationError.notWritable
        }
        let before = Fingerprint(source, index)
        guard before.width > 0, before.height > 0 else { throw RotationError.failed }
        let orientation = before.orientation.rotated(quarterTurns: quarterTurns)
        guard let original = try? Data(contentsOf: url, options: .mappedIfSafe) else { throw RotationError.failed }
        let tiff = type == SupportedTypes.tiff ? TIFFPages(original) : nil
        let patched =
            patchedJPEG(original, type: type, orientation: orientation)
            ?? tiff.flatMap { $0.pages.count > page ? $0.data(original, settingOrientation: orientation, ofPage: page) : nil }
        // ImageIO always changes the first page, and `source` has only the pages.
        guard patched != nil || page == 0 && tiff?.hasOtherImages != true else { throw RotationError.formatNotSupported }
        let highlights = opened.hasGainMap ? opened.highlights() : nil
        var ways: [() -> Data?] = [
            { copy(source, type: type, orientation: orientation) }, { HEIFRotation.data(original, settingOrientation: orientation) },
        ]
        // ImageIO turns some pictures without their gain map, and reports success.
        if highlights != nil { ways.reverse() }
        if let patched { ways = [{ patched }] }

        func isRight(_ data: Data) -> Bool {
            guard var check = CGImageSourceCreateWithData(data as CFData, nil) else { return false }
            if tiff != nil { check = OpenedImage.pagesOnly(check, TIFFPages(data)) { data } }
            let after = Fingerprint(check, index)
            guard after.orientation == orientation, after.matchesContent(of: before) else { return false }
            return highlights.map { $0.isSame(as: Highlights(check, index), afterQuarterTurns: quarterTurns) } ?? true
        }
        var error = RotationError.failed
        for way in ways {
            guard let rotated = way() else { continue }
            if isRight(rotated) { return try replace(url, with: rotated) }
            error = .verificationFailed
        }
        throw error
    }

    /// What must not change when a file is rotated.
    private struct Fingerprint {
        let type: String?
        let count: Int
        let width: Int
        let height: Int
        let orientation: Orientation
        let auxiliary: [String]
        let otherPages: [[Int]]

        init(_ source: CGImageSource, _ index: Int) {
            type = CGImageSourceGetType(source) as String?
            count = CGImageSourceGetCount(source)
            func numbers(_ index: Int) -> [Int] {
                let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any] ?? [:]
                return [kCGImagePropertyPixelWidth, kCGImagePropertyPixelHeight, kCGImagePropertyOrientation].map {
                    (properties[$0] as? NSNumber)?.intValue ?? 0
                }
            }
            let own = numbers(index)
            width = own[0]
            height = own[1]
            orientation = Orientation(exif: UInt32(own[2]))
            otherPages = type == SupportedTypes.tiff ? (0..<count).filter { $0 != index }.map(numbers) : []
            auxiliary = source.auxiliaryData(at: index)
        }

        func matchesContent(of other: Fingerprint) -> Bool {
            type == other.type && count == other.count && width == other.width && height == other.height && auxiliary == other.auxiliary
                && otherPages == other.otherPages
        }
    }

    // MARK: Changing the tag

    /// Changes only the two bytes of an existing EXIF orientation tag. Returns nil when that is not possible.
    static func patchedJPEG(_ data: Data, type: String, orientation: Orientation) -> Data? {
        guard type == "public.jpeg", let tag = JPEGOrientationTag(data) else { return nil }
        var result = data
        let value = UInt8(orientation.rawValue)
        result.replaceSubrange(tag.offset..<(tag.offset + 2), with: tag.bigEndian ? [0, value] : [value, 0])
        return result
    }

    private static func copy(_ source: CGImageSource, type: String, orientation: Orientation) -> Data? {
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, type as CFString, CGImageSourceGetCount(source), nil) else { return nil }
        let options = [kCGImageDestinationOrientation: orientation.rawValue] as CFDictionary
        return GuardedCopyImageSource(destination, source, options) ? output as Data : nil
    }

    private static func replace(_ url: URL, with data: Data) throws {
        let manager = FileManager.default
        let temporary = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString.prefix(8)).tmp")
        do {
            try data.write(to: temporary)
            // Keeps the original's creation date, permissions, tags and other attributes.
            _ = try manager.replaceItemAt(url, withItemAt: temporary)
        } catch {
            try? manager.removeItem(at: temporary)
            throw RotationError.notWritable
        }
    }
}

/// Where a JPEG file stores its EXIF orientation.
struct JPEGOrientationTag {
    let offset: Int
    let bigEndian: Bool

    /// Nil if there is no such tag, or if the file also stores the orientation elsewhere and both would need to change.
    init?(_ data: Data) {
        let start = data.startIndex
        func byte(_ i: Int) -> Int? { i >= 0 && i < data.count ? Int(data[start + i]) : nil }
        guard byte(0) == 0xFF, byte(1) == 0xD8 else { return nil }
        var found: (offset: Int, bigEndian: Bool)?
        var position = 2
        while let marker = byte(position + 1), byte(position) == 0xFF, marker != 0xDA, let high = byte(position + 2), let low = byte(position + 3) {
            let length = high << 8 | low
            guard length >= 2, position + 2 + length <= data.count else { return nil }
            if marker == 0xE1 {
                let body = data[(start + position + 4)..<(start + position + 2 + length)]
                if body.starts(with: Array("Exif\0\0".utf8)) {
                    guard found == nil else { return nil }
                    found = Self.findTag(in: data, tiffStart: position + 10, end: position + 2 + length)
                } else if body.range(of: Data("tiff:Orientation".utf8)) != nil {
                    return nil
                }
            }
            position += 2 + length
        }
        guard let found else { return nil }
        offset = start + found.offset
        bigEndian = found.bigEndian
    }

    static func findTag(in data: Data, tiffStart: Int, end: Int) -> (offset: Int, bigEndian: Bool)? {
        let base = data.startIndex + tiffStart
        guard tiffStart + 8 <= end else { return nil }
        let bigEndian: Bool
        switch (data[base], data[base + 1]) {
        case (0x4D, 0x4D): bigEndian = true
        case (0x49, 0x49): bigEndian = false
        default: return nil
        }
        func read(_ offset: Int, _ size: Int) -> Int? {
            guard offset >= 0, tiffStart + offset + size <= end else { return nil }
            let bytes = data[(base + offset)..<(base + offset + size)]
            return (bigEndian ? Array(bytes) : bytes.reversed()).reduce(0) { $0 << 8 | Int($1) }
        }
        guard let directory = read(4, 4), let count = read(directory, 2) else { return nil }
        for i in 0..<count {
            let entry = directory + 2 + i * 12
            // Tag 0x0112, type SHORT, one value.
            if read(entry, 2) == 0x0112 {
                return read(entry + 2, 2) == 3 && read(entry + 4, 4) == 1 && read(entry + 8, 2) != nil ? (tiffStart + entry + 8, bigEndian) : nil
            }
        }
        return nil
    }
}
