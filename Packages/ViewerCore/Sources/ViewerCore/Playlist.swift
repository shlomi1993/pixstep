import Foundation

/// The ordered pictures being browsed and the position in them.
public struct Playlist: Equatable, Sendable {
    public enum Source: Equatable, Sendable {
        /// Every picture in a folder. New files join.
        case folder(URL)
        /// Only the files that were opened together. New files do not join.
        case selection
    }

    public enum Step: Sendable { case next, previous, first, last }

    /// What an update did to the current picture.
    public enum Change: Equatable, Sendable {
        case unchanged
        /// The same picture under a new name, or with new contents.
        case refreshed
        /// The current picture is gone and a neighbor took its place, or nothing is left.
        case replaced
    }

    public private(set) var items: [ImageItem]
    public private(set) var index: Int?
    public let source: Source
    public var wraps: Bool

    public init(items: [ImageItem], currentIndex: Int? = 0, source: Source, wraps: Bool = true) {
        self.items = items
        self.source = source
        self.wraps = wraps
        self.index = items.isEmpty ? nil : min(max(currentIndex ?? 0, 0), items.count - 1)
    }

    public var current: ImageItem? { index.map { items[$0] } }
    public var count: Int { items.count }
    /// Counted from 1, for display.
    public var position: Int? { index.map { $0 + 1 } }

    public var canGoNext: Bool { index.map { items.count > 1 && (wraps || $0 < items.count - 1) } ?? false }
    public var canGoPrevious: Bool { index.map { items.count > 1 && (wraps || $0 > 0) } ?? false }

    // MARK: Moving

    /// Moves and returns whether the current picture changed.
    @discardableResult
    public mutating func move(_ step: Step) -> Bool {
        switch step {
        case .next: return move(by: 1)
        case .previous: return move(by: -1)
        case .first: return select(0)
        case .last: return select(items.count - 1)
        }
    }

    @discardableResult
    public mutating func move(by offset: Int) -> Bool {
        guard let index, let target = target(from: index, offset: offset) else { return false }
        return select(target)
    }

    @discardableResult
    public mutating func select(_ newIndex: Int) -> Bool {
        guard items.indices.contains(newIndex), newIndex != index else { return false }
        index = newIndex
        return true
    }

    /// Moves to a file by path. Returns false if it is not in the list.
    @discardableResult
    public mutating func select(path: String) -> Bool {
        guard let found = items.firstIndex(where: { $0.url.path == path }) else { return false }
        index = found
        return true
    }

    private func target(from index: Int, offset: Int) -> Int? {
        let raw = index + offset
        if wraps { return ((raw % items.count) + items.count) % items.count }
        return min(max(raw, 0), items.count - 1)
    }

    /// The pictures worth loading in advance: more in the direction of travel, nearest first.
    public func neighbors(ahead: Int, behind: Int, movingForward: Bool = true) -> [ImageItem] {
        guard let index, items.count > 1 else { return [] }
        let direction = movingForward ? 1 : -1
        let offsets = (1...max(ahead, 1)).prefix(ahead).map { $0 * direction } + (1...max(behind, 1)).prefix(behind).map { -$0 * direction }
        var seen: Set<Int> = [index]
        return offsets.compactMap { offset in
            let raw = index + offset
            guard wraps || items.indices.contains(raw), let target = target(from: index, offset: offset), seen.insert(target).inserted else { return nil }
            return items[target]
        }
    }

    // MARK: Changing the list

    /// Replaces the list with a new, already sorted one and keeps the current picture.
    ///
    /// The current picture is found by path, then by file ID in case it was renamed. If it is gone, the next
    /// surviving neighbor takes its place, or the previous one if there is none after it.
    @discardableResult
    public mutating func update(with newItems: [ImageItem]) -> Change {
        guard let index else {
            items = newItems
            self.index = newItems.isEmpty ? nil : 0
            return newItems.isEmpty ? .unchanged : .replaced
        }
        let old = items
        let current = old[index]
        items = newItems

        let positions = Dictionary(newItems.enumerated().map { ($1.url.path, $0) }, uniquingKeysWith: { first, _ in first })
        if let same = positions[current.url.path] {
            self.index = same
            return newItems[same].version == current.version ? .unchanged : .refreshed
        }
        if let id = current.fileID, let renamed = newItems.firstIndex(where: { $0.fileID == id }) {
            self.index = renamed
            return .refreshed
        }
        let candidates = [Array(old[(index + 1)...]), old[..<index].reversed()].joined()
        let survivor = candidates.lazy.compactMap { positions[$0.url.path] }.first
        self.index = survivor ?? (newItems.isEmpty ? nil : min(index, newItems.count - 1))
        return .replaced
    }

    /// Swaps in new attributes for a file that is already in the list, without moving anything.
    public mutating func replace(_ item: ImageItem) {
        if let found = items.firstIndex(where: { $0.url.path == item.url.path }) { items[found] = item }
    }

    /// Takes the current picture out. The next one becomes current, or the first one after the end when wrapping.
    @discardableResult
    public mutating func removeCurrent() -> ImageItem? {
        guard let index else { return nil }
        let removed = items.remove(at: index)
        if items.isEmpty {
            self.index = nil
        } else if index >= items.count {
            self.index = wraps ? 0 : items.count - 1
        }
        return removed
    }
}
