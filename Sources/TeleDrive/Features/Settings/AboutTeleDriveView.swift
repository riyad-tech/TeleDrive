import AppKit
import SwiftUI
import TeleDriveCore

/// Subtle, Light/Dark-adaptive external support button for Buy Me a Coffee.
struct SupportCoffeeButton: View {
    @Environment(\.colorScheme) private var colorScheme
    @State private var showUnconfiguredNotice = false

    private var accentColor: Color {
        colorScheme == .dark
            ? Color(red: 0.98, green: 0.78, blue: 0.28)
            : Color(red: 0.70, green: 0.45, blue: 0.04)
    }

    var body: some View {
        Button {
            if let url = TeleDriveBrandInfo.activeDonationURL() {
                NSWorkspace.shared.open(url)
            } else {
                showUnconfiguredNotice = true
            }
        } label: {
            Label(TeleDriveBrandInfo.supportButtonTitle, systemImage: "cup.and.saucer.fill")
                .font(.callout.weight(.medium))
                .foregroundStyle(accentColor)
                .padding(.horizontal, 12)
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
        .alert("Donation URL Not Configured", isPresented: $showUnconfiguredNotice) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Set the `TeleDriveDonationURL` key in Info.plist (or `TeleDriveBrandInfo.placeholderDonationURLString`) to your verified Buy Me a Coffee HTTPS link before enabling external donations.")
        }
    }
}

/// Dedicated native macOS About TeleDrive window.
struct AboutTeleDriveView: View {
    private var versionText: String {
        let short = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "100"
        return "Version \(short) (\(build))"
    }

    var body: some View {
        VStack(spacing: 16) {
            TeleDriveWordmarkLockup(
                size: .prominent,
                subtitle: "Native macOS Telegram Cloud Storage"
            )
            .padding(.top, 8)

            VStack(spacing: 4) {
                Text(versionText)
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
                Text(TeleDriveBrandInfo.engineDescription)
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }

            Divider()
                .frame(maxWidth: 260)

            Text(TeleDriveBrandInfo.developerCredit)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.primary)

            SupportCoffeeButton()

            Text("Local virtual folders and queues are stored in SQLite. API credentials and TDLib database keys are stored in macOS Keychain.")
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 320)
                .padding(.top, 4)
        }
        .padding(24)
        .frame(width: 390, height: 320)
    }
}
