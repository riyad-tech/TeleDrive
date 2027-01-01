import AppKit
import CoreGraphics
import Foundation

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

    ctx.setAllowsAntialiasing(true)
    ctx.setShouldAntialias(true)

    // macOS standard icon inset (~8.5% margin for squircle)
    let inset = s * 0.085
    let rect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let cornerRadius = rect.width * 0.225
    let bgPath = CGPath(roundedRect: rect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)

    // Subtle drop shadow
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.015), blur: s * 0.03, color: NSColor.black.withAlphaComponent(0.28).cgColor)
    ctx.addPath(bgPath)
    ctx.setFillColor(NSColor(calibratedRed: 0.08, green: 0.16, blue: 0.28, alpha: 1.0).cgColor)
    ctx.fillPath()
    ctx.restoreGState()

    // Background rich slate-to-cerulean native gradient clipped to squircle
    ctx.saveGState()
    ctx.addPath(bgPath)
    ctx.clip()

    let colorSpace = CGColorSpaceCreateDeviceRGB()
    let colors = [
        NSColor(calibratedRed: 0.10, green: 0.44, blue: 0.88, alpha: 1.0).cgColor,
        NSColor(calibratedRed: 0.06, green: 0.20, blue: 0.42, alpha: 1.0).cgColor
    ] as CFArray
    if let gradient = CGGradient(colorsSpace: colorSpace, colors: colors, locations: [0.0, 1.0]) {
        ctx.drawLinearGradient(
            gradient,
            start: CGPoint(x: rect.midX, y: rect.maxY),
            end: CGPoint(x: rect.midX, y: rect.minY),
            options: []
        )
    }

    // Subtle top specular highlight
    ctx.setStrokeColor(NSColor.white.withAlphaComponent(0.22).cgColor)
    ctx.setLineWidth(max(1.0, s * 0.012))
    ctx.addPath(bgPath)
    ctx.strokePath()

    // Original geometric cloud vault silhouette
    let cx = rect.midX
    let cy = rect.midY - rect.height * 0.02
    let cw = rect.width * 0.62
    let ch = rect.height * 0.34

    let cloudPath = CGMutablePath()
    let baseRect = CGRect(x: cx - cw * 0.5, y: cy - ch * 0.48, width: cw, height: ch * 0.56)
    cloudPath.addRoundedRect(in: baseRect, cornerWidth: ch * 0.28, cornerHeight: ch * 0.28)
    cloudPath.addEllipse(in: CGRect(x: cx - cw * 0.34, y: cy - ch * 0.14, width: cw * 0.42, height: cw * 0.42))
    cloudPath.addEllipse(in: CGRect(x: cx - cw * 0.02, y: cy - ch * 0.22, width: cw * 0.36, height: cw * 0.36))

    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.012), blur: s * 0.025, color: NSColor.black.withAlphaComponent(0.22).cgColor)
    ctx.addPath(cloudPath)
    ctx.setFillColor(NSColor.white.withAlphaComponent(0.96).cgColor)
    ctx.fillPath()
    ctx.restoreGState()

    // Crisp upward sync/drive chevron cutout inside cloud
    let arrowPath = CGMutablePath()
    let aw = cw * 0.22
    let ah = ch * 0.34
    let ay = cy - ch * 0.24
    arrowPath.move(to: CGPoint(x: cx, y: ay + ah))
    arrowPath.addLine(to: CGPoint(x: cx - aw, y: ay + ah * 0.28))
    arrowPath.addLine(to: CGPoint(x: cx - aw * 0.36, y: ay + ah * 0.28))
    arrowPath.addLine(to: CGPoint(x: cx - aw * 0.36, y: ay - ah * 0.32))
    arrowPath.addLine(to: CGPoint(x: cx + aw * 0.36, y: ay - ah * 0.32))
    arrowPath.addLine(to: CGPoint(x: cx + aw * 0.36, y: ay + ah * 0.28))
    arrowPath.addLine(to: CGPoint(x: cx + aw, y: ay + ah * 0.28))
    arrowPath.closeSubpath()

    ctx.addPath(arrowPath)
    ctx.setFillColor(NSColor(calibratedRed: 0.08, green: 0.34, blue: 0.72, alpha: 1.0).cgColor)
    ctx.fillPath()

    ctx.restoreGState()
    NSGraphicsContext.restoreGraphicsState()
    guard let png = rep.representation(using: .png, properties: [:]) else {
        fatalError("Failed to encode PNG for \(size)")
    }
    return png
}

let outputIconset = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "/tmp/TeleDriveAppIcon.iconset"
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
}
print("Generated iconset at \(outputIconset)")
