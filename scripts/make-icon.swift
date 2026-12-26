// Draws the app icon: three photos arranged as steps. Original artwork, no outside material.
// Usage: xcrun swift scripts/make-icon.swift
import CoreGraphics
import Foundation
import ImageIO

let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("App/Resources/Assets.xcassets/AppIcon.appiconset")
let space = CGColorSpace(name: CGColorSpace.sRGB)!

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: alpha)
}
func rounded(_ rect: CGRect, _ radius: CGFloat) -> CGPath { CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil) }
func gradient(_ context: CGContext, _ colors: [CGColor], from: CGPoint, to: CGPoint) {
    let gradient = CGGradient(colorsSpace: space, colors: colors as CFArray, locations: nil)!
    context.drawLinearGradient(gradient, start: from, end: to, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
}

/// A white-framed photo of hills under a sun, in its own colors.
func photo(_ context: CGContext, _ frame: CGRect, sky: [CGColor], hills: [CGColor], sun: CGColor) {
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -10), blur: 34, color: color(0x03132B, 0.45))
    context.addPath(rounded(frame, 34))
    context.setFillColor(color(0xFFFFFF))
    context.fillPath()
    context.restoreGState()

    context.saveGState()
    let inner = frame.insetBy(dx: 24, dy: 24)
    context.addPath(rounded(inner, 16))
    context.clip()
    gradient(context, sky, from: CGPoint(x: inner.midX, y: inner.minY + inner.height * 0.3), to: CGPoint(x: inner.midX, y: inner.maxY))
    context.setFillColor(sun)
    context.fillEllipse(in: CGRect(x: inner.minX + inner.width * 0.62, y: inner.minY + inner.height * 0.56, width: inner.width * 0.2, height: inner.width * 0.2))
    for (index, hill) in hills.enumerated() {
        let base = inner.minY + inner.height * (0.44 - 0.2 * CGFloat(index))
        context.setFillColor(hill)
        context.move(to: CGPoint(x: inner.minX, y: inner.minY))
        for step in 0...80 {
            let x = CGFloat(step) / 80
            context.addLine(to: CGPoint(x: inner.minX + x * inner.width, y: base + inner.height * 0.12 * sin(x * 5.2 + CGFloat(index) * 2.4 + 0.5)))
        }
        context.addLine(to: CGPoint(x: inner.maxX, y: inner.minY))
        context.fillPath()
    }
    context.restoreGState()
}

func icon(_ pixels: Int) -> CGImage {
    let context = CGContext(
        data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.interpolationQuality = .high
    context.scaleBy(x: CGFloat(pixels) / 1024, y: CGFloat(pixels) / 1024)
    // The macOS icon grid: an 824-point body with a margin for its shadow.
    let body = rounded(CGRect(x: 100, y: 100, width: 824, height: 824), 186)
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -10), blur: 22, color: color(0x000000, 0.3))
    context.addPath(body)
    context.setFillColor(color(0x0B3A5B))
    context.fillPath()
    context.restoreGState()
    context.addPath(body)
    context.clip()
    gradient(context, [color(0x0A2A4A), color(0x0F6E8C), color(0x35B6A6)], from: CGPoint(x: 300, y: 100), to: CGPoint(x: 720, y: 924))

    let size = CGSize(width: 430, height: 340)
    photo(
        context, CGRect(origin: CGPoint(x: 150, y: 520), size: size), sky: [color(0xF9C58D), color(0xE76F6F)], hills: [color(0xA9445F), color(0x6B2B52)], sun: color(0xFFF1D0))
    photo(
        context, CGRect(origin: CGPoint(x: 297, y: 342), size: size), sky: [color(0xCDEBB0), color(0x5FBF9F)], hills: [color(0x2F8F7B), color(0x17594F)], sun: color(0xFFFBE0))
    photo(
        context, CGRect(origin: CGPoint(x: 444, y: 164), size: size), sky: [color(0xFFE3A8), color(0x6EB7F2)], hills: [color(0x3A6FC4), color(0x1D3F86)], sun: color(0xFFFFFF))
    return context.makeImage()!
}

let sizes = [(16, 1), (16, 2), (32, 1), (32, 2), (128, 1), (128, 2), (256, 1), (256, 2), (512, 1), (512, 2)]
var entries: [[String: String]] = []
for (points, scale) in sizes {
    let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
    let destination = CGImageDestinationCreateWithURL(folder.appendingPathComponent(name) as CFURL, "public.png" as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, icon(points * scale), nil)
    precondition(CGImageDestinationFinalize(destination))
    entries.append(["filename": name, "idiom": "mac", "scale": "\(scale)x", "size": "\(points)x\(points)"])
}
let info: [String: Any] = ["images": entries, "info": ["author": "xcode", "version": 1]]
try JSONSerialization.data(withJSONObject: info, options: [.prettyPrinted, .sortedKeys]).write(to: folder.appendingPathComponent("Contents.json"))
print("Wrote \(sizes.count) sizes")
