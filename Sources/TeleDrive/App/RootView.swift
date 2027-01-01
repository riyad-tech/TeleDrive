import SwiftUI
import TeleDriveCore

struct RootView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 200, ideal: 230)
        } detail: {
            detailContent
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    Task { await model.refreshFiles(fullReconcile: true) }
                } label: {
                    Label("Sync", systemImage: "arrow.clockwise")
                }
                .help("Synchronize storage with Telegram")
                .disabled(!model.isConnected || model.isSyncing)

                Button {
                    model.presentUploadPanel()
                } label: {
                    Label("Upload", systemImage: "arrow.up.doc")
                }
                .keyboardShortcut("u", modifiers: [.command])
                .help("Upload files to Telegram (⌘U)")
                .disabled(!model.isConnected)
            }
        }
        .sheet(isPresented: $model.isShowingLogin) {
            LoginView()
                .environmentObject(model)
                .frame(width: 480, height: 540)
        }
    }

    @ViewBuilder
    private var detailContent: some View {
        switch model.selectedSection {
        case .allFiles, .recent:
            FileBrowserView()
        case .uploads:
            UploadsQueueView()
        case .downloads:
            DownloadsQueueView()
        case .activity:
            StorageActivityView()
        }
    }

    private var connectionIndicatorColor: Color {
        guard model.isConnected else { return .secondary }
        switch model.connectionState {
        case .ready: return .green
        case .connecting, .connectingToProxy, .updating: return .orange
        case .waitingForNetwork, .disconnected: return .yellow
        }
    }

    private func badgeCount(for section: DriveSection) -> Int {
        switch section {
        case .uploads:
            return model.activeUploads.count + model.failedUploads.count
        case .downloads:
            return model.activeDownloads.count + model.failedDownloads.count
        default:
            return 0
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 10) {
                Image(systemName: "paperplane.fill")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 1) {
                    Text("TeleDrive").font(.headline)
                    Text(model.storageDestination?.title ?? "Saved Messages")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .padding(.top, 8)

            VStack(alignment: .leading, spacing: 4) {
                Text("STORAGE")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .padding(.leading, 10)

                ForEach(DriveSection.allCases) { section in
                    let count = badgeCount(for: section)
                    Button {
                        model.selectedSection = section
                    } label: {
                        HStack {
                            Label(section.rawValue, systemImage: section.icon)
                            Spacer()
                            if count > 0 {
                                Text("\(count)")
                                    .font(.caption2.monospacedDigit().weight(.semibold))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.accentColor.opacity(0.18), in: Capsule())
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 7)
                        .padding(.horizontal, 10)
                        .background(
                            model.selectedSection == section ? Color.accentColor.opacity(0.13) : .clear,
                            in: RoundedRectangle(cornerRadius: 8)
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(model.selectedSection == section ? Color.accentColor : .primary)
                }
            }

            if model.isConnected {
                VStack(alignment: .leading, spacing: 4) {
                    Text("OVERVIEW")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .padding(.leading, 10)
                    VStack(alignment: .leading, spacing: 4) {
                        HStack {
                            Text("Indexed files").foregroundStyle(.secondary)
                            Spacer()
                            Text("\(model.files.count)").monospacedDigit()
                        }
                        HStack {
                            Text("Total size").foregroundStyle(.secondary)
                            Spacer()
                            Text(model.formattedTotalStoredSize).monospacedDigit()
                        }
                    }
                    .font(.caption)
                    .padding(10)
                    .background(Color(nsColor: .controlBackgroundColor).opacity(0.6), in: RoundedRectangle(cornerRadius: 8))
                }
            }

            Spacer()

            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Circle().fill(connectionIndicatorColor).frame(width: 8, height: 8)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(model.isConnected ? model.accountName : "Telegram not connected")
                            .font(.caption.weight(.medium))
                            .lineLimit(1)
                        if model.isConnected {
                            Text(model.connectionState.label)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                Button { model.connect() } label: {
                    Label(
                        model.isConnected ? "Account & Session" : "Connect Telegram",
                        systemImage: model.isConnected ? "person.crop.circle" : "person.crop.circle.badge.plus"
                    )
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(14)
        .background(.regularMaterial)
    }
}
