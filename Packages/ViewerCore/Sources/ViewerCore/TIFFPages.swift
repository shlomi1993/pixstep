import Foundation

/// The pages of a TIFF file and where each one stores its orientation.
///
/// ImageIO needs help with two things. In a file that also has reduced copies of its pages, it counts only the pages but
/// numbers all images, so it shows a copy and never reaches the last page. And it can only change the orientation of the
/// first page.
struct TIFFPages {
    struct Page {
        /// Where the list of tags starts, and the number of tags in it.
        fileprivate let directory: Int
        fileprivate let tagCount: Int
        /// Where the file says that this list starts there.
        fileprivate let pointer: Int
        fileprivate let orientation: Int?
        fileprivate let xmp: Range<Int>?
    }

    /// Reads a number of bytes at an offset, or returns nil if they are not there.
    typealias Reader = (_ offset: Int, _ count: Int) -> Data?

    let pages: [Page]
    /// Whether the file also has small copies or masks of its pages.
    let hasOtherImages: Bool
    private let bigEndian: Bool

    /// Returns nil for files that are not classic TIFF, or that are damaged.
    init?(_ read: Reader) {
        guard let header = read(0, 8) else { return nil }
        switch Array(header.prefix(4)) {
        case [0x49, 0x49, 42, 0]: bigEndian = false
        case [0x4D, 0x4D, 0, 42]: bigEndian = true
        default: return nil
        }
        let bigEndian = bigEndian
        func number(_ data: Data, _ offset: Int, _ size: Int) -> Int { Self.number(data, offset, size, bigEndian) }
        var (pages, others) = ([Page](), [Page]())
        var (pointer, directory) = (4, number(header, 4, 4))
        var seen: Set<Int> = []
        while directory != 0 {
            // A damaged file can lead in circles.
            guard seen.insert(directory).inserted, let count = read(directory, 2).map({ number($0, 0, 2) }), count > 0,
                let tags = read(directory + 2, count * 12 + 4)
            else { return nil }
            var (isPage, orientation, xmp) = (true, Int?.none, Range<Int>?.none)
            for entry in stride(from: 0, to: count * 12, by: 12) {
                let (tag, type, values) = (number(tags, entry, 2), number(tags, entry + 2, 2), number(tags, entry + 4, 4))
                switch tag {
                case 254: isPage = number(tags, entry + 8, type == 3 ? 2 : 4) & 0b101 == 0
                case 274 where type == 3 && values == 1: orientation = directory + 2 + entry + 8
                case 700 where values > 4: xmp = number(tags, entry + 8, 4)..<number(tags, entry + 8, 4) + values
                default: break
                }
            }
            let page = Page(directory: directory, tagCount: count, pointer: pointer, orientation: orientation, xmp: xmp)
            if isPage { pages.append(page) } else { others.append(page) }
            pointer = directory + 2 + count * 12
            directory = number(tags, count * 12, 4)
        }
        guard !pages.isEmpty else { return nil }
        self.pages = pages
        hasOtherImages = !others.isEmpty
    }

    init?(_ data: Data) {
        self.init { offset, count in
            offset >= 0 && offset + count <= data.count ? data.subdata(in: data.startIndex + offset..<data.startIndex + offset + count) : nil
        }
    }

    init?(_ url: URL) {
        guard let file = try? FileHandle(forReadingFrom: url) else { return nil }
        self.init { offset, count in
            guard (try? file.seek(toOffset: UInt64(offset))) != nil, let data = try? file.read(upToCount: count), data.count == count else { return nil }
            return data
        }
    }

    /// The file with nothing but its pages in the list of images. For reading only.
    func pagesOnly(_ data: Data) -> Data {
        var result = data
        var pointer = 4
        for directory in pages.map(\.directory) + [0] {
            result.replaceSubrange(result.startIndex + pointer..<result.startIndex + pointer + 4, with: bytes(directory, 4))
            if directory != 0 { pointer = directory + 2 + pages.first { $0.directory == directory }!.tagCount * 12 }
        }
        return result
    }

    /// The file with another orientation for one page. Everything else in it stays as it is, byte for byte.
    ///
    /// Many scanners store no orientation. The page's list of tags is then written again at the end of the file with one more
    /// tag, and the file points to the new list. Returns nil if the orientation is also stored elsewhere, and both would need
    /// to change.
    func data(_ data: Data, settingOrientation orientation: Orientation, ofPage index: Int) -> Data? {
        let page = pages[index]
        if let xmp = page.xmp, xmp.upperBound <= data.count,
            data[data.startIndex + xmp.lowerBound..<data.startIndex + xmp.upperBound].range(of: Data("tiff:Orientation".utf8)) != nil
        {
            return nil
        }
        var result = data
        func write(_ bytes: [UInt8], at offset: Int) {
            result.replaceSubrange(result.startIndex + offset..<result.startIndex + offset + bytes.count, with: bytes)
        }
        if let offset = page.orientation {
            write(bytes(Int(orientation.rawValue), 2), at: offset)
            return result
        }
        // Lists start at even offsets, and offsets have 32 bits.
        if result.count % 2 != 0 { result.append(0) }
        let start = result.count
        guard start + 2 + (page.tagCount + 1) * 12 + 4 <= Int(UInt32.max) else { return nil }
        let tags = data.subdata(in: data.startIndex + page.directory + 2..<data.startIndex + page.directory + 2 + page.tagCount * 12 + 4)
        // The list is sorted by tag.
        let position = (0..<page.tagCount).first { Self.number(tags, $0 * 12, 2, bigEndian) > 274 } ?? page.tagCount
        result.append(contentsOf: bytes(page.tagCount + 1, 2))
        result.append(tags.prefix(position * 12))
        result.append(contentsOf: bytes(274, 2) + bytes(3, 2) + bytes(1, 4) + bytes(Int(orientation.rawValue), 2) + [0, 0])
        result.append(tags.dropFirst(position * 12))
        write(bytes(start, 4), at: page.pointer)
        return result
    }

    private func bytes(_ value: Int, _ size: Int) -> [UInt8] {
        let little = (0..<size).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) }
        return bigEndian ? little.reversed() : little
    }

    private static func number(_ data: Data, _ offset: Int, _ size: Int, _ bigEndian: Bool) -> Int {
        let bytes = data[data.startIndex + offset..<data.startIndex + offset + size]
        return (bigEndian ? Array(bytes) : bytes.reversed()).reduce(0) { $0 << 8 | Int($1) }
    }
}
