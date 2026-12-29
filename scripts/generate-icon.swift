import AppKit
import CoreGraphics
import Foundation

guard CommandLine.arguments.count > 1 else {
    fputs("Usage: swift generate-icon.swift <output.icns>\n", stderr)
    exit(1)
}

let outputURL = URL(fileURLWithPath: CommandLine.arguments[1])
let tempIconset = FileManager.default.temporaryDirectory
    .appendingPathComponent("MacChargePilot-\(UUID().uuidString).iconset")

try FileManager.default.createDirectory(at: tempIconset, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: tempIconset) }

func renderIcon(pixelSize: Int) -> Data {
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixelSize,
        pixelsHigh: pixelSize,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else {
        fatalError("Failed to create bitmap representation")
    }

    rep.size = NSSize(width: 1024, height: 1024)
    NSGraphicsContext.saveGraphicsState()
    guard let nsCtx = NSGraphicsContext(bitmapImageRep: rep) else {
        fatalError("Failed to create graphics context")
    }
    NSGraphicsContext.current = nsCtx
    let ctx = nsCtx.cgContext
    ctx.setShouldAntialias(true)

    let cardRect = CGRect(x: 92, y: 92, width: 840, height: 840)
    let cornerRadius: CGFloat = 190
    let cardPath = CGPath(roundedRect: cardRect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)

    // Soft outer drop shadow.
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -18), blur: 36, color: NSColor.black.withAlphaComponent(0.36).cgColor)
    ctx.addPath(cardPath)
    ctx.setFillColor(NSColor(srgbRed: 0.06, green: 0.09, blue: 0.13, alpha: 1.0).cgColor)
    ctx.fillPath()
    ctx.restoreGState()

    // Clip background gradient inside squircle.
    ctx.saveGState()
    ctx.addPath(cardPath)
    ctx.clip()

    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let bgColors = [
        NSColor(srgbRed: 0.05, green: 0.08, blue: 0.12, alpha: 1.0).cgColor,
        NSColor(srgbRed: 0.08, green: 0.15, blue: 0.21, alpha: 1.0).cgColor
    ] as CFArray
    if let bgGradient = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 1.0]) {
        ctx.drawLinearGradient(
            bgGradient,
            start: CGPoint(x: 512, y: 92),
            end: CGPoint(x: 512, y: 932),
            options: []
        )
    }

    // Subtle radial cyan glow behind the gauge.
    let glowColors = [
        NSColor(srgbRed: 0.0, green: 0.85, blue: 0.82, alpha: 0.26).cgColor,
        NSColor(srgbRed: 0.0, green: 0.85, blue: 0.82, alpha: 0.0).cgColor
    ] as CFArray
    if let glow = CGGradient(colorsSpace: colorSpace, colors: glowColors, locations: [0.0, 1.0]) {
        ctx.drawRadialGradient(
            glow,
            startCenter: CGPoint(x: 512, y: 512),
            startRadius: 20,
            endCenter: CGPoint(x: 512, y: 512),
            endRadius: 340,
            options: []
        )
    }

    // Background gauge track ring.
    let center = CGPoint(x: 512, y: 512)
    let radius: CGFloat = 250
    let ringWidth: CGFloat = 58
    ctx.setLineWidth(ringWidth)
    ctx.setLineCap(.round)
    ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.14).cgColor)
    ctx.addArc(center: center, radius: radius, startAngle: 0, endAngle: .pi * 2, clockwise: false)
    ctx.strokePath()

    // 80% charge-limit arc (clockwise from 12 o'clock).
    let startAngle = CGFloat.pi / 2.0
    let endAngle = startAngle - (.pi * 2.0 * 0.80)
    let arcPath = CGMutablePath()
    arcPath.addArc(center: center, radius: radius, startAngle: startAngle, endAngle: endAngle, clockwise: true)

    let strokedArc = arcPath.copy(strokingWithWidth: ringWidth, lineCap: .round, lineJoin: .round, miterLimit: 10)
    ctx.saveGState()
    ctx.addPath(strokedArc)
    ctx.clip()
    let arcColors = [
        NSColor(srgbRed: 0.14, green: 0.88, blue: 0.62, alpha: 1.0).cgColor,
        NSColor(srgbRed: 0.02, green: 0.72, blue: 0.96, alpha: 1.0).cgColor
    ] as CFArray
    if let arcGradient = CGGradient(colorsSpace: colorSpace, colors: arcColors, locations: [0.0, 1.0]) {
        ctx.drawLinearGradient(
            arcGradient,
            start: CGPoint(x: 260, y: 760),
            end: CGPoint(x: 760, y: 260),
            options: []
        )
    }
    ctx.restoreGState()

    // 80% target cap tick marker on ring.
    let markerX = center.x + cos(endAngle) * radius
    let markerY = center.y + sin(endAngle) * radius
    ctx.setFillColor(NSColor.white.cgColor)
    ctx.fillEllipse(in: CGRect(x: markerX - 18, y: markerY - 18, width: 36, height: 36))

    // Centered crisp lightning bolt emblem.
    let bolt = CGMutablePath()
    bolt.move(to: CGPoint(x: 545, y: 690))
    bolt.addLine(to: CGPoint(x: 410, y: 500))
    bolt.addLine(to: CGPoint(x: 505, y: 500))
    bolt.addLine(to: CGPoint(x: 478, y: 334))
    bolt.addLine(to: CGPoint(x: 616, y: 526))
    bolt.addLine(to: CGPoint(x: 520, y: 526))
    bolt.closeSubpath()

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -6), blur: 18, color: NSColor(srgbRed: 0.0, green: 0.85, blue: 0.80, alpha: 0.5).cgColor)
    ctx.addPath(bolt)
    ctx.setFillColor(NSColor.white.cgColor)
    ctx.fillPath()
    ctx.restoreGState()

    // Subtle specular glass rim inside squircle.
    ctx.restoreGState()
    ctx.addPath(cardPath)
    ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.24).cgColor)
    ctx.setLineWidth(6)
    ctx.strokePath()

    NSGraphicsContext.restoreGraphicsState()

    guard let png = rep.representation(using: .png, properties: [:]) else {
        fatalError("Failed to encode PNG")
    }
    return png
}

let iconSpecs: [(filename: String, pixels: Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024)
]

for spec in iconSpecs {
    let data = renderIcon(pixelSize: spec.pixels)
    try data.write(to: tempIconset.appendingPathComponent(spec.filename))
}

let process = Process()
process.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
process.arguments = ["-c", "icns", tempIconset.path, "-o", outputURL.path]
try process.run()
process.waitUntilExit()

guard process.terminationStatus == 0 else {
    fputs("iconutil failed with exit code \(process.terminationStatus)\n", stderr)
    exit(process.terminationStatus)
}

print("Generated icon: \(outputURL.path)")
