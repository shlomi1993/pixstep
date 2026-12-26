import Foundation
import ImageIO

/// Timing of an animated picture.
public struct AnimationInfo: Equatable, Sendable {
    public let delays: [TimeInterval]
    /// 0 means forever.
    public let loopCount: Int

    private static let formats: [(type: String, dictionary: CFString, unclamped: CFString, delay: CFString, loops: CFString)] = [
        (
            "com.compuserve.gif", kCGImagePropertyGIFDictionary, kCGImagePropertyGIFUnclampedDelayTime, kCGImagePropertyGIFDelayTime,
            kCGImagePropertyGIFLoopCount
        ),
        ("public.png", kCGImagePropertyPNGDictionary, kCGImagePropertyAPNGUnclampedDelayTime, kCGImagePropertyAPNGDelayTime, kCGImagePropertyAPNGLoopCount),
        (
            "org.webmproject.webp", kCGImagePropertyWebPDictionary, kCGImagePropertyWebPUnclampedDelayTime, kCGImagePropertyWebPDelayTime,
            kCGImagePropertyWebPLoopCount
        ),
        (
            "public.heics", kCGImagePropertyHEICSDictionary, kCGImagePropertyHEICSUnclampedDelayTime, kCGImagePropertyHEICSDelayTime,
            kCGImagePropertyHEICSLoopCount
        ),
    ]

    public init(delays: [TimeInterval], loopCount: Int) {
        self.delays = delays
        self.loopCount = loopCount
    }

    static func isAnimated(_ source: CGImageSource) -> Bool {
        guard CGImageSourceGetCount(source) > 1, let type = CGImageSourceGetType(source) as String? else { return false }
        return formats.contains { $0.type == type }
    }

    /// Browsers and Finder treat a delay of 10 ms or less as 100 ms, because many old GIFs rely on it.
    static func effectiveDelay(_ seconds: Double?) -> TimeInterval {
        guard let seconds, seconds > 0.0101 else { return 0.1 }
        return seconds
    }

    init?(source: CGImageSource) {
        guard Self.isAnimated(source), let type = CGImageSourceGetType(source) as String?, let format = Self.formats.first(where: { $0.type == type }) else {
            return nil
        }
        let file = (CGImageSourceCopyProperties(source, nil) as? [CFString: Any])?[format.dictionary] as? [CFString: Any]
        loopCount = (file?[format.loops] as? NSNumber)?.intValue ?? 0
        delays = (0..<CGImageSourceGetCount(source)).map { index in
            let frame = (CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any])?[format.dictionary] as? [CFString: Any]
            let value = (frame?[format.unclamped] ?? frame?[format.delay]) as? NSNumber
            return Self.effectiveDelay(value?.doubleValue)
        }
    }
}

/// Gives access to the frames of an animated picture. Use from one queue at a time.
public final class AnimationFrames: @unchecked Sendable {
    public let info: AnimationInfo
    private let source: CGImageSource

    public init?(url: URL) {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), let info = AnimationInfo(source: source) else { return nil }
        self.source = source
        self.info = info
    }

    public func frame(_ index: Int) -> Bitmap? {
        CGImageSourceCreateImageAtIndex(source, index, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary).map(Bitmap.init)
    }
}
