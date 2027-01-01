import SwiftUI

/// Native macOS design tokens inspired by Apple Finder, iCloud Drive, and Linear.
/// Uses adaptive AppKit semantic colors with accessible contrast and restrained visual hierarchy.
enum TeleDriveTheme {
    enum Spacing {
        static let xs: CGFloat = 4
        static let sm: CGFloat = 8
        static let md: CGFloat = 12
        static let lg: CGFloat = 16
        static let xl: CGFloat = 24
    }

    enum Radius {
        static let sm: CGFloat = 6
        static let md: CGFloat = 10
        static let lg: CGFloat = 12
    }

    enum Brand {
        static let cyanLight = Color(red: 0.031, green: 0.569, blue: 0.698)   // #0891B2
        static let cyanDark = Color(red: 0.133, green: 0.827, blue: 0.933)    // #22D3EE
        static let emeraldLight = Color(red: 0.051, green: 0.580, blue: 0.533) // #0D9488
        static let emeraldDark = Color(red: 0.204, green: 0.827, blue: 0.600)  // #34D399
        static let charcoal = Color(red: 0.086, green: 0.102, blue: 0.129)     // #161A21
    }

    enum Colors {
        static let windowBackground = Color(nsColor: .windowBackgroundColor)
        static let surface = Color(nsColor: .controlBackgroundColor)
        static let separator = Color(nsColor: .separatorColor)
        static let subtleFill = Color(nsColor: .controlBackgroundColor).opacity(0.65)
        static let accentTint = Color.accentColor.opacity(0.12)
        static let success = Color.green
        static let warning = Color.orange
        static let danger = Color.red
    }
}

struct TeleDriveMetricCard: View {
    let title: String
    let value: String
    let subtitle: String
    let systemImage: String
    let tint: Color

    var body: some View {
        VStack(alignment: .leading, spacing: TeleDriveTheme.Spacing.sm) {
            HStack {
                Text(title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer()
                Image(systemName: systemImage)
                    .font(.callout)
                    .foregroundStyle(tint)
            }
            Text(value)
                .font(.title2.weight(.semibold).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(subtitle)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
        .padding(TeleDriveTheme.Spacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(TeleDriveTheme.Colors.surface, in: RoundedRectangle(cornerRadius: TeleDriveTheme.Radius.md))
        .overlay {
            RoundedRectangle(cornerRadius: TeleDriveTheme.Radius.md)
                .strokeBorder(TeleDriveTheme.Colors.separator.opacity(0.45), lineWidth: 0.75)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title): \(value). \(subtitle)")
    }
}

struct TeleDriveSectionHeader: View {
    let title: String
    var actionLabel: String?
    var action: (() -> Void)?

    var body: some View {
        HStack {
            Text(title)
                .font(.headline)
            Spacer()
            if let actionLabel, let action {
                Button(actionLabel, action: action)
                    .buttonStyle(.link)
                    .font(.caption)
            }
        }
    }
}

struct TeleDriveStatusPill: View {
    let text: String
    let tint: Color

    var body: some View {
        Text(text)
            .font(.caption2.weight(.medium))
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(tint.opacity(0.14), in: Capsule())
            .foregroundStyle(tint)
    }
}
