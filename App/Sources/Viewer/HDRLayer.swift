import AppKit
import ViewerCore

/// The picture on screen once more, with its highlights brighter than white.
///
/// The normal version shows first, because it is there at once. This one fades in on top of it if the user stays on the picture.
@MainActor
final class HDRLayer: CALayer {
    private struct Request: Equatable {
        let version: ImageItem.Version
        let maxPixel: Int?
    }

    private var request: Request?
    private var work: DispatchWorkItem?
    /// One at a time. Requests that were given up before their turn are skipped.
    private static let queue = DispatchQueue(label: "Pixstep.hdr", qos: .userInitiated)

    nonisolated override init() {
        super.init()
        MainActor.assumeIsolated {
            contentsGravity = .resize
            minificationFilter = .trilinear
        }
    }

    /// Core Animation copies layers this way while animating.
    nonisolated override init(layer: Any) { super.init(layer: layer) }
    @available(*, unavailable) nonisolated required init?(coder: NSCoder) { fatalError("not used") }

    /// How many times brighter than white a screen can get. Tests replace this, because it differs from Mac to Mac.
    static var headroom: (NSScreen?) -> CGFloat = { $0?.maximumPotentialExtendedDynamicRangeColorComponentValue ?? 1 }

    /// Shows the HDR version of a picture if it has one, and if the screen and the user's settings allow it.
    /// - Parameters:
    ///   - image: The normal version, which is already on screen.
    ///   - delay: Skips pictures that the user only passes by.
    func show(_ item: ImageItem, over image: DecodedImage, on screen: NSScreen?, after delay: TimeInterval = 0.15) {
        guard Preferences.showsHDR, Self.headroom(screen) > 1, image.video == nil, !image.isAnimated, ImageDecoder.canDecodeInFull(image.pixelSize) else {
            return clear()
        }
        let request = Request(version: item.version, maxPixel: image.resolution < 1 ? max(image.cgImage.width, image.cgImage.height) : nil)
        guard request != self.request else { return }
        // The same picture in another size stays until the new one is there.
        if request.version != self.request?.version { clear() }
        self.request = request
        stopLoading()
        let work = DispatchWorkItem { [weak self] in
            let bitmap = ImageDecoder.decodeHDR(item.url, page: item.page, maxPixel: request.maxPixel)
            DispatchQueue.main.async { [weak self] in
                if let self, let bitmap, self.request == request { self.fadeIn(bitmap) }
            }
        }
        self.work = work
        Self.queue.asyncAfter(deadline: .now() + delay, execute: work)
    }

    /// Leaves the picture as it is, but loads nothing more.
    func stopLoading() {
        work?.cancel()
        work = nil
    }

    func clear() {
        stopLoading()
        request = nil
        guard contents != nil else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        removeAllAnimations()
        contents = nil
        // Otherwise the screen stays in its brighter mode.
        wantsExtendedDynamicRangeContent = false
        CATransaction.commit()
    }

    private func fadeIn(_ bitmap: Bitmap) {
        let isFirst = contents == nil
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        wantsExtendedDynamicRangeContent = true
        contents = bitmap.contents
        CATransaction.commit()
        guard isFirst, Preferences.animates else { return }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.toValue = 1
        fade.duration = 0.25
        add(fade, forKey: "opacity")
    }
}
