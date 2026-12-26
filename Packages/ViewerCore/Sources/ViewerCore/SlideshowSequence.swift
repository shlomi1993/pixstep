import Foundation

public enum SlideshowSpeed: String, CaseIterable, Codable, Sendable {
    case slow, medium, fast

    public var seconds: TimeInterval {
        switch self {
        case .slow: return 10
        case .medium: return 5
        case .fast: return 3
        }
    }
}

/// The order in which a slide show visits a list of pictures.
public struct SlideshowSequence: Sendable {
    public private(set) var order: [Int]
    public private(set) var position: Int
    public private(set) var shuffled: Bool
    public var loops: Bool

    /// - Parameter start: The picture to begin with, also when shuffled.
    public init(count: Int, start: Int, shuffled: Bool = false, loops: Bool = true, using generator: inout some RandomNumberGenerator) {
        self.loops = loops
        self.shuffled = shuffled
        self.order = Array(0..<max(count, 0))
        self.position = min(max(start, 0), max(count - 1, 0))
        if shuffled { shuffle(using: &generator) }
    }

    public var current: Int? { order.indices.contains(position) ? order[position] : nil }

    /// Moves on, or returns nil at the end of a show that does not loop.
    public mutating func advance(using generator: inout some RandomNumberGenerator) -> Int? {
        guard !order.isEmpty else { return nil }
        if position + 1 < order.count {
            position += 1
        } else {
            guard loops else { return nil }
            if shuffled, order.count > 1 {
                // A new round in a new order, without repeating the picture just shown.
                let last = order[position]
                order.shuffle(using: &generator)
                if order[0] == last { order.swapAt(0, order.count - 1) }
            }
            position = 0
        }
        return current
    }

    public mutating func goBack() -> Int? {
        guard !order.isEmpty else { return nil }
        if position > 0 { position -= 1 } else if loops { position = order.count - 1 }
        return current
    }

    /// Turns shuffling on or off while staying on the current picture.
    public mutating func setShuffled(_ on: Bool, using generator: inout some RandomNumberGenerator) {
        guard on != shuffled, let current else { return }
        shuffled = on
        if on {
            shuffle(using: &generator)
        } else {
            order.sort()
            position = current
        }
    }

    /// The picture after the current one, for loading in advance.
    public var upcoming: Int? {
        if position + 1 < order.count { return order[position + 1] }
        return loops && !shuffled ? order.first : nil
    }

    private mutating func shuffle(using generator: inout some RandomNumberGenerator) {
        guard let current else { return }
        order.shuffle(using: &generator)
        if let found = order.firstIndex(of: current) { order.swapAt(0, found) }
        position = 0
    }
}
