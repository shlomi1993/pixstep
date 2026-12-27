import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import ImageIO

/// Pictures with parts brighter than white, which is 1.
extension Fixtures {
    public enum HDRFormat: String, CaseIterable {
        /// A normal picture with a map of how much brighter each part is, as phones store it. Writing one needs macOS 15.
        case gainMapJPEG = "gain.jpg"
        case gainMapHEIC = "gain.heic"
        case pq = "pq.heic"
        case hlg = "hlg.heic"
        case float = "float.exr"
    }

    /// The brightness of each quarter, clockwise from the top left.
    public static let hdrCorners: [Float] = [4, 2, 0.05, 0.5]

    /// - Parameter detailed: Like a grainy photo, instead of four plain corners.
    /// - Returns: Nil if this version of macOS cannot write the format.
    @discardableResult
    public func hdr(_ name: String, _ format: HDRFormat, width: Int = 640, height: Int = 480, orientation: Int = 1, detailed: Bool = false) throws -> URL? {
        let url = url(name)
        let context = CIContext(options: [.workingFormat: CIFormat.RGBAf])
        let picture = (detailed ? Self.grainy(width: width, height: height) : Self.bright(width: width, height: height))
            .settingProperties([kCGImagePropertyOrientation: orientation])
        let standard = picture.applyingFilter("CIColorClamp").settingProperties(picture.properties)
        let displayP3 = CGColorSpace(name: CGColorSpace.displayP3)!
        switch format {
        case .gainMapJPEG:
            guard #available(macOS 15, *) else { return nil }
            try context.writeJPEGRepresentation(of: standard, to: url, colorSpace: displayP3, options: [.hdrImage: picture])
        case .gainMapHEIC:
            guard #available(macOS 15, *) else { return nil }
            try context.writeHEIFRepresentation(of: standard, to: url, format: .RGBA8, colorSpace: displayP3, options: [.hdrImage: picture])
        case .pq: try context.writeHEIF10Representation(of: picture, to: url, colorSpace: CGColorSpace(name: CGColorSpace.itur_2100_PQ)!)
        case .hlg: try context.writeHEIF10Representation(of: picture, to: url, colorSpace: CGColorSpace(name: CGColorSpace.itur_2100_HLG)!)
        case .float: try context.writeOpenEXRRepresentation(of: picture, to: url)
        }
        return url
    }

    private static func bright(width: Int, height: Int) -> CIImage {
        let (w, h) = (CGFloat(width) / 2, CGFloat(height) / 2)
        let places = [CGPoint(x: 0, y: h), CGPoint(x: w, y: h), CGPoint(x: w, y: 0), .zero]
        let space = CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3)!
        return zip(places, hdrCorners).reduce(CIImage.empty()) { picture, corner in
            let value = CGFloat(corner.1)
            let color = CIColor(red: value, green: value, blue: value, colorSpace: space)!
            return CIImage(color: color).cropped(to: CGRect(origin: corner.0, size: CGSize(width: w, height: h))).composited(over: picture)
        }
    }

    private static func grainy(width: Int, height: Int) -> CIImage {
        let scene = CIImage(cgImage: scene(width: width, height: height))
        // From black to eight times as bright, different for every pixel.
        let grain = CIFilter.randomGenerator().outputImage!.applyingFilter(
            "CIColorMatrix",
            parameters: [
                "inputRVector": CIVector(x: 8, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 8, y: 0, z: 0, w: 0),
                "inputBVector": CIVector(x: 8, y: 0, z: 0, w: 0), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0),
                "inputBiasVector": CIVector(x: 0, y: 0, z: 0, w: 1),
            ])
        return scene.applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: grain]).cropped(to: scene.extent)
    }

    /// The brightness in the middle of each quarter, clockwise from the top left.
    public static func brightness(_ image: CGImage) -> [Float] {
        let space = CGColorSpace(name: CGColorSpace.extendedLinearDisplayP3)!
        let info = CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        return [(0.25, 0.75), (0.75, 0.75), (0.75, 0.25), (0.25, 0.25)].map { x, y in
            var pixel = [Float](repeating: 0, count: 4)
            let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 32, bytesPerRow: 16, space: space, bitmapInfo: info)!
            context.interpolationQuality = .none
            let (w, h) = (Double(image.width), Double(image.height))
            context.draw(image, in: CGRect(x: -(x * w).rounded(.down), y: -(y * h).rounded(.down), width: w, height: h))
            return pixel[1]
        }
    }
}
