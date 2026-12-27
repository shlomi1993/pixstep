import CoreGraphics

/// Zoom and pan arithmetic, in view points. The picture is always positioned by its center.
public struct Viewport: Equatable, Sendable {
    public static let maximumZoom: CGFloat = 16
    /// Each press of zoom in or out multiplies by this.
    public static let step: CGFloat = 1.25

    /// The picture's size in points at 100%, after rotation.
    public private(set) var imageSize: CGSize
    public private(set) var viewSize: CGSize
    /// 1 means actual size.
    public private(set) var zoom: CGFloat
    /// Whether the picture follows the window size.
    public private(set) var isFit: Bool
    /// The picture's center relative to the view's center.
    public private(set) var offset: CGPoint
    /// Whether best fit may enlarge. Videos fill the window, as in every player. Pictures do not, as in Windows.
    public let enlarges: Bool

    public init(imageSize: CGSize, viewSize: CGSize, enlarges: Bool = false) {
        self.enlarges = enlarges
        self.imageSize = imageSize
        self.viewSize = viewSize
        self.zoom = 1
        self.isFit = true
        self.offset = .zero
        zoom = fitZoom
    }

    /// Shrinks to fit. Enlarges only if asked to.
    public var fitZoom: CGFloat {
        guard imageSize.width > 0, imageSize.height > 0, viewSize.width > 0, viewSize.height > 0 else { return 1 }
        return min(enlarges ? Self.maximumZoom : 1, viewSize.width / imageSize.width, viewSize.height / imageSize.height)
    }

    /// Best fit, or 100% if that is smaller.
    public var minimumZoom: CGFloat { min(1, fitZoom) }

    public var displayedSize: CGSize { CGSize(width: imageSize.width * zoom, height: imageSize.height * zoom) }

    /// Where the picture is, with the view's origin at one corner.
    public var imageFrame: CGRect {
        let size = displayedSize
        return CGRect(
            x: viewSize.width / 2 + offset.x - size.width / 2, y: viewSize.height / 2 + offset.y - size.height / 2, width: size.width, height: size.height)
    }

    /// Half a point of slack, so rounding does not make a fitted picture draggable.
    public var canPan: Bool { displayedSize.width > viewSize.width + 0.5 || displayedSize.height > viewSize.height + 0.5 }

    /// The visible part of the picture, from 0 to 1 on each axis.
    public var visibleFraction: CGRect {
        let frame = imageFrame
        let visible = frame.intersection(CGRect(origin: .zero, size: viewSize))
        guard !visible.isNull, frame.width > 0, frame.height > 0 else { return .zero }
        return CGRect(
            x: (visible.minX - frame.minX) / frame.width, y: (visible.minY - frame.minY) / frame.height, width: visible.width / frame.width,
            height: visible.height / frame.height)
    }

    public mutating func fit() {
        isFit = true
        zoom = fitZoom
        offset = .zero
    }

    /// Zooms while keeping the picture under `anchor` in place. The anchor is relative to the view's center.
    public mutating func setZoom(_ newZoom: CGFloat, anchor: CGPoint = .zero) {
        let clamped = min(max(newZoom, minimumZoom), Self.maximumZoom)
        let ratio = clamped / zoom
        offset = CGPoint(x: anchor.x - (anchor.x - offset.x) * ratio, y: anchor.y - (anchor.y - offset.y) * ratio)
        zoom = clamped
        isFit = abs(clamped / fitZoom - 1) < 0.0001
        clampOffset()
    }

    public mutating func zoomIn(anchor: CGPoint = .zero) { setZoom(zoom * Self.step, anchor: anchor) }
    public mutating func zoomOut(anchor: CGPoint = .zero) { setZoom(zoom / Self.step, anchor: anchor) }

    /// Switches between fit and actual size. Goes to 200% if both are the same, so it always does something.
    public mutating func toggleFit(anchor: CGPoint = .zero) {
        if isFit { setZoom(fitZoom == 1 ? 2 : 1, anchor: anchor) } else { fit() }
    }

    public mutating func pan(by delta: CGPoint) {
        offset = CGPoint(x: offset.x + delta.x, y: offset.y + delta.y)
        clampOffset()
    }

    public mutating func resize(to size: CGSize) {
        viewSize = size
        if isFit || zoom < minimumZoom { fit() } else { clampOffset() }
    }

    /// Swaps the picture for another version of itself, or for its rotated self, and keeps the zoom mode.
    public mutating func setImageSize(_ size: CGSize) {
        imageSize = size
        if isFit || zoom < minimumZoom { fit() } else { clampOffset() }
    }

    private mutating func clampOffset() {
        let size = displayedSize
        let limitX = max(0, (size.width - viewSize.width) / 2)
        let limitY = max(0, (size.height - viewSize.height) / 2)
        offset = CGPoint(x: min(max(offset.x, -limitX), limitX), y: min(max(offset.y, -limitY), limitY))
    }

    // MARK: Slider

    /// The zoom slider moves evenly in powers, from the smallest (0) to the largest (1).
    public var sliderValue: CGFloat {
        let range = log(Self.maximumZoom / minimumZoom)
        return range > 0 ? log(zoom / minimumZoom) / range : 0
    }

    public mutating func setSliderValue(_ value: CGFloat) {
        setZoom(minimumZoom * exp(min(max(value, 0), 1) * log(Self.maximumZoom / minimumZoom)))
    }
}
