import AppKit
import SwiftUI
import TeleDriveCore

struct UpdateSheetView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Image(systemName: "arrow.down.app.fill")
                    .font(.title2)
                    .foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Software Updates").font(.title2.bold())
                    Text("Current version: TeleDrive \(model.updateService.currentVersion.description)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
            }

            Divider()

            statusView

            Spacer()

            Text("Updates are verified by SHA-256 checksum and never installed silently. Public automatic updates require Developer ID code signing, notarization, and EdDSA feed signatures.")
                .font(.caption2)
                .foregroundStyle(.tertiary)
        }
        .padding(22)
        .frame(width: 460, height: 380)
        .task {
            if case .idle = model.updateState {
                await model.checkForUpdates()
            }
        }
    }

    @ViewBuilder
    private var statusView: some View {
        switch model.updateState {
        case .idle, .checking:
            HStack(spacing: 10) {
                ProgressView()
                Text("Checking Sparkle appcast feed…").foregroundStyle(.secondary)
            }
            .padding(.vertical, 16)

        case .upToDate(let current):
            VStack(alignment: .leading, spacing: 10) {
                Label("TeleDrive \(current.description) is up to date.", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                    .font(.headline)
                Button("Check Again") { Task { await model.checkForUpdates() } }
                    .buttonStyle(.bordered)
            }

        case .updateAvailable(let release):
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("\(release.title) (\(release.version.description))")
                        .font(.headline)
                    Spacer()
                    if release.isCryptographicallySigned {
                        TeleDriveStatusPill(text: "EdDSA Signed", tint: .green)
                    } else {
                        TeleDriveStatusPill(text: "Dev / Ad-Hoc Build", tint: .orange)
                    }
                }

                if !release.releaseNotes.isEmpty {
                    ScrollView {
                        Text(release.releaseNotes)
                            .font(.caption)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(height: 110)
                    .padding(8)
                    .background(TeleDriveTheme.Colors.surface, in: RoundedRectangle(cornerRadius: 8))
                }

                HStack {
                    Button("Download & Verify Update") {
                        Task { await model.downloadAvailableUpdate(release) }
                    }
                    .buttonStyle(.borderedProminent)

                    Button("Later") { dismiss() }
                        .buttonStyle(.bordered)
                }
            }

        case .downloading(let release, let progress):
            VStack(alignment: .leading, spacing: 10) {
                Text("Downloading \(release.title)…").font(.headline)
                ProgressView(value: progress)
                HStack {
                    Text("\(Int(progress * 100))% • Verifying size & SHA-256 upon completion")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Cancel Download") {
                        model.cancelUpdateDownload()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }

        case .readyToInstall(let release, let url):
            VStack(alignment: .leading, spacing: 12) {
                Label("Download Verified — Ready for Manual Installation", systemImage: "checkmark.shield.fill")
                    .font(.headline)
                    .foregroundStyle(.green)
                Text("SHA-256 integrity check passed for \(release.title). TeleDrive uses a download-and-verify workflow rather than automatic in-place bundle replacement — open the verified disk image to install.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack {
                    Button("Open Verified Disk Image…") {
                        NSWorkspace.shared.open(url)
                    }
                    .buttonStyle(.borderedProminent)
                    Button("Reveal in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([url])
                    }
                    .buttonStyle(.bordered)
                }
            }

        case .failed(let message):
            VStack(alignment: .leading, spacing: 10) {
                Label("Update Check Failed", systemImage: "exclamationmark.triangle.fill")
                    .font(.headline)
                    .foregroundStyle(.orange)
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Button("Retry") { Task { await model.checkForUpdates() } }
                    .buttonStyle(.bordered)
            }
        }
    }
}
