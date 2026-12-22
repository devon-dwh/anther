#!/usr/bin/env swift
import AppKit
import CoreGraphics

let outputIconset = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.iconset"
let fm = FileManager.default
try? fm.removeItem(atPath: outputIconset)
try fm.createDirectory(atPath: outputIconset, withIntermediateDirectories: true)

func renderIcon(size: Int) -> Data {
    let s = CGFloat(size)
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: size,
        pixelsHigh: size,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext

    // macOS squircle padding
    let inset = s * 0.09
    let rect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let radius = rect.width * 0.225
    let bgPath = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)

    // Subtle dark obsidian-emerald metallic backdrop
    ctx.saveGState()
    ctx.addPath(bgPath)
    ctx.clip()

    let cs = CGColorSpaceCreateDeviceRGB()
    let colors = [
        CGColor(red: 0.06, green: 0.11, blue: 0.12, alpha: 1.0),
        CGColor(red: 0.04, green: 0.20, blue: 0.18, alpha: 1.0),
        CGColor(red: 0.05, green: 0.42, blue: 0.33, alpha: 1.0)
    ] as CFArray
    let grad = CGGradient(colorsSpace: cs, colors: colors, locations: [0.0, 0.55, 1.0])!
    ctx.drawLinearGradient(
        grad,
        start: CGPoint(x: rect.minX, y: rect.maxY),
        end: CGPoint(x: rect.maxX, y: rect.minY),
        options: []
    )

    // Soft top-right luminous glow
    let glowColors = [
        CGColor(red: 0.16, green: 0.88, blue: 0.65, alpha: 0.32),
        CGColor(red: 0.16, green: 0.88, blue: 0.65, alpha: 0.0)
    ] as CFArray
    let glow = CGGradient(colorsSpace: cs, colors: glowColors, locations: [0.0, 1.0])!
    ctx.drawRadialGradient(
        glow,
        startCenter: CGPoint(x: rect.midX + rect.width * 0.2, y: rect.midY + rect.height * 0.25),
        startRadius: 0,
        endCenter: CGPoint(x: rect.midX + rect.width * 0.2, y: rect.midY + rect.height * 0.25),
        endRadius: rect.width * 0.65,
        options: []
    )

    // Minimalist flowing Aether double-wave curves
    let strokeW = max(1.5, s * 0.058)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)

    // Upper bright wave
    let wave1 = CGMutablePath()
    wave1.move(to: CGPoint(x: rect.minX + rect.width * 0.20, y: rect.midY + rect.height * 0.08))
    wave1.addCurve(
        to: CGPoint(x: rect.maxX - rect.width * 0.20, y: rect.midY + rect.height * 0.14),
        control1: CGPoint(x: rect.minX + rect.width * 0.40, y: rect.midY + rect.height * 0.32),
        control2: CGPoint(x: rect.minX + rect.width * 0.60, y: rect.midY - rect.height * 0.08)
    )
    ctx.setStrokeColor(CGColor(red: 0.94, green: 0.99, blue: 0.97, alpha: 0.96))
    ctx.setLineWidth(strokeW)
    ctx.addPath(wave1)
    ctx.strokePath()

    // Lower emerald-mint wave
    let wave2 = CGMutablePath()
    wave2.move(to: CGPoint(x: rect.minX + rect.width * 0.24, y: rect.midY - rect.height * 0.14))
    wave2.addCurve(
        to: CGPoint(x: rect.maxX - rect.width * 0.24, y: rect.midY - rect.height * 0.08),
        control1: CGPoint(x: rect.minX + rect.width * 0.44, y: rect.midY + rect.height * 0.08),
        control2: CGPoint(x: rect.minX + rect.width * 0.60, y: rect.midY - rect.height * 0.30)
    )
    ctx.setStrokeColor(CGColor(red: 0.24, green: 0.92, blue: 0.69, alpha: 0.92))
    ctx.setLineWidth(strokeW * 0.85)
    ctx.addPath(wave2)
    ctx.strokePath()

    // Subtle hairline border
    ctx.restoreGState()
    ctx.addPath(bgPath)
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.16))
    ctx.setLineWidth(max(1.0, s * 0.008))
    ctx.strokePath()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let specs: [(String, Int)] = [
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

for (filename, px) in specs {
    let data = renderIcon(size: px)
    try data.write(to: URL(fileURLWithPath: "\(outputIconset)/\(filename)"))
}
print("Generated iconset at \(outputIconset)")
