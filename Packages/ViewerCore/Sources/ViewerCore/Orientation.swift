import CoreGraphics

/// The eight EXIF orientations: how stored pixels must be turned to look right.
public enum Orientation: UInt32, CaseIterable, Sendable {
    case up = 1
    case upMirrored, down, downMirrored, leftMirrored, right, rightMirrored, left

    public init(exif value: UInt32?) { self = value.flatMap(Orientation.init(rawValue:)) ?? .up }

    /// Whether width and height trade places.
    public var swapsAxes: Bool { rawValue >= 5 }

    public func orientedSize(_ size: CGSize) -> CGSize { swapsAxes ? CGSize(width: size.height, height: size.width) : size }

    /// The orientation after also turning the displayed picture clockwise by a number of quarter turns.
    public func rotated(quarterTurns: Int) -> Orientation {
        var result = self
        for _ in 0..<(((quarterTurns % 4) + 4) % 4) { result = result.rotatedClockwise }
        return result
    }

    private var rotatedClockwise: Orientation {
        switch self {
        case .up: return .right
        case .right: return .down
        case .down: return .left
        case .left: return .up
        case .upMirrored: return .rightMirrored
        case .rightMirrored: return .downMirrored
        case .downMirrored: return .leftMirrored
        case .leftMirrored: return .upMirrored
        }
    }

    /// Maps stored pixels to displayed pixels. Both have their origin at the top left, with y pointing down.
    public func transform(storedSize size: CGSize) -> CGAffineTransform {
        let w = size.width
        let h = size.height
        switch self {
        case .up: return .identity
        case .upMirrored: return CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: w, ty: 0)
        case .down: return CGAffineTransform(a: -1, b: 0, c: 0, d: -1, tx: w, ty: h)
        case .downMirrored: return CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: h)
        case .leftMirrored: return CGAffineTransform(a: 0, b: 1, c: 1, d: 0, tx: 0, ty: 0)
        case .right: return CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: h, ty: 0)
        case .rightMirrored: return CGAffineTransform(a: 0, b: -1, c: -1, d: 0, tx: h, ty: w)
        case .left: return CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: w)
        }
    }
}
