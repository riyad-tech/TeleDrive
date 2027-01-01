import AppKit
import CoreGraphics
import Foundation

guard CommandLine.arguments.count >= 3 else {
    print("Usage: swift compile-icon-from-image.swift <source-image> <output-iconset-dir> [master-1024-png]")
    exit(1)
}

let sourcePath = CommandLine.arguments[1]
let outputIconset = CommandLine.arguments[2]
let masterPNGPath = CommandLine.arguments.count >= 4 ? CommandLine.arguments[3] : nil

guard let sourceImage = NSImage(contentsOfFile: sourcePath),
      let cgSource = sourceImage.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
    fatalError("Could not load source image at \(sourcePath)")
}

// Crop tightly to the charcoal squircle region (removing white outer background margins from the square render)
// The generated squircle occupies ~[0.16..0.84] in both axes; crop to [0.162..0.838] and apply standard macOS squircle mask.
let srcW = CGFloat(cgSource.width)
let srcH = CGFloat(cgSource.height)
let cropInsetX = srcW * 0.162
let cropInsetY = srcH * 0.162
let cropRect = CGRect(x: cropInsetX, y: cropInsetY, width: srcW - cropInsetX * 2, height: srcH - cropInsetY * 2)
guard let croppedCG = cgSource.cropping(to: cropRect) else {
    fatalError("Failed to crop source image")
}

func renderIconPNG(size: Int) -> Data {
    let s = CGFloat(size)
    guard let rep = NSBitmapImageRep(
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
    ), let nsCtx = NSGraphicsContext(bitmapImageRep: rep) else {
        fatalError("Failed to create bitmap context for \(size)")
    }

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = nsCtx
    let ctx = nsCtx.cgContext
    ctx.interpolationQuality = .high
    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)

    // Standard macOS App Icon inset (~8.5% transparent outer margin for Dock parity)
    let inset = s * 0.085
    let rect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let cornerRadius = rect.width * 0.225
    let squirclePath = CGPath(roundedRect: rect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)

    // Subtle grounded macOS Dock drop shadow
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -s * 0.014),
        blur: s * 0.028,
        color: NSColor.black.withAlphaComponent(0.32).cgColor
    )
    ctx.addPath(squirclePath)
    ctx.setFillColor(NSColor(calibratedWhite: 0.14, alpha: 1.0).cgColor)
    ctx.fillPath()
    ctx.restoreGState()

    // Clip to squircle and draw the sculpted Premium Glass Cloud artwork
    ctx.saveGState()
    ctx.addPath(squirclePath)
    ctx.clip()
    ctx.draw(croppedCG, in: rect)
    ctx.restoreGState()

    NSGraphicsContext.restoreGraphicsState()
    guard let png = rep.representation(using: .png, properties: [:]) else {
        fatalError("Failed to encode PNG for \(size)")
    }
    return png
}

let fm = FileManager.default
try? fm.removeItem(atPath: outputIconset)
try fm.createDirectory(atPath: outputIconset, withIntermediateDirectories: true)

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

for (name, px) in specs {
    let png = renderIconPNG(size: px)
    try png.write(to: URL(fileURLWithPath: outputIconset).appendingPathComponent(name))
    if px == 1024, let masterPNGPath {
        try png.write(to: URL(fileURLWithPath: masterPNGPath))
    }
}
print("Compiled transparent iconset at \(outputIconset)")
