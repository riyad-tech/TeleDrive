#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

// Renders the official minimal geometric TeleDrive macOS Application Icon
// (standalone symbol-only, no text/letters) at exact pixel dimensions.

let rootDir = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let resourcesDir = rootDir.appendingPathComponent("Sources/TeleDrive/Resources", isDirectory: true)
let iconsetDir = URL(fileURLWithPath: "/tmp/TeleDriveBrand.iconset", isDirectory: true)

try? FileManager.default.removeItem(at: iconsetDir)
try FileManager.default.createDirectory(at: iconsetDir, withIntermediateDirectories: true)

func makeCloudPath(in rect: CGRect) -> CGPath {
    // Matches TeleDrive-Mark.svg exact 100x100 geometry (y-down converted to CoreGraphics y-up).
    let sx = rect.width / 100.0
    let sy = rect.height / 100.0
    let ox = rect.minX
    let oy = rect.minY

    func pt(_ x: CGFloat, _ ySVG: CGFloat) -> CGPoint {
        CGPoint(x: ox + x * sx, y: oy + (100.0 - ySVG) * sy)
    }

    let path = CGMutablePath()
    // Circle 1: center (27, 60), r = 16 -> in y-up: center (27, 40)
    // Start at bottom of Circle 1: (27, 76) -> y-up (27, 24)
    let c1 = pt(27, 60)
    let r1 = 16.0 * sx
    let c2 = pt(53, 46)
    let r2 = 22.0 * sx
    let c3 = pt(74, 61)
    let r3 = 15.0 * sx

    // Upper intersections in SVG (y-down): (31.05, 44.52) and (75.00, 46.03)
    let p12 = pt(31.05, 44.52)
    let p23 = pt(75.00, 46.03)

    let a1Start = -CGFloat.pi / 2.0
    let a1End = atan2(p12.y - c1.y, p12.x - c1.x)

    let a2Start = atan2(p12.y - c2.y, p12.x - c2.x)
    let a2End = atan2(p23.y - c2.y, p23.x - c2.x)

    let a3Start = atan2(p23.y - c3.y, p23.x - c3.x)
    let a3End = -CGFloat.pi / 2.0

    // In CoreGraphics (y-up), clockwise visually on screen is `clockwise: true`
    path.addArc(center: c1, radius: r1, startAngle: a1Start, endAngle: a1End, clockwise: true)
    path.addArc(center: c2, radius: r2, startAngle: a2Start, endAngle: a2End, clockwise: true)
    path.addArc(center: c3, radius: r3, startAngle: a3Start, endAngle: a3End, clockwise: true)
    path.closeSubpath()
    return path
}

func renderIcon(pixels: Int) -> Data {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixels,
        pixelsHigh: pixels,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    rep.size = NSSize(width: pixels, height: pixels)

    guard let nsCtx = NSGraphicsContext(bitmapImageRep: rep) else {
        fatalError("Failed to create graphics context")
    }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = nsCtx
    let ctx = nsCtx.cgContext
    let size = CGFloat(pixels)
    let colorSpace = CGColorSpaceCreateDeviceRGB()

    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)
    ctx.interpolationQuality = .high

    // 1. Apple macOS Big Sur / Sequoia standard icon canvas margin (~9.76% inset on each side)
    let inset = size * 0.09765625
    let tileRect = CGRect(x: inset, y: inset, width: size - inset * 2.0, height: size - inset * 2.0)
    let cornerRadius = tileRect.width * 0.2237 // Continuous macOS squircle proportion
    let tilePath = CGPath(roundedRect: tileRect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)

    // Subtle outer drop shadow for macOS Dock/Finder grounding
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -size * 0.014),
        blur: size * 0.028,
        color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.36)
    )
    ctx.addPath(tilePath)
    ctx.setFillColor(CGColor(red: 0.08, green: 0.10, blue: 0.13, alpha: 1.0))
    ctx.fillPath()
    ctx.restoreGState()

    // 2. Deep Matte Charcoal Tile Background with subtle architectural lighting
    ctx.saveGState()
    ctx.addPath(tilePath)
    ctx.clip()

    let bgColors = [
        CGColor(red: 0.125, green: 0.145, blue: 0.180, alpha: 1.0), // #20252E top subtle light
        CGColor(red: 0.086, green: 0.102, blue: 0.129, alpha: 1.0), // #161A21 mid charcoal
        CGColor(red: 0.063, green: 0.075, blue: 0.098, alpha: 1.0)  // #101319 deep base
    ] as CFArray
    let bgGradient = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 0.55, 1.0])!
    ctx.drawLinearGradient(
        bgGradient,
        start: CGPoint(x: size * 0.5, y: tileRect.maxY),
        end: CGPoint(x: size * 0.5, y: tileRect.minY),
        options: []
    )

    // Subtle ambient teal-cyan radial lift behind the symbol (very restrained, 12% alpha)
    let glowColors = [
        CGColor(red: 0.055, green: 0.647, blue: 0.914, alpha: 0.14),
        CGColor(red: 0.078, green: 0.722, blue: 0.651, alpha: 0.05),
        CGColor(red: 0.0, green: 0.0, blue: 0.0, alpha: 0.0)
    ] as CFArray
    let glowGradient = CGGradient(colorsSpace: colorSpace, colors: glowColors, locations: [0.0, 0.45, 1.0])!
    ctx.drawRadialGradient(
        glowGradient,
        startCenter: CGPoint(x: size * 0.5, y: size * 0.49),
        startRadius: 0,
        endCenter: CGPoint(x: size * 0.5, y: size * 0.49),
        endRadius: tileRect.width * 0.48,
        options: []
    )

    // Hairline inner rim stroke (refined Apple-style edge definition)
    ctx.addPath(tilePath)
    ctx.setStrokeColor(CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.10))
    ctx.setLineWidth(max(1.0, size * 0.0025))
    ctx.strokePath()
    ctx.restoreGState()

    // 3. Geometric Cloud Symbol (centered optically, ~74% of tile width)
    let markBoxSize = tileRect.width * 0.80
    let markRect = CGRect(
        x: (size - markBoxSize) / 2.0,
        y: (size - markBoxSize) / 2.0 + size * 0.006,
        width: markBoxSize,
        height: markBoxSize
    )
    let cloudPath = makeCloudPath(in: markRect)

    // Soft grounded shadow under the geometric cloud symbol
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -size * 0.022),
        blur: size * 0.045,
        color: CGColor(red: 0.0, green: 0.02, blue: 0.04, alpha: 0.52)
    )
    ctx.addPath(cloudPath)
    ctx.setFillColor(CGColor(red: 0.04, green: 0.55, blue: 0.72, alpha: 1.0))
    ctx.fillPath()
    ctx.restoreGState()

    // Clipped multi-plane cyan / teal / emerald geometric cloud rendering
    ctx.saveGState()
    ctx.addPath(cloudPath)
    ctx.clip()

    // Primary cyan-to-sky gradient across the dome and right shoulder
    let mainColors = [
        CGColor(red: 0.176, green: 0.831, blue: 0.749, alpha: 1.0), // #2DD4BF teal-emerald
        CGColor(red: 0.024, green: 0.714, blue: 0.831, alpha: 1.0), // #06B6D4 cyan
        CGColor(red: 0.008, green: 0.518, blue: 0.780, alpha: 1.0)  // #0284C7 deep sky
    ] as CFArray
    let mainGradient = CGGradient(colorsSpace: colorSpace, colors: mainColors, locations: [0.0, 0.50, 1.0])!
    ctx.drawLinearGradient(
        mainGradient,
        start: CGPoint(x: markRect.minX + markRect.width * 0.14, y: markRect.maxY - markRect.height * 0.24),
        end: CGPoint(x: markRect.maxX - markRect.width * 0.12, y: markRect.minY + markRect.height * 0.24),
        options: []
    )

    // Architectural emerald left wing plane
    let sx = markRect.width / 100.0
    let wingCenter = CGPoint(x: markRect.minX + 27.0 * sx, y: markRect.minY + 40.0 * sx)
    let wingRadius = 19.5 * sx
    let wingPath = CGPath(
        ellipseIn: CGRect(
            x: wingCenter.x - wingRadius,
            y: wingCenter.y - wingRadius,
            width: wingRadius * 2.0,
            height: wingRadius * 2.0
        ),
        transform: nil
    )
    ctx.saveGState()
    ctx.addPath(wingPath)
    ctx.clip()
    let wingColors = [
        CGColor(red: 0.204, green: 0.827, blue: 0.600, alpha: 0.88), // #34D399 emerald
        CGColor(red: 0.051, green: 0.580, blue: 0.533, alpha: 0.88)  // #0D9488 deep teal
    ] as CFArray
    let wingGradient = CGGradient(colorsSpace: colorSpace, colors: wingColors, locations: [0.0, 1.0])!
    ctx.drawLinearGradient(
        wingGradient,
        start: CGPoint(x: wingCenter.x - wingRadius, y: wingCenter.y + wingRadius),
        end: CGPoint(x: wingCenter.x + wingRadius, y: wingCenter.y - wingRadius),
        options: []
    )
    ctx.restoreGState()

    // Crisp subtle inner dome contour separation line (visible at medium/large sizes, fades cleanly at 16px)
    if pixels >= 32 {
        let domeCenter = CGPoint(x: markRect.minX + 53.0 * sx, y: markRect.minY + 54.0 * sx)
        let domeRadius = 22.0 * sx
        ctx.addArc(center: domeCenter, radius: domeRadius, startAngle: 0, endAngle: .pi * 2.0, clockwise: false)
        ctx.setStrokeColor(CGColor(red: 0.88, green: 0.96, blue: 1.0, alpha: 0.24))
        ctx.setLineWidth(max(1.0, size * 0.0028))
        ctx.strokePath()
    }

    // Subtle top-to-bottom natural surface shading (matte-satin, NOT glossy plastic)
    let sheenColors = [
        CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.22),
        CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.0),
        CGColor(red: 0.015, green: 0.14, blue: 0.18, alpha: 0.18)
    ] as CFArray
    let sheenGradient = CGGradient(colorsSpace: colorSpace, colors: sheenColors, locations: [0.0, 0.36, 1.0])!
    ctx.drawLinearGradient(
        sheenGradient,
        start: CGPoint(x: markRect.midX, y: markRect.minY + 76.0 * sx),
        end: CGPoint(x: markRect.midX, y: markRect.minY + 24.0 * sx),
        options: []
    )

    ctx.restoreGState()

    // Refined hairline edge highlight on cloud perimeter
    if pixels >= 64 {
        ctx.saveGState()
        ctx.addPath(cloudPath)
        ctx.setStrokeColor(CGColor(red: 0.85, green: 0.98, blue: 1.0, alpha: 0.22))
        ctx.setLineWidth(max(1.0, size * 0.002))
        ctx.strokePath()
        ctx.restoreGState()
    }

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

let sizes: [(String, Int)] = [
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

for (filename, px) in sizes {
    let data = renderIcon(pixels: px)
    try data.write(to: iconsetDir.appendingPathComponent(filename))
    if px == 1024 {
        try data.write(to: resourcesDir.appendingPathComponent("TeleDrive-AppIcon-1024.png"))
        try data.write(to: resourcesDir.appendingPathComponent("AppIcon-1024.png"))
    }
    if filename == "icon_32x32.png" {
        try data.write(to: URL(fileURLWithPath: "/tmp/teledrive-icon-32.png"))
    }
}

print("Generated TeleDrive-AppIcon-1024.png and 10 iconset PNGs in \(iconsetDir.path)")
