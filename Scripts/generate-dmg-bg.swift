import AppKit
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let outputPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ".build/dmg-bg.png"
let subtitleText = CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : "Drag kkMic to Applications"

let logicalWidth: CGFloat = 640
let logicalHeight: CGFloat = 400
let scale: CGFloat = 2
let pixelWidth = Int(logicalWidth * scale)
let pixelHeight = Int(logicalHeight * scale)

let outputURL = URL(fileURLWithPath: outputPath)
try FileManager.default.createDirectory(
    at: outputURL.deletingLastPathComponent(),
    withIntermediateDirectories: true
)

guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
      let ctx = CGContext(
          data: nil,
          width: pixelWidth,
          height: pixelHeight,
          bitsPerComponent: 8,
          bytesPerRow: 0,
          space: colorSpace,
          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
      )
else {
    fputs("Error: failed to initialize CGContext\n", stderr)
    exit(1)
}

ctx.setAllowsAntialiasing(true)
ctx.setShouldAntialias(true)
ctx.setAllowsFontSmoothing(true)
ctx.setShouldSmoothFonts(true)
ctx.interpolationQuality = .high

// Use top-left logical coordinates (640x400) matching Finder window coordinates.
ctx.translateBy(x: 0, y: CGFloat(pixelHeight))
ctx.scaleBy(x: scale, y: -scale)

// 1. Clean soft light-gray background (#F5F6F8 base with ultra-subtle depth).
let topColor = CGColor(colorSpace: colorSpace, components: [247.0 / 255.0, 248.0 / 255.0, 250.0 / 255.0, 1.0])!
let midColor = CGColor(colorSpace: colorSpace, components: [245.0 / 255.0, 246.0 / 255.0, 248.0 / 255.0, 1.0])!
let bottomColor = CGColor(colorSpace: colorSpace, components: [241.0 / 255.0, 243.0 / 255.0, 246.0 / 255.0, 1.0])!

if let bgGradient = CGGradient(
    colorsSpace: colorSpace,
    colors: [topColor, midColor, bottomColor] as CFArray,
    locations: [0.0, 0.5, 1.0]
) {
    ctx.drawLinearGradient(
        bgGradient,
        start: CGPoint(x: 0, y: 0),
        end: CGPoint(x: 0, y: logicalHeight),
        options: []
    )
} else {
    ctx.setFillColor(midColor)
    ctx.fill(CGRect(x: 0, y: 0, width: logicalWidth, height: logicalHeight))
}

// 2. Subtle top wordmark + subtitle centered above the icon row.
let nsCtx = NSGraphicsContext(cgContext: ctx, flipped: true)
NSGraphicsContext.saveGraphicsState()
NSGraphicsContext.current = nsCtx

let centeredParagraph = NSMutableParagraphStyle()
centeredParagraph.alignment = .center

let wordmarkAttrs: [NSAttributedString.Key: Any] = [
    .font: NSFont.systemFont(ofSize: 28, weight: .semibold),
    .foregroundColor: NSColor(srgbRed: 29.0 / 255.0, green: 29.0 / 255.0, blue: 31.0 / 255.0, alpha: 1.0),
    .kern: -0.45,
    .paragraphStyle: centeredParagraph,
]

let subtitleAttrs: [NSAttributedString.Key: Any] = [
    .font: NSFont.systemFont(ofSize: 13.5, weight: .regular),
    .foregroundColor: NSColor(srgbRed: 110.0 / 255.0, green: 110.0 / 255.0, blue: 115.0 / 255.0, alpha: 1.0),
    .kern: -0.1,
    .paragraphStyle: centeredParagraph,
]

("kkMic" as NSString).draw(
    in: CGRect(x: 0, y: 38, width: logicalWidth, height: 38),
    withAttributes: wordmarkAttrs
)

(subtitleText as NSString).draw(
    in: CGRect(x: 0, y: 78, width: logicalWidth, height: 22),
    withAttributes: subtitleAttrs
)

NSGraphicsContext.restoreGraphicsState()

// 3. Crisp center right-arrow chevron guiding from left slot (170, 205) to right slot (470, 205).
let arrowCenterY: CGFloat = 205
let shaftStartX: CGFloat = 276
let shaftEndX: CGFloat = 360.0
let tipX: CGFloat = 362
let chevronWingX: CGFloat = 347
let chevronHalfHeight: CGFloat = 13

// Subtle gradient shaft (fades gently from left to solid right)
ctx.saveGState()
let shaftPath = CGMutablePath()
shaftPath.move(to: CGPoint(x: shaftStartX, y: arrowCenterY))
shaftPath.addLine(to: CGPoint(x: shaftEndX, y: arrowCenterY))

ctx.addPath(shaftPath)
ctx.setLineWidth(2.75)
ctx.setLineCap(.round)
ctx.replacePathWithStrokedPath()
ctx.clip()

let shaftStartColor = CGColor(colorSpace: colorSpace, components: [142.0 / 255.0, 142.0 / 255.0, 147.0 / 255.0, 0.28])!
let shaftEndColor = CGColor(colorSpace: colorSpace, components: [99.0 / 255.0, 99.0 / 255.0, 102.0 / 255.0, 0.92])!
if let shaftGradient = CGGradient(
    colorsSpace: colorSpace,
    colors: [shaftStartColor, shaftEndColor] as CFArray,
    locations: [0.0, 1.0]
) {
    ctx.drawLinearGradient(
        shaftGradient,
        start: CGPoint(x: shaftStartX, y: arrowCenterY),
        end: CGPoint(x: tipX, y: arrowCenterY),
        options: []
    )
}
ctx.restoreGState()

// Crisp chevron head
ctx.saveGState()
ctx.setStrokeColor(shaftEndColor)
ctx.setLineWidth(2.75)
ctx.setLineCap(.round)
ctx.setLineJoin(.round)
ctx.beginPath()
ctx.move(to: CGPoint(x: chevronWingX, y: arrowCenterY - chevronHalfHeight))
ctx.addLine(to: CGPoint(x: tipX, y: arrowCenterY))
ctx.addLine(to: CGPoint(x: chevronWingX, y: arrowCenterY + chevronHalfHeight))
ctx.strokePath()
ctx.restoreGState()

// 4. Write PNG with 144 DPI metadata so Finder renders 1280x800 px as crisp 640x400 pt @2x Retina.
guard let cgImage = ctx.makeImage() else {
    fputs("Error: failed to create CGImage\n", stderr)
    exit(1)
}

guard let dest = CGImageDestinationCreateWithURL(
    outputURL as CFURL,
    UTType.png.identifier as CFString,
    1,
    nil
) else {
    fputs("Error: failed to create PNG destination at \(outputPath)\n", stderr)
    exit(1)
}

let dpi = 72.0 * Double(scale)
let properties: [CFString: Any] = [
    kCGImagePropertyDPIWidth: dpi,
    kCGImagePropertyDPIHeight: dpi,
]
CGImageDestinationAddImage(dest, cgImage, properties as CFDictionary)

if !CGImageDestinationFinalize(dest) {
    fputs("Error: failed to write PNG to \(outputPath)\n", stderr)
    exit(1)
}

print("Generated DMG background: \(outputPath) (\(pixelWidth)x\(pixelHeight) @\(Int(scale))x, \(Int(dpi)) DPI)")
