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

    public init(imageSize: CGSize, viewSize: CGSize) {
        self.imageSize = imageSize
        self.viewSize = viewSize
        self.zoom = 1
        self.isFit = true
        self.offset = .zero
        zoom = fitZoom
    }

    /// Shrinks to fit, but never enlarges.
    public var fitZoom: CGFloat {
        guard imageSize.width > 0, imageSize.height > 0, viewSize.width > 0, viewSize.height > 0 else { return 1 }
        return min(1, viewSize.width / imageSize.width, viewSize.height / imageSize.height)
    }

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
        let clamped = min(max(newZoom, fitZoom), Self.maximumZoom)
        let ratio = clamped / zoom
        offset = CGPoint(x: anchor.x - (anchor.x - offset.x) * ratio, y: anchor.y - (anchor.y - offset.y) * ratio)
        zoom = clamped
        isFit = clamped <= fitZoom
        clampOffset()
    }

    public mutating func zoomIn(anchor: CGPoint = .zero) { setZoom(zoom * Self.step, anchor: anchor) }
    public mutating func zoomOut(anchor: CGPoint = .zero) { setZoom(zoom / Self.step, anchor: anchor) }

    /// Switches between fit and actual size. A picture that already fits at 100% goes to 200%, so it always does something.
    public mutating func toggleFit(anchor: CGPoint = .zero) {
        if isFit { setZoom(fitZoom < 1 ? 1 : 2, anchor: anchor) } else { fit() }
    }

    public mutating func pan(by delta: CGPoint) {
        offset = CGPoint(x: offset.x + delta.x, y: offset.y + delta.y)
        clampOffset()
    }

    public mutating func resize(to size: CGSize) {
        viewSize = size
        if isFit || zoom < fitZoom { fit() } else { clampOffset() }
    }

    /// Swaps the picture for another version of itself, or for its rotated self, and keeps the zoom mode.
    public mutating func setImageSize(_ size: CGSize) {
        imageSize = size
        if isFit || zoom < fitZoom { fit() } else { clampOffset() }
    }

    private mutating func clampOffset() {
        let size = displayedSize
        let limitX = max(0, (size.width - viewSize.width) / 2)
        let limitY = max(0, (size.height - viewSize.height) / 2)
        offset = CGPoint(x: min(max(offset.x, -limitX), limitX), y: min(max(offset.y, -limitY), limitY))
    }

    // MARK: Slider

    /// The zoom slider moves evenly in powers, from fit (0) to the maximum (1).
    public var sliderValue: CGFloat {
        let range = log(Self.maximumZoom / fitZoom)
        return range > 0 ? log(zoom / fitZoom) / range : 0
    }

    public mutating func setSliderValue(_ value: CGFloat) {
        setZoom(fitZoom * exp(min(max(value, 0), 1) * log(Self.maximumZoom / fitZoom)))
    }
}
