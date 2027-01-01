import SwiftUI

/// Exact geometric cloud silhouette matching `TeleDrive-Mark.svg` and `AppIcon.icns`.
struct TeleDriveCloudShape: Shape {
    func path(in rect: CGRect) -> Path {
        let sx = rect.width / 100.0
        let sy = rect.height / 100.0
        let ox = rect.minX
        let oy = rect.minY

        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: ox + x * sx, y: oy + y * sy)
        }

        let c1 = pt(27, 60)
        let r1 = 16.0 * sx
        let c2 = pt(53, 46)
        let r2 = 22.0 * sx
        let c3 = pt(74, 61)
        let r3 = 15.0 * sx

        let p12 = pt(31.05, 44.52)
        let p23 = pt(75.00, 46.03)

        let a1Start = Angle(radians: .pi / 2.0)
        let a1End = Angle(radians: Double(atan2(p12.y - c1.y, p12.x - c1.x)))

        let a2Start = Angle(radians: Double(atan2(p12.y - c2.y, p12.x - c2.x)))
        let a2End = Angle(radians: Double(atan2(p23.y - c2.y, p23.x - c2.x)))

        let a3Start = Angle(radians: Double(atan2(p23.y - c3.y, p23.x - c3.x)))
        let a3End = Angle(radians: .pi / 2.0)

        var path = Path()
        // SwiftUI Path uses y-down coordinates, so clockwise: false traces visually clockwise on screen.
        path.addArc(center: c1, radius: r1, startAngle: a1Start, endAngle: a1End, clockwise: false)
        path.addArc(center: c2, radius: r2, startAngle: a2Start, endAngle: a2End, clockwise: false)
        path.addArc(center: c3, radius: r3, startAngle: a3Start, endAngle: a3End, clockwise: false)
        path.closeSubpath()
        return path
    }
}

/// Standalone geometric TeleDrive brand mark (symbol only, no text).
struct TeleDriveBrandMark: View {
    @Environment(\.colorScheme) private var colorScheme
    var size: CGFloat = 28
    var showTileBackground: Bool = false

    var body: some View {
        ZStack {
            if showTileBackground {
                RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(red: 0.125, green: 0.145, blue: 0.180),
                                Color(red: 0.063, green: 0.075, blue: 0.098)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: size * 0.24, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.12), lineWidth: 0.75)
                    }
            }

            let markDimension = showTileBackground ? size * 0.78 : size
            GeometryReader { geo in
                let w = geo.size.width
                let sx = w / 100.0

                ZStack {
                    TeleDriveCloudShape()
                        .fill(
                            LinearGradient(
                                colors: colorScheme == .dark
                                    ? [
                                        Color(red: 0.369, green: 0.918, blue: 0.831), // #5EEAD4
                                        Color(red: 0.133, green: 0.827, blue: 0.933), // #22D3EE
                                        Color(red: 0.055, green: 0.647, blue: 0.914)  // #0EA5E9
                                    ]
                                    : [
                                        Color(red: 0.176, green: 0.831, blue: 0.749), // #2DD4BF
                                        Color(red: 0.024, green: 0.714, blue: 0.831), // #06B6D4
                                        Color(red: 0.008, green: 0.518, blue: 0.780)  // #0284C7
                                    ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )

                    Circle()
                        .fill(
                            LinearGradient(
                                colors: [
                                    Color(red: 0.204, green: 0.827, blue: 0.600).opacity(0.84),
                                    Color(red: 0.051, green: 0.580, blue: 0.533).opacity(0.84)
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 39.0 * sx, height: 39.0 * sx)
                        .position(x: 27.0 * sx, y: 60.0 * sx)

                    Circle()
                        .stroke(Color.white.opacity(0.26), lineWidth: max(0.75, w * 0.015))
                        .frame(width: 44.0 * sx, height: 44.0 * sx)
                        .position(x: 53.0 * sx, y: 46.0 * sx)
                }
                .clipShape(TeleDriveCloudShape())
            }
            .frame(width: markDimension, height: markDimension)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// Separate horizontal brand lockup: geometric TeleDrive cloud symbol + editable `TeleDrive` wordmark.
struct TeleDriveWordmarkLockup: View {
    enum Size {
        case compact   // Sidebar header
        case regular   // Login header, Settings About
        case prominent // Unconnected Welcome screen
    }

    @Environment(\.colorScheme) private var colorScheme
    var size: Size = .regular
    var subtitle: String?

    private var iconSize: CGFloat {
        switch size {
        case .compact: return 28
        case .regular: return 34
        case .prominent: return 44
        }
    }

    private var fontSize: CGFloat {
        switch size {
        case .compact: return 16
        case .regular: return 20
        case .prominent: return 26
        }
    }

    private var spacing: CGFloat {
        switch size {
        case .compact: return 9
        case .regular: return 11
        case .prominent: return 13
        }
    }

    private var brandAccent: Color {
        colorScheme == .dark
            ? TeleDriveTheme.Brand.cyanDark
            : TeleDriveTheme.Brand.cyanLight
    }

    var body: some View {
        HStack(spacing: spacing) {
            TeleDriveBrandMark(size: iconSize, showTileBackground: size == .compact)

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 0) {
                    Text("Tele")
                        .foregroundStyle(.primary)
                    Text("Drive")
                        .foregroundStyle(brandAccent)
                }
                .font(.system(size: fontSize, weight: .semibold, design: .default))
                .tracking(-0.45)

                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(subtitle.map { "TeleDrive, \($0)" } ?? "TeleDrive")
    }
}
