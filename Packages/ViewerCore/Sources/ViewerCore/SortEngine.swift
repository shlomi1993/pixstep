import Foundation

public enum SortKey: String, CaseIterable, Codable, Sendable {
    case name, dateModified, dateCreated, dateTaken, size, kind
}

public struct PictureOrder: Hashable, Codable, Sendable {
    public var key: SortKey
    public var ascending: Bool

    public init(_ key: SortKey = .name, ascending: Bool = true) {
        self.key = key
        self.ascending = ascending
    }
}

/// Orders pictures. Ties fall back to the name and then the path, always ascending, so the result never depends
/// on the order in which the file system listed the files.
public enum SortEngine {
    /// - Parameter datesTaken: EXIF dates by path. Pictures without one use their modification date.
    public static func sorted(_ items: [ImageItem], by order: PictureOrder, datesTaken: [String: Date] = [:]) -> [ImageItem] {
        let kinds =
            order.key == .kind
            ? Dictionary(Set(items.map(\.typeIdentifier)).map { ($0, SupportedTypes.kindDescription(for: $0)) }, uniquingKeysWith: { a, _ in a }) : [:]

        func primary(_ a: ImageItem, _ b: ImageItem) -> ComparisonResult {
            switch order.key {
            case .name: return a.name.localizedStandardCompare(b.name)
            case .dateModified: return a.modified.compare(b.modified)
            case .dateCreated: return a.created.compare(b.created)
            case .dateTaken: return (datesTaken[a.id] ?? a.modified).compare(datesTaken[b.id] ?? b.modified)
            case .size: return a.size == b.size ? .orderedSame : (a.size < b.size ? .orderedAscending : .orderedDescending)
            case .kind: return kinds[a.typeIdentifier, default: ""].localizedStandardCompare(kinds[b.typeIdentifier, default: ""])
            }
        }

        return items.sorted { a, b in
            let result = primary(a, b)
            if result != .orderedSame { return (result == .orderedAscending) == order.ascending }
            let byName = order.key == .name ? .orderedSame : a.name.localizedStandardCompare(b.name)
            if byName != .orderedSame { return byName == .orderedAscending }
            return a.url.path.utf8.lexicographicallyPrecedes(b.url.path.utf8)
        }
    }
}

/// Remembers the sort order per folder, with a default for folders the user never sorted.
public final class SortMemory {
    private static let foldersKey = "sortByFolder"
    private static let defaultKey = "defaultSort"
    private static let limit = 500
    private let defaults: UserDefaults

    public init(defaults: UserDefaults) { self.defaults = defaults }

    public var defaultOrder: PictureOrder {
        get { defaults.string(forKey: Self.defaultKey).flatMap(Self.decode) ?? PictureOrder() }
        set { defaults.set(Self.encode(newValue), forKey: Self.defaultKey) }
    }

    public func order(for folder: URL) -> PictureOrder {
        entries.first { $0.hasSuffix("|" + folder.path) }.flatMap { Self.decode(String($0.prefix { $0 != "|" })) } ?? defaultOrder
    }

    public func setOrder(_ order: PictureOrder, for folder: URL) {
        let others = entries.filter { !$0.hasSuffix("|" + folder.path) }
        defaults.set(Array(([Self.encode(order) + "|" + folder.path] + others).prefix(Self.limit)), forKey: Self.foldersKey)
    }

    public func forgetFolders() { defaults.removeObject(forKey: Self.foldersKey) }

    /// "key,direction|folder path", most recent first.
    private var entries: [String] { defaults.stringArray(forKey: Self.foldersKey) ?? [] }

    private static func encode(_ order: PictureOrder) -> String { "\(order.key.rawValue),\(order.ascending ? "asc" : "desc")" }

    private static func decode(_ text: String) -> PictureOrder? {
        let parts = text.split(separator: ",")
        guard parts.count == 2, let key = SortKey(rawValue: String(parts[0])) else { return nil }
        return PictureOrder(key, ascending: parts[1] == "asc")
    }
}
