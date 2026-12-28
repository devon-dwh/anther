#!/usr/bin/env swift
import AppKit
import CoreGraphics

let outputIconset = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.iconset"
let fm = FileManager.default
try? fm.removeItem(atPath: outputIconset)
try fm.createDirectory(atPath: outputIconset, withIntermediateDirectories: true)

func makeSquirclePath(in rect: CGRect) -> CGPath {
    let r = rect.width * 0.2237
    return CGPath(roundedRect: rect, cornerWidth: r, cornerHeight: r, transform: nil)
}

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
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    ctx.interpolationQuality = .high

    let cs = CGColorSpaceCreateDeviceRGB()

    // Standard macOS icon grid inset (~9.7%)
    let inset = s * 0.097
    let rect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let w = rect.width
    let h = rect.height
    let bgPath = makeSquirclePath(in: rect)

    func pt(_ nx: CGFloat, _ ny: CGFloat) -> CGPoint {
        CGPoint(x: rect.minX + w * nx, y: rect.minY + h * ny)
    }

    // 1. Subtle macOS Dock elevation shadow
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -s * 0.018),
        blur: s * 0.036,
        color: CGColor(red: 0.01, green: 0.05, blue: 0.08, alpha: 0.36)
    )
    ctx.addPath(bgPath)
    ctx.setFillColor(CGColor(red: 0.04, green: 0.10, blue: 0.15, alpha: 1.0))
    ctx.fillPath()
    ctx.restoreGState()

    // 2. Clipped Deep Sapphire-to-Jewel-Emerald Liquid Glass surface
    ctx.saveGState()
    ctx.addPath(bgPath)
    ctx.clip()

    let baseGrad = CGGradient(
        colorsSpace: cs,
        colors: [
            CGColor(red: 0.035, green: 0.085, blue: 0.145, alpha: 1.0),
            CGColor(red: 0.035, green: 0.165, blue: 0.220, alpha: 1.0),
            CGColor(red: 0.035, green: 0.325, blue: 0.285, alpha: 1.0)
        ] as CFArray,
        locations: [0.0, 0.52, 1.0]
    )!
    ctx.drawLinearGradient(baseGrad, start: pt(0.0, 1.0), end: pt(1.0, 0.0), options: [])

    // Lower-right emerald luminous refraction
    let emeraldGlow = CGGradient(
        colorsSpace: cs,
        colors: [
            CGColor(red: 0.10, green: 0.90, blue: 0.65, alpha: 0.42),
            CGColor(red: 0.10, green: 0.90, blue: 0.65, alpha: 0.10),
            CGColor(red: 0.10, green: 0.90, blue: 0.65, alpha: 0.0)
        ] as CFArray,
        locations: [0.0, 0.48, 1.0]
    )!
    ctx.drawRadialGradient(emeraldGlow, startCenter: pt(0.74, 0.22), startRadius: 0, endCenter: pt(0.74, 0.22), endRadius: w * 0.66, options: [])

    // Upper-left sky refraction
    let skyGlow = CGGradient(
        colorsSpace: cs,
        colors: [
            CGColor(red: 0.22, green: 0.66, blue: 0.98, alpha: 0.30),
            CGColor(red: 0.22, green: 0.66, blue: 0.98, alpha: 0.0)
        ] as CFArray,
        locations: [0.0, 1.0]
    )!
    ctx.drawRadialGradient(skyGlow, startCenter: pt(0.24, 0.80), startRadius: 0, endCenter: pt(0.24, 0.80), endRadius: w * 0.56, options: [])

    // 3. Whisper-subtle concentric outward ripple rings (echoing Aether's signal identity)
    let rippleCenter = pt(0.50, 0.48)
    for (radiusFrac, alpha) in [(0.22, 0.11), (0.35, 0.075), (0.48, 0.045)] as [(CGFloat, CGFloat)] {
        let r = w * radiusFrac
        let circleRect = CGRect(x: rippleCenter.x - r, y: rippleCenter.y - r, width: r * 2, height: r * 2)
        ctx.setStrokeColor(CGColor(red: 0.65, green: 0.96, blue: 0.92, alpha: alpha))
        ctx.setLineWidth(max(0.8, s * 0.0042))
        ctx.strokeEllipse(in: circleRect)
    }

    // 4. Precision Dual-Channel "A" Prism Monogram (100% mathematically smooth & symmetric!)
    // Outer Primary Arch ("A" delta — Frost White -> Cool Ice Mint)
    let outerPath = CGMutablePath()
    outerPath.move(to: pt(0.245, 0.250))
    outerPath.addCurve(
        to: pt(0.468, 0.742),
        control1: pt(0.315, 0.435),
        control2: pt(0.398, 0.625)
    )
    outerPath.addQuadCurve(to: pt(0.532, 0.742), control: pt(0.500, 0.798))
    outerPath.addCurve(
        to: pt(0.755, 0.250),
        control1: pt(0.602, 0.625),
        control2: pt(0.685, 0.435)
    )

    let outerWidth = w * 0.106

    // Outer arch soft drop shadow
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -s * 0.018),
        blur: s * 0.042,
        color: CGColor(red: 0.01, green: 0.06, blue: 0.10, alpha: 0.55)
    )
    ctx.addPath(outerPath)
    ctx.setLineWidth(outerWidth)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.setStrokeColor(CGColor(red: 0.95, green: 0.99, blue: 0.99, alpha: 1.0))
    ctx.strokePath()
    ctx.restoreGState()

    // Outer arch precision Liquid Glass gradient fill
    ctx.saveGState()
    ctx.addPath(outerPath)
    ctx.setLineWidth(outerWidth)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.replacePathWithStrokedPath()
    ctx.clip()
    let outerGrad = CGGradient(
        colorsSpace: cs,
        colors: [
            CGColor(red: 1.00, green: 1.00, blue: 1.00, alpha: 1.0),
            CGColor(red: 0.91, green: 0.98, blue: 0.98, alpha: 1.0),
            CGColor(red: 0.74, green: 0.94, blue: 0.93, alpha: 0.98)
        ] as CFArray,
        locations: [0.0, 0.58, 1.0]
    )!
    ctx.drawLinearGradient(
        outerGrad,
        start: pt(0.50, 0.84),
        end: pt(0.50, 0.20),
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
    )
    ctx.restoreGState()

    // Inner Dual-Channel Prism Chevron (Vibrant Emerald -> Electric Sky Cyan)
    // Acts simultaneously as the sleek "A" crossbar + second parallel Aether stream
    let innerPath = CGMutablePath()
    innerPath.move(to: pt(0.372, 0.275))
    innerPath.addQuadCurve(to: pt(0.478, 0.462), control: pt(0.426, 0.390))
    innerPath.addQuadCurve(to: pt(0.522, 0.462), control: pt(0.500, 0.494))
    innerPath.addQuadCurve(to: pt(0.628, 0.275), control: pt(0.574, 0.390))

    let innerWidth = w * 0.088

    // Soft emerald-cyan glow halo behind inner prism
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: 0),
        blur: s * 0.055,
        color: CGColor(red: 0.12, green: 0.95, blue: 0.72, alpha: 0.65)
    )
    ctx.addPath(innerPath)
    ctx.setLineWidth(innerWidth)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.setStrokeColor(CGColor(red: 0.14, green: 0.88, blue: 0.70, alpha: 1.0))
    ctx.strokePath()
    ctx.restoreGState()

    // Inner prism vivid Emerald -> Sky gradient fill
    ctx.saveGState()
    ctx.addPath(innerPath)
    ctx.setLineWidth(innerWidth)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.replacePathWithStrokedPath()
    ctx.clip()
    let innerGrad = CGGradient(
        colorsSpace: cs,
        colors: [
            CGColor(red: 0.28, green: 0.98, blue: 0.76, alpha: 1.0), // Luminous AI Emerald
            CGColor(red: 0.12, green: 0.84, blue: 0.76, alpha: 1.0), // Pure Teal Bridge
            CGColor(red: 0.28, green: 0.70, blue: 1.00, alpha: 1.0)  // Luminous Daily Sky
        ] as CFArray,
        locations: [0.0, 0.48, 1.0]
    )!
    ctx.drawLinearGradient(
        innerGrad,
        start: pt(0.34, 0.50),
        end: pt(0.68, 0.24),
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
    )
    ctx.restoreGState()

    // 5. Subtle Liquid Glass Top-Edge Sheen
    let sheenGrad = CGGradient(
        colorsSpace: cs,
        colors: [
            CGColor(red: 1, green: 1, blue: 1, alpha: 0.15),
            CGColor(red: 1, green: 1, blue: 1, alpha: 0.02),
            CGColor(red: 1, green: 1, blue: 1, alpha: 0.0)
        ] as CFArray,
        locations: [0.0, 0.34, 1.0]
    )!
    ctx.drawLinearGradient(sheenGrad, start: pt(0.5, 1.0), end: pt(0.5, 0.5), options: [])

    ctx.restoreGState()

    // 6. Crisp top-lit Liquid Glass specular rim stroke around squircle
    ctx.saveGState()
    let rimPath = makeSquirclePath(in: rect.insetBy(dx: max(0.5, s * 0.004), dy: max(0.5, s * 0.004)))
    ctx.addPath(rimPath)
    ctx.setLineWidth(max(1.0, s * 0.009))
    ctx.replacePathWithStrokedPath()
    ctx.clip()
    let rimGrad = CGGradient(
        colorsSpace: cs,
        colors: [
            CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.42),
            CGColor(red: 0.55, green: 0.96, blue: 0.88, alpha: 0.22),
            CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.08)
        ] as CFArray,
        locations: [0.0, 0.55, 1.0]
    )!
    ctx.drawLinearGradient(rimGrad, start: pt(0.0, 1.0), end: pt(1.0, 0.0), options: [])
    ctx.restoreGState()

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
