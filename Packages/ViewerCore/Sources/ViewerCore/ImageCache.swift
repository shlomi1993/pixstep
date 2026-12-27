import Foundation

/// Keeps decoded pictures up to a memory limit and drops the least recently used first.
public final class ImageCache: @unchecked Sendable {
    public enum Entry: Sendable {
        case image(DecodedImage)
        /// Remembered so that a damaged file is not loaded in advance again and again. Going to it does try again.
        case failure(DecodeError)

        var cost: Int {
            if case .image(let image) = self { return image.cost }
            return 0
        }
    }

    private struct Slot {
        var entry: Entry
        var lastUse: UInt64
    }

    private struct State {
        var slots: [ImageItem.Version: Slot] = [:]
        var cost = 0
        var clock: UInt64 = 0
    }

    public let costLimit: Int
    private let state = Locked(State())

    public init(costLimit: Int = ImageCache.recommendedLimit) { self.costLimit = costLimit }

    /// 1/32 of memory, between 256 MB and 1 GB.
    public static var recommendedLimit: Int { min(max(Int(ProcessInfo.processInfo.physicalMemory / 32), 256 << 20), 1 << 30) }

    public var totalCost: Int { state.withLock { $0.cost } }
    public var count: Int { state.withLock { $0.slots.count } }

    public func entry(for key: ImageItem.Version) -> Entry? {
        state.withLock { state in
            guard state.slots[key] != nil else { return nil }
            state.clock += 1
            state.slots[key]!.lastUse = state.clock
            return state.slots[key]!.entry
        }
    }

    /// Checks without counting as a use.
    public func contains(_ key: ImageItem.Version) -> Bool { state.withLock { $0.slots[key] != nil } }

    public func insert(_ entry: Entry, for key: ImageItem.Version) {
        state.withLock { state in
            state.clock += 1
            state.cost += entry.cost - (state.slots[key]?.entry.cost ?? 0)
            state.slots[key] = Slot(entry: entry, lastUse: state.clock)
            // The newest entry stays even if it is larger than the limit on its own: it is about to be displayed.
            while state.cost > costLimit,
                let oldest = state.slots.filter({ $0.key != key && $0.value.entry.cost > 0 }).min(by: { $0.value.lastUse < $1.value.lastUse })
            {
                state.cost -= oldest.value.entry.cost
                state.slots[oldest.key] = nil
            }
        }
    }

    public func remove(_ key: ImageItem.Version) {
        state.withLock { state in
            state.cost -= state.slots[key]?.entry.cost ?? 0
            state.slots[key] = nil
        }
    }

    public func removeAll() { state.withLock { $0 = State() } }
}
