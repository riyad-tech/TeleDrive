import AppKit
import SwiftUI
import TeleDriveCore

/// Subtle, Light/Dark-adaptive "Buy Me a Coffee" button with "Link Coming Soon" caption.
/// Remains visually present and strictly non-navigating until a verified HTTPS donation URL is configured.
struct SupportCoffeeButton: View {
    @Environment(\.colorScheme) private var colorScheme

    private var activeURL: URL? {
        TeleDriveBrandInfo.activeDonationURL()
    }

    private var accentColor: Color {
        colorScheme == .dark
            ? Color(red: 0.98, green: 0.78, blue: 0.28)
            : Color(red: 0.68, green: 0.43, blue: 0.03)
    }

    var body: some View {
        VStack(spacing: 4) {
            Button {
                if let url = activeURL {
                    NSWorkspace.shared.open(url)
                }
            } label: {
                Label(TeleDriveBrandInfo.supportButtonTitle, systemImage: "cup.and.saucer.fill")
                    .font(.callout.weight(.medium))
                    .foregroundStyle(accentColor)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(
                        accentColor.opacity(colorScheme == .dark ? 0.14 : 0.10),
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(accentColor.opacity(0.28), lineWidth: 0.75)
                    }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(TeleDriveBrandInfo.supportButtonTitle)
            .accessibilityHint(activeURL == nil ? TeleDriveBrandInfo.supportComingSoonCaption : "Opens Buy Me a Coffee in your browser")

            if activeURL == nil {
                Text(TeleDriveBrandInfo.supportComingSoonCaption)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// Dedicated native macOS About TeleDrive window.
struct AboutTeleDriveView: View {
    @Environment(\.colorScheme) private var colorScheme

    private var versionText: String {
        let short = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0"
        return "Version \(short)"
    }

    private var brandAccent: Color {
        colorScheme == .dark
            ? TeleDriveTheme.Brand.cyanDark
            : TeleDriveTheme.Brand.cyanLight
    }

    var body: some View {
        VStack(spacing: 14) {
            TeleDriveBrandMark(size: 56, showTileBackground: true)
                .padding(.top, 8)

            VStack(spacing: 4) {
                HStack(spacing: 0) {
                    Text("Tele")
                        .foregroundStyle(.primary)
                    Text("Drive")
                        .foregroundStyle(brandAccent)
                }
                .font(.system(size: 24, weight: .semibold))
                .tracking(-0.45)

                Text(versionText)
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            Text(TeleDriveBrandInfo.tagline)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            Divider()
                .frame(maxWidth: 240)
                .padding(.vertical, 2)

            Text(TeleDriveBrandInfo.developerCredit)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.primary)

            SupportCoffeeButton()
                .padding(.top, 2)
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 24)
        .frame(width: 360, height: 320)
    }
}
