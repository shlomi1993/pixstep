import Foundation

/// Changes the rotation of a HEIC file without touching its pixels.
///
/// ImageIO can do this too, except for pictures with a standard HDR gain map, such as photos from recent iPhones. There it
/// fails, or turns the picture but not the highlights.
///
/// A HEIC file is a list of items (the picture, its tiles, the gain map, the combination of both) and a list of properties
/// that items refer to by number (a size, a rotation). The combination is made from parts that are upright already, so its
/// own rotation stays 0, and its size is the upright one.
enum HEIFRotation {
    /// Nil if the file is built in a way that this does not know.
    static func data(_ data: Data, settingOrientation orientation: Orientation) -> Data? {
        // Quarter turns, counterclockwise.
        let turns: [UInt32: UInt8] = [1: 0, 8: 1, 3: 2, 6: 3]
        guard let turns = turns[orientation.rawValue], let file = HEIFLayout(Data(data)), let result = file.data(settingTurns: turns) else { return nil }
        return updatingEXIF(result, orientation)
    }

    /// The EXIF data repeats the rotation for old programs.
    private static func updatingEXIF(_ data: Data, _ orientation: Orientation) -> Data {
        guard let header = data.range(of: Data("Exif\0\0MM\0*".utf8)) ?? data.range(of: Data("Exif\0\0II*\0".utf8)),
            let tag = JPEGOrientationTag.findTag(in: data, tiffStart: header.lowerBound + 6, end: data.count)
        else { return data }
        var result = data
        let value = UInt8(orientation.rawValue)
        result.replaceSubrange(tag.offset..<(tag.offset + 2), with: tag.bigEndian ? [0, value] : [value, 0])
        return result
    }
}

private struct HEIFLayout {
    private struct Box {
        let kind: String
        let start: Int
        let body: Range<Int>
    }

    /// One item's reference to a property.
    private struct Use {
        let item: Int
        let offset: Int
        /// Counted from 1.
        let property: Int
    }

    private let data: Data
    private let meta: Box
    private let properties: Box
    private let list: Box
    private let boxes: [Box]
    private var uses: [Use] = []
    /// Bytes of a reference: 1 or 2.
    private var useSize = 1
    /// The rotation of the picture, and of its gain map if that has one of its own.
    private let rotations: Set<Int>
    /// The rotation as it is now.
    private let turns: UInt8
    /// The combination of the picture and its gain map.
    private let combined: Int?

    /// - Parameter data: Indexed from 0.
    init?(_ data: Data) {
        self.data = data
        let reader = Reader(data: data)
        guard let meta = reader.find("meta", in: 0..<data.count), let properties = reader.find("iprp", in: meta.body.dropFirst(4)),
            let list = reader.find("ipco", in: properties.body), let map = reader.find("ipma", in: properties.body),
            let items = reader.find("iinf", in: meta.body.dropFirst(4)), let kinds = reader.itemKinds(items.body),
            let (uses, useSize) = reader.uses(map.body)
        else { return nil }
        (self.meta, self.properties, self.list, self.uses, self.useSize) = (meta, properties, list, uses, useSize)
        let boxes = reader.boxes(in: list.body)
        self.boxes = boxes
        let all = kinds.filter { $0.value == "tmap" }.map(\.key)
        combined = all.first
        // Tiles have no rotation, because the picture made of them has it.
        let used = uses.filter { $0.item != all.first && boxes.indices.contains($0.property - 1) && boxes[$0.property - 1].kind == "irot" }
        guard all.count <= 1, !used.isEmpty, Set(used.map(\.item)).count == used.count, used.allSatisfy({ boxes[$0.property - 1].body.count == 1 }),
            !boxes.contains(where: { $0.kind == "imir" })
        else { return nil }
        func turns(_ rotation: Int) -> UInt8 { data[boxes[rotation - 1].body.lowerBound] & 3 }

        guard let combined = all.first else {
            rotations = Set(used.map(\.property))
            self.turns = turns(used[0].property)
            guard rotations.count == 1 else { return nil }
            return
        }
        guard let parts = reader.parts(of: combined, meta.body.dropFirst(4)), parts.count == 2,
            let picture = used.first(where: { $0.item == parts[0] })?.property, let map = used.first(where: { $0.item == parts[1] })?.property
        else { return nil }
        self.turns = turns(picture)
        // macOS 15 leaves the gain map of a turned picture at 0. Readers go by the picture, so it can stay that way.
        let rotations: Set = turns(map) == turns(picture) ? [picture, map] : [picture]
        guard used.allSatisfy({ rotations.contains($0.property) || $0.item == parts[1] }) else { return nil }
        self.rotations = rotations
    }

    private func isUsed(_ use: Use, elsewhereThan item: Int) -> Bool { uses.contains { $0.property == use.property && $0.item != item } }

    func data(settingTurns turns: UInt8) -> Data? {
        var result = data
        for rotation in rotations { result[boxes[rotation - 1].body.lowerBound] = turns }
        guard let item = combined else { return result }

        // The combination: no rotation of its own, and width and height change places with every quarter turn.
        let own = uses.filter { $0.item == item && boxes.indices.contains($0.property - 1) }
        guard let size = own.first(where: { boxes[$0.property - 1].kind == "ispe" }), boxes[size.property - 1].body.count == 12 else { return nil }
        let turn = own.first { boxes[$0.property - 1].kind == "irot" }
        if let turn, data[boxes[turn.property - 1].body.lowerBound] & 3 != 0 { return nil }
        let sizeBody = boxes[size.property - 1].body
        var newSize = data[sizeBody]
        if (self.turns ^ turns) & 1 == 1 { newSize = data[sizeBody.prefix(4)] + data[sizeBody.suffix(4)] + data[sizeBody.dropFirst(4).prefix(4)] }

        var added = Data()
        var count = boxes.count
        func add(_ kind: String, _ body: Data, for use: Use) -> Bool {
            count += 1
            guard count < (useSize == 1 ? 0x80 : 0x8000) else { return false }
            added += Self.bytes(8 + body.count, 4) + Data(kind.utf8) + body
            // The highest bit says that readers must understand the property. It stays.
            let flag = data[use.offset] & 0x80
            result.replaceSubrange(use.offset..<(use.offset + useSize), with: Self.bytes(count, useSize))
            result[use.offset] |= flag
            return true
        }
        if isUsed(size, elsewhereThan: item) {
            guard newSize == data[sizeBody] || add("ispe", newSize, for: size) else { return nil }
        } else {
            result.replaceSubrange(sizeBody, with: newSize)
        }
        if let turn, rotations.contains(turn.property), turns != 0 { guard add("irot", Data([0]), for: turn) else { return nil } }
        return added.isEmpty ? result : insert(added, into: result)
    }

    /// Adds properties to the end of their list, and corrects every length and position that this changes.
    private func insert(_ added: Data, into data: Data) -> Data? {
        var result = data
        let end = list.body.upperBound
        guard let places = Reader(data: data).find("iloc", in: meta.body.dropFirst(4)).flatMap({ Reader(data: data).filePositions($0.body) }) else {
            return nil
        }
        for (offset, size, value) in places where value >= end {
            guard size == 8 || value + added.count <= UInt32.max else { return nil }
            result.replaceSubrange(offset..<(offset + size), with: Self.bytes(value + added.count, size))
        }
        for box in [meta, properties, list] {
            // A length in eight bytes, or up to the end of the file, is legal but not written by anyone here.
            guard box.body.lowerBound - box.start == 8, Reader(data: data).number(box.start, 4) != 0 else { return nil }
            result.replaceSubrange(box.start..<(box.start + 4), with: Self.bytes(box.body.upperBound - box.start + added.count, 4))
        }
        result.insert(contentsOf: added, at: end)
        return result
    }

    private static func bytes(_ value: Int, _ size: Int) -> Data { Data((0..<size).reversed().map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) }) }

    /// Reads numbers and boxes, which are a length, four letters and the contents.
    private struct Reader {
        let data: Data

        func number(_ offset: Int, _ size: Int) -> Int? {
            guard offset >= 0, offset + size <= data.count, size < 8 || data[offset] < 0x80 else { return nil }
            return data[offset..<(offset + size)].reduce(0) { $0 << 8 | Int($1) }
        }

        func boxes(in range: Range<Int>) -> [Box] {
            var (found, position): ([Box], Int) = ([], range.lowerBound)
            while position + 8 <= range.upperBound, var length = number(position, 4) {
                var header = 8
                if length == 1 {
                    guard let long = number(position + 8, 8) else { break }
                    (length, header) = (long, 16)
                } else if length == 0 {
                    length = range.upperBound - position
                }
                guard length >= header, length <= range.upperBound - position else { break }
                let kind = String(decoding: data[(position + 4)..<(position + 8)], as: UTF8.self)
                found.append(Box(kind: kind, start: position, body: (position + header)..<(position + length)))
                position += length
            }
            return found
        }

        func find(_ kind: String, in range: Range<Int>) -> Box? { boxes(in: range).first { $0.kind == kind } }

        /// What each item is, by its number.
        func itemKinds(_ list: Range<Int>) -> [Int: String]? {
            guard let version = number(list.lowerBound, 1) else { return nil }
            var kinds: [Int: String] = [:]
            for item in boxes(in: list.dropFirst(version == 0 ? 6 : 8)) where item.kind == "infe" {
                guard let version = number(item.body.lowerBound, 1), version >= 2 else { return nil }
                let size = version == 2 ? 2 : 4
                let kind = item.body.lowerBound + 6 + size
                guard let id = number(item.body.lowerBound + 4, size), kind + 4 <= item.body.upperBound else { return nil }
                kinds[id] = String(decoding: data[kind..<(kind + 4)], as: UTF8.self)
            }
            return kinds
        }

        func uses(_ map: Range<Int>) -> ([Use], size: Int)? {
            guard let version = number(map.lowerBound, 1), let flags = number(map.lowerBound + 1, 3), let count = number(map.lowerBound + 4, 4) else {
                return nil
            }
            let (idSize, size) = (version == 0 ? 2 : 4, flags & 1 == 0 ? 1 : 2)
            var (position, found): (Int, [Use]) = (map.lowerBound + 8, [])
            for _ in 0..<count {
                guard position + idSize < map.upperBound, let item = number(position, idSize), let uses = number(position + idSize, 1) else { return nil }
                position += idSize + 1
                for _ in 0..<uses {
                    guard position + size <= map.upperBound, let use = number(position, size) else { return nil }
                    found.append(Use(item: item, offset: position, property: use & (size == 1 ? 0x7F : 0x7FFF)))
                    position += size
                }
            }
            return (found, size)
        }

        /// The items that another one is made of.
        func parts(of item: Int, _ meta: Range<Int>) -> [Int]? {
            guard let references = find("iref", in: meta), let version = number(references.body.lowerBound, 1) else { return nil }
            let size = version == 0 ? 2 : 4
            for box in boxes(in: references.body.dropFirst(4)) where box.kind == "dimg" && number(box.body.lowerBound, size) == item {
                guard let count = number(box.body.lowerBound + size, 2) else { return nil }
                return (0..<count).compactMap { number(box.body.lowerBound + size + 2 + $0 * size, size) }
            }
            return nil
        }

        /// The numbers that say where in the file an item is.
        func filePositions(_ table: Range<Int>) -> [(offset: Int, size: Int, value: Int)]? {
            guard let version = number(table.lowerBound, 1), version <= 2, let sizes = number(table.lowerBound + 4, 2) else { return nil }
            let (offsetSize, lengthSize, baseSize, indexSize) = (sizes >> 12, sizes >> 8 & 15, sizes >> 4 & 15, version == 0 ? 0 : sizes & 15)
            let idSize = version == 2 ? 4 : 2
            guard [4, 8].contains(offsetSize), let count = number(table.lowerBound + 6, idSize) else { return nil }
            var (position, found): (Int, [(Int, Int, Int)]) = (table.lowerBound + 6 + idSize, [])
            for _ in 0..<count {
                position += idSize
                var method = 0
                if version > 0 {
                    guard let value = number(position, 2) else { return nil }
                    method = value & 15
                    position += 2
                }
                // Data in another file, and positions relative to a base, are not used by cameras.
                guard number(position, 2) == 0, baseSize == 0 || number(position + 2, baseSize) == 0, let extents = number(position + 2 + baseSize, 2) else {
                    return nil
                }
                position += 4 + baseSize
                for _ in 0..<extents {
                    position += indexSize
                    guard position + offsetSize + lengthSize <= table.upperBound, let value = number(position, offsetSize) else { return nil }
                    // Method 1 counts from a box that moves along.
                    if method == 0 { found.append((position, offsetSize, value)) } else if method != 1 { return nil }
                    position += offsetSize + lengthSize
                }
            }
            return found
        }
    }
}
