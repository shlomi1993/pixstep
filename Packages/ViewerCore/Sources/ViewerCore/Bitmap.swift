import CoreGraphics
import Foundation
import IOSurface

/// Pixels in memory that is shared with the window server.
///
/// Core Animation copies a `CGImage` on the main thread when it is first shown, which takes about 40 ms for a screen-sized
/// photo and doubles its memory. An `IOSurface` is shown as it is.
public struct Bitmap: @unchecked Sendable {
    /// For drawing and exporting. Uses the same memory as `contents`.
    public let cgImage: CGImage
    /// For `CALayer.contents`.
    public let contents: Any
    /// Memory used, in bytes.
    public let cost: Int

    /// Copies an image, converting unusual pixel formats to 8-bit RGB. Call it in the background.
    public init(_ image: CGImage) { self = Self(drawing: image, orientation: .up) ?? Self(unshared: image) }

    /// Draws an image upright. An image that was not decoded yet is decoded straight into the shared memory, without another copy.
    init?(drawing image: CGImage, orientation: Orientation) {
        let opaque = [.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo)
        let stored = CGSize(width: image.width, height: image.height)
        let upright = orientation.orientedSize(stored)
        for space in Self.spaces(for: image) {
            let bitmap = Self(width: Int(upright.width), height: Int(upright.height), space: space, opaque: opaque) { context in
                context.setBlendMode(.copy)
                context.interpolationQuality = .none
                if orientation != .up {
                    // The orientation is defined with y pointing down.
                    context.concatenate(CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: upright.height))
                    context.concatenate(orientation.transform(storedSize: stored))
                    context.concatenate(CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: stored.height))
                }
                context.draw(image, in: CGRect(origin: .zero, size: stored))
            }
            if let bitmap {
                self = bitmap
                return
            }
        }
        return nil
    }

    /// Whether every sampled pixel is still empty. A damaged file leaves no other trace when it is decoded while drawing.
    var looksEmpty: Bool {
        guard let surface = contents as? IOSurface else { return false }
        return (0..<25).allSatisfy { sample in
            let (x, y) = ((sample % 5 * 2 + 1) * surface.width / 10, (sample / 5 * 2 + 1) * surface.height / 10)
            return surface.baseAddress.load(fromByteOffset: y * surface.bytesPerRow + x * 4, as: UInt32.self) == 0
        }
    }

    private init(unshared image: CGImage) {
        cgImage = image
        contents = image
        cost = image.bytesPerRow * image.height
    }

    /// Draws a new bitmap. Returns nil if there is no memory for it, or if the color space cannot be drawn in.
    /// - Parameter opaque: The caller fills every pixel, so the result needs no transparency.
    init?(width: Int, height: Int, space: CGColorSpace, opaque: Bool, draw: (CGContext) -> Void) {
        guard let surface = Self.surface(width: width, height: height, bytesPerPixel: 4, format: 0x4247_5241) else { return nil }
        let order = CGBitmapInfo.byteOrder32Little.rawValue
        surface.lock(options: [], seed: nil)
        defer { surface.unlock(options: [], seed: nil) }
        guard
            // Alpha is written even for opaque pictures, because the window server reads it.
            let context = CGContext(
                data: surface.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: surface.bytesPerRow, space: space,
                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | order)
        else { return nil }
        // New surfaces are all zero, which is transparent.
        draw(context)
        let alpha: CGImageAlphaInfo = opaque ? .noneSkipFirst : .premultipliedFirst
        self.init(surface, space: space, bitsPerComponent: 8, info: CGBitmapInfo(rawValue: alpha.rawValue | order))
    }

    /// Lets the graphics processor fill a bitmap whose values may go beyond 1, which is plain white. They are linear, 16-bit
    /// floating point, red first, with premultiplied alpha.
    /// - Parameter fill: Returns false if it failed.
    init?(brightWidth width: Int, height: Int, fill: (IOSurface, CGColorSpace) -> Bool) {
        let space = CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3)!
        guard let surface = Self.surface(width: width, height: height, bytesPerPixel: 8, format: 0x5247_6841), fill(surface, space) else { return nil }
        // Intel Macs can have graphics cards with memory of their own. This copies the result to where `cgImage` reads it.
        surface.lock(options: .readOnly, seed: nil)
        surface.unlock(options: .readOnly, seed: nil)
        let info = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder16Little.rawValue
        self.init(surface, space: space, bitsPerComponent: 16, info: CGBitmapInfo(rawValue: info))
    }

    private static func surface(width: Int, height: Int, bytesPerPixel: Int, format: UInt32) -> IOSurface? {
        IOSurface(properties: [
            .width: width, .height: height, .bytesPerElement: bytesPerPixel, .pixelFormat: format,
            .bytesPerRow: IOSurfaceAlignProperty(kIOSurfaceBytesPerRow, width * bytesPerPixel),
        ])
    }

    private init?(_ surface: IOSurface, space: CGColorSpace, bitsPerComponent: Int, info: CGBitmapInfo) {
        guard let profile = space.copyPropertyList() else { return nil }
        IOSurfaceSetValue(unsafeBitCast(surface, to: IOSurfaceRef.self), kIOSurfaceColorSpace, profile)

        // The image keeps the surface alive.
        let owner = Unmanaged.passRetained(surface)
        let size = surface.bytesPerRow * surface.height
        let provider = CGDataProvider(dataInfo: owner.toOpaque(), data: surface.baseAddress, size: size) { info, _, _ in
            info.map { Unmanaged<IOSurface>.fromOpaque($0).release() }
        }
        guard let provider else {
            owner.release()
            return nil
        }
        guard
            let image = CGImage(
                width: surface.width, height: surface.height, bitsPerComponent: bitsPerComponent, bitsPerPixel: bitsPerComponent * 4,
                bytesPerRow: surface.bytesPerRow, space: space, bitmapInfo: info, provider: provider, decode: nil, shouldInterpolate: true,
                intent: .defaultIntent)
        else { return nil }
        cgImage = image
        contents = surface
        cost = surface.allocationSize
    }

    /// The picture's own color space if it can be drawn in, else one that is large enough for its colors.
    private static func spaces(for image: CGImage) -> [CGColorSpace] {
        let wide = image.bitsPerComponent > 8 || image.colorSpace?.model == .cmyk || image.colorSpace?.isWideGamutRGB == true
        let fallback = CGColorSpace(name: wide ? CGColorSpace.displayP3 : CGColorSpace.sRGB)!
        guard let own = image.colorSpace, own.model == .rgb, own.supportsOutput, !CGColorSpaceUsesExtendedRange(own) else { return [fallback] }
        return [own, fallback]
    }
}
