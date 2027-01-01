import AppKit
import SwiftUI
import TeleDriveCore

struct MenuBarExtraView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Connection status header
            HStack(spacing: 8) {
                Circle()
                    .fill(model.isConnected && model.connectionState == .ready ? Color.green : Color.secondary)
                    .frame(width: 8, height: 8)
                VStack(alignment: .leading, spacing: 1) {
                    Text("TeleDrive").font(.headline)
                    Text(model.isConnected ? "\(model.accountName) • \(model.connectionState.label)" : "Not connected")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
            }

            Divider()

            // Active transfers summary
            if !model.activeUploads.isEmpty || !model.activeDownloads.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("ACTIVE TRANSFERS")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.tertiary)
                    ForEach(model.activeUploads.prefix(3)) { task in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Image(systemName: "arrow.up.circle.fill").font(.caption2).foregroundStyle(Color.accentColor)
                                Text(task.fileName).font(.caption).lineLimit(1)
                                Spacer()
                                Text("\(Int(task.progress * 100))%").font(.caption2.monospacedDigit())
                            }
                            ProgressView(value: task.progress)
                        }
                    }
                    ForEach(model.activeDownloads.prefix(3)) { task in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Image(systemName: "arrow.down.circle.fill").font(.caption2).foregroundStyle(.green)
                                Text(task.fileName).font(.caption).lineLimit(1)
                                Spacer()
                                Text("\(Int(task.progress * 100))%").font(.caption2.monospacedDigit())
                            }
                            ProgressView(value: task.progress)
                        }
                    }
                }
                Divider()
            }

            // Recent files quick access
            if model.isConnected && !model.recentFilesForMenuBar.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("RECENT FILES")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.tertiary)
                    ForEach(model.recentFilesForMenuBar.prefix(5)) { file in
                        Button {
                            openMainWindow()
                            model.previewFile(file)
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: file.symbol).font(.caption).foregroundStyle(Color.accentColor)
                                Text(file.effectiveName).font(.caption).lineLimit(1)
                                Spacer()
                                Text(file.formattedSize).font(.caption2).foregroundStyle(.secondary)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                Divider()
            }

            // Actions
            VStack(alignment: .leading, spacing: 6) {
                Button {
                    openMainWindow()
                    model.presentUploadPanel()
                } label: {
                    Label("Upload Files…", systemImage: "arrow.up.doc")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.borderedProminent)
                .disabled(!model.isConnected)

                Button {
                    openMainWindow()
                } label: {
                    Label("Open TeleDrive", systemImage: "macwindow")
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.bordered)

                Divider()

                Button("Quit TeleDrive") {
                    model.shutdown()
                    NSApplication.shared.terminate(nil)
                }
                .buttonStyle(.plain)
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .padding(14)
        .frame(width: 280)
    }

    private func openMainWindow() {
        NSApplication.shared.activate(ignoringOtherApps: true)
        openWindow(id: "main")
    }
}
