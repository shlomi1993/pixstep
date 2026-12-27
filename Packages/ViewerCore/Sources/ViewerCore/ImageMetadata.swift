import Foundation
import ImageIO

/// What the info panel shows.
public struct ImageMetadata: Equatable, Sendable {
    public struct Row: Equatable, Sendable, Identifiable {
        public let label: String
        public let value: String
        public var id: String { label }
    }

    public struct Section: Equatable, Sendable, Identifiable {
        public let title: String
        public let rows: [Row]
        public var id: String { title }
    }

    public let sections: [Section]

    public subscript(label: String) -> String? { sections.lazy.flatMap(\.rows).first { $0.label == label }?.value }

    public init(item: ImageItem) {
        let dates = DateFormatter()
        dates.dateStyle = .medium
        dates.timeStyle = .short
        var file = [
            Row(label: "Name", value: item.name),
            Row(label: "Kind", value: SupportedTypes.kindDescription(for: item.typeIdentifier)),
            Row(label: "Size", value: ByteCountFormatter.string(fromByteCount: item.size, countStyle: .file)),
            Row(label: "Folder", value: (item.url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath),
            Row(label: "Created", value: dates.string(from: item.created)),
            Row(label: "Modified", value: dates.string(from: item.modified)),
        ]
        file.removeAll { $0.value.isEmpty }
        var sections = [Section(title: "File", rows: file)]
        if item.isVideo {
            sections += VideoFile.metadata(of: item.url, dates: dates)
        } else if let opened = try? OpenedImage(item.url, page: item.page) {
            let properties = CGImageSourceCopyPropertiesAtIndex(opened.source, opened.index, nil) as? [CFString: Any] ?? [:]
            sections.append(Section(title: "Image", rows: Self.imageRows(properties, opened)))
            sections.append(Section(title: "Camera", rows: Self.cameraRows(properties, dates)))
            sections.append(Section(title: "Location", rows: Self.locationRows(properties)))
        }
        self.sections = sections.filter { !$0.rows.isEmpty }
    }

    private static func imageRows(_ properties: [CFString: Any], _ opened: OpenedImage) -> [Row] {
        func number(_ key: CFString) -> Double? { (properties[key] as? NSNumber)?.doubleValue }
        var rows: [Row] = []
        let size = opened.orientation.orientedSize(opened.storedSize)
        if size != .zero {
            let megapixels = size.width * size.height / 1_000_000
            rows.append(
                Row(
                    label: "Dimensions", value: "\(Int(size.width)) × \(Int(size.height))" + (megapixels >= 0.1 ? String(format: " (%.1f MP)", megapixels) : "")
                ))
        }
        if let dpi = number(kCGImagePropertyDPIWidth), dpi > 0 { rows.append(Row(label: "Resolution", value: "\(Int(dpi.rounded())) dpi")) }
        if let model = properties[kCGImagePropertyColorModel] as? String {
            let depth = number(kCGImagePropertyDepth).map { ", \(Int($0)) bits per channel" } ?? ""
            rows.append(Row(label: "Color", value: model + depth))
        }
        if let profile = properties[kCGImagePropertyProfileName] as? String { rows.append(Row(label: "Color profile", value: profile)) }
        if opened.isHDR { rows.append(Row(label: "Brightness", value: "High dynamic range (HDR)")) }
        if opened.isAnimated { rows.append(Row(label: "Frames", value: "\(CGImageSourceGetCount(opened.source))")) }
        if opened.pageCount > 1 { rows.append(Row(label: "Page", value: "\(opened.page + 1) of \(opened.pageCount)")) }
        return rows
    }

    private static func cameraRows(_ properties: [CFString: Any], _ dates: DateFormatter) -> [Row] {
        let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any] ?? [:]
        let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any] ?? [:]
        func number(_ key: CFString) -> Double? { (exif[key] as? NSNumber)?.doubleValue }
        var rows: [Row] = []
        if let taken = dateTaken(properties) { rows.append(Row(label: "Date taken", value: dates.string(from: taken))) }
        let make = (tiff[kCGImagePropertyTIFFMake] as? String)?.trimmingCharacters(in: .whitespaces) ?? ""
        let model = (tiff[kCGImagePropertyTIFFModel] as? String)?.trimmingCharacters(in: .whitespaces) ?? ""
        // "Canon Canon EOS R5" reads badly.
        let camera = model.lowercased().hasPrefix(make.lowercased()) ? model : "\(make) \(model)"
        if !camera.trimmingCharacters(in: .whitespaces).isEmpty { rows.append(Row(label: "Camera", value: camera)) }
        if let lens = exif[kCGImagePropertyExifLensModel] as? String, !lens.isEmpty { rows.append(Row(label: "Lens", value: lens)) }
        if let time = number(kCGImagePropertyExifExposureTime), time > 0 {
            rows.append(Row(label: "Exposure", value: time < 0.5 ? "1/\(Int((1 / time).rounded())) s" : String(format: "%g s", time)))
        }
        if let aperture = number(kCGImagePropertyExifFNumber) {
            rows.append(Row(label: "Aperture", value: String(format: "f/%g", (aperture * 10).rounded() / 10)))
        }
        if let iso = (exif[kCGImagePropertyExifISOSpeedRatings] as? [NSNumber])?.first { rows.append(Row(label: "ISO", value: "\(iso)")) }
        if let focal = number(kCGImagePropertyExifFocalLength) {
            rows.append(Row(label: "Focal length", value: String(format: "%g mm", (focal * 10).rounded() / 10)))
        }
        return rows
    }

    private static func locationRows(_ properties: [CFString: Any]) -> [Row] {
        guard let gps = properties[kCGImagePropertyGPSDictionary] as? [CFString: Any],
            let latitude = (gps[kCGImagePropertyGPSLatitude] as? NSNumber)?.doubleValue,
            let longitude = (gps[kCGImagePropertyGPSLongitude] as? NSNumber)?.doubleValue
        else { return [] }
        let north = gps[kCGImagePropertyGPSLatitudeRef] as? String ?? "N"
        let east = gps[kCGImagePropertyGPSLongitudeRef] as? String ?? "E"
        return [Row(label: "Coordinates", value: String(format: "%.5f° %@, %.5f° %@", latitude, north, longitude, east))]
    }

    // MARK: Date taken

    /// Reads the date a picture or video was taken. Fast enough to run over a whole folder: only the header is read.
    public static func dateTaken(of item: ImageItem) -> Date? {
        item.isVideo ? VideoFile.dateTaken(of: item.url) : dateTaken(ofPicture: item.url)
    }

    private static func dateTaken(ofPicture url: URL) -> Date? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        return dateTaken(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:])
    }

    private static func dateTaken(_ properties: [CFString: Any]) -> Date? {
        let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any]
        let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
        let text = exif?[kCGImagePropertyExifDateTimeOriginal] ?? exif?[kCGImagePropertyExifDateTimeDigitized] ?? tiff?[kCGImagePropertyTIFFDateTime]
        return (text as? String).flatMap(parseEXIFDate)
    }

    /// EXIF dates look like "2024:07:31 18:05:09" and have no time zone, so they are taken as local time.
    static func parseEXIFDate(_ text: String) -> Date? {
        let numbers = text.split { !$0.isNumber }.compactMap { Int($0) }
        guard numbers.count >= 6, numbers[0] > 0, (1...12).contains(numbers[1]), (1...31).contains(numbers[2]) else { return nil }
        return Calendar(identifier: .gregorian).date(
            from: DateComponents(year: numbers[0], month: numbers[1], day: numbers[2], hour: numbers[3], minute: numbers[4], second: numbers[5]))
    }
}

/// Finds the date taken of many pictures at once, and remembers the answers.
public final class DateTakenIndex: @unchecked Sendable {
    private let known = Locked<[ImageItem.Version: Date?]>([:])

    public init() {}

    /// Blocks until all dates are read. Call from a background queue.
    public func dates(for items: [ImageItem]) -> [String: Date] {
        let missing = known.withLock { known in items.filter { known[$0.version] == nil && !$0.isDataless } }
        DispatchQueue.concurrentPerform(iterations: missing.count) { index in
            let date = ImageMetadata.dateTaken(of: missing[index])
            known.withLock { $0[missing[index].version] = .some(date) }
        }
        return known.withLock { known in
            Dictionary(items.compactMap { item in (known[item.version] ?? nil).map { (item.id, $0) } }, uniquingKeysWith: { first, _ in first })
        }
    }
}
