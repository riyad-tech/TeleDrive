import SwiftUI
import TeleDriveCore

struct RootView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openWindow) private var openWindow
    @State private var destinationToRemove: StorageDestination?
    @State private var columnVisibility: NavigationSplitViewVisibility = .all

    var body: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            sidebar
                .navigationSplitViewColumnWidth(min: 215, ideal: 245, max: 320)
        } detail: {
            detailContent
        }
        .toolbar(id: "TeleDriveMainToolbar") {
            ToolbarItem(id: "inspector", placement: .primaryAction) {
                Button {
                    if reduceMotion {
                        model.isShowingInspector.toggle()
                    } else {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            model.isShowingInspector.toggle()
                        }
                    }
                } label: {
                    Label("Inspector", systemImage: "sidebar.right")
                }
                .help("Toggle File Inspector (⌘I)")
                .accessibilityLabel("Toggle File Inspector")
            }

            ToolbarItem(id: "sync", placement: .primaryAction) {
                Button {
                    Task { await model.refreshFiles(fullReconcile: true) }
                } label: {
                    Label("Sync", systemImage: "arrow.clockwise")
                }
                .help("Synchronize storage with Telegram (⌘R)")
                .accessibilityLabel("Synchronize with Telegram")
                .disabled(!model.isConnected || model.isSyncing)
            }

            ToolbarItem(id: "uploadFolder", placement: .primaryAction) {
                Button {
                    model.presentUploadFolderPanel()
                } label: {
                    Label("Upload Folder", systemImage: "folder.badge.plus")
                }
                .help("Upload an entire folder preserving hierarchy (⌘⇧U)")
                .accessibilityLabel("Upload Folder")
                .disabled(!model.isConnected)
            }

            ToolbarItem(id: "upload", placement: .primaryAction) {
                Button {
                    model.presentUploadPanel()
                } label: {
                    Label("Upload Files", systemImage: "arrow.up.doc")
                }
                .help("Upload files to Telegram (⌘U)")
                .accessibilityLabel("Upload Files")
                .disabled(!model.isConnected)
            }
        }
        .sheet(isPresented: $model.isShowingLogin) {
            LoginView()
                .environmentObject(model)
                .frame(width: 480, height: 540)
        }
        .sheet(isPresented: $model.isShowingDestinationSheet) {
            DestinationSheetView()
                .environmentObject(model)
        }
        .sheet(isPresented: $model.isShowingUpdateSheet) {
            UpdateSheetView()
                .environmentObject(model)
        }
        .sheet(item: $model.previewingFile) { file in
            FilePreviewSheet(file: file)
                .environmentObject(model)
        }
        .confirmationDialog(
            "Remove storage destination from TeleDrive?",
            isPresented: Binding(
                get: { destinationToRemove != nil },
                set: { if !$0 { destinationToRemove = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let dest = destinationToRemove {
                Button("Remove \"\(dest.title)\"", role: .destructive) {
                    model.removeDestination(dest)
                    destinationToRemove = nil
                }
            }
            Button("Cancel", role: .cancel) { destinationToRemove = nil }
        } message: {
            Text("This removes the channel and its local cache from TeleDrive only. Your messages and files in Telegram will NOT be deleted.")
        }
    }

    @ViewBuilder
    private var detailContent: some View {
        VStack(spacing: 0) {
            if case .degraded(let reason) = model.startupState {
                HStack(spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                    Text(reason)
                        .font(.callout)
                        .lineLimit(2)
                    Spacer()
                    Button("Retry") {
                        Task { await model.bootstrap(forceRetry: true) }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Color.orange.opacity(0.12))
                Divider()
            }

            if case .failed(let message) = model.authState {
                HStack(spacing: 10) {
                    Image(systemName: "wifi.exclamationmark")
                        .foregroundStyle(.red)
                    Text(message)
                        .font(.callout)
                        .lineLimit(2)
                    Spacer()
                    Button("Retry") {
                        Task { await model.retryTelegramSession() }
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    Button("Account…") {
                        model.connect()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .background(Color.red.opacity(0.10))
                Divider()
            }

            switch model.selectedSection {
            case .dashboard:
                DashboardView()
            case .allFiles, .recent, .favorites, .largeFiles, .duplicates:
                FileBrowserView()
            case .transfers:
                TransferCenterView()
            case .activity:
                StorageActivityView()
            }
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
        case .transfers:
            return model.activeUploads.count + model.activeDownloads.count + model.failedUploads.count + model.failedDownloads.count
        case .favorites:
            return model.favoriteFileKeys.count
        default:
            return 0
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 14) {
            TeleDriveWordmarkLockup(
                size: .compact,
                subtitle: model.storageDestination?.title ?? "Saved Messages"
            )
            .padding(.top, 6)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    // Library / Smart Views
                    VStack(alignment: .leading, spacing: 3) {
                        Text("LIBRARY")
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
                                .padding(.vertical, 6)
                                .padding(.horizontal, 10)
                                .background(
                                    model.selectedSection == section ? TeleDriveTheme.Colors.accentTint : .clear,
                                    in: RoundedRectangle(cornerRadius: 8)
                                )
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(model.selectedSection == section ? Color.accentColor : .primary)
                            .accessibilityLabel(section.rawValue)
                            .accessibilityValue(count > 0 ? "\(count) items" : "")
                        }
                    }

                    // Pinned Folders Quick Access
                    if model.isConnected && !model.pinnedFolders.isEmpty {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("PINNED FOLDERS")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.tertiary)
                                .padding(.leading, 10)

                            ForEach(model.pinnedFolders) { folder in
                                Button {
                                    model.selectedSection = .allFiles
                                    model.openFolder(folder.id)
                                } label: {
                                    Label(folder.name, systemImage: "pin.fill")
                                        .font(.callout)
                                        .lineLimit(1)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .padding(.vertical, 5)
                                        .padding(.horizontal, 10)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .contextMenu {
                                    Button("Unpin Folder") { model.togglePinFolder(folder) }
                                }
                            }
                        }
                    }

                    // Multi-Channel Storage Destinations
                    if model.isConnected {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text("DESTINATIONS")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.tertiary)
                                Spacer()
                                Button {
                                    model.isShowingDestinationSheet = true
                                } label: {
                                    Image(systemName: "plus.circle")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                .buttonStyle(.plain)
                                .help("Add or create private storage channel")
                                .accessibilityLabel("Add Private Storage Channel")
                            }
                            .padding(.horizontal, 10)

                            ForEach(model.destinations) { dest in
                                let isActive = model.storageDestination?.chatID == dest.chatID
                                Button {
                                    model.switchDestination(dest)
                                } label: {
                                    HStack(spacing: 8) {
                                        Image(systemName: dest.kind == .savedMessages ? "bookmark.fill" : "lock.shield.fill")
                                            .font(.caption)
                                        Text(dest.title).lineLimit(1)
                                        Spacer()
                                        if isActive {
                                            Circle().fill(Color.accentColor).frame(width: 6, height: 6)
                                        }
                                    }
                                    .font(.callout)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.vertical, 6)
                                    .padding(.horizontal, 10)
                                    .background(
                                        isActive ? Color.accentColor.opacity(0.1) : .clear,
                                        in: RoundedRectangle(cornerRadius: 8)
                                    )
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .contextMenu {
                                    Button("Sync Destination") {
                                        model.switchDestination(dest)
                                        Task { await model.refreshFiles(fullReconcile: true) }
                                    }
                                    if dest.kind != .savedMessages {
                                        Divider()
                                        Button("Remove from TeleDrive…", role: .destructive) {
                                            destinationToRemove = dest
                                        }
                                    }
                                }
                            }
                        }

                        // Overview
                        VStack(alignment: .leading, spacing: 4) {
                            Text("INDEXED STORAGE")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.tertiary)
                                .padding(.leading, 10)
                            VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    Text("Files").foregroundStyle(.secondary)
                                    Spacer()
                                    Text("\(model.files.count)").monospacedDigit()
                                }
                                HStack {
                                    Text("Indexed size").foregroundStyle(.secondary)
                                    Spacer()
                                    Text(model.formattedTotalStoredSize).monospacedDigit()
                                }
                            }
                            .font(.caption)
                            .padding(10)
                            .background(TeleDriveTheme.Colors.subtleFill, in: RoundedRectangle(cornerRadius: 8))
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 8) {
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
                HStack(spacing: 6) {
                    Button { model.connect() } label: {
                        Label(
                            model.isConnected ? "Account & Session" : "Connect Telegram",
                            systemImage: model.isConnected ? "person.crop.circle" : "person.crop.circle.badge.plus"
                        )
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.bordered)

                    Button {
                        openWindow(id: "about")
                    } label: {
                        Image(systemName: "info.circle")
                    }
                    .buttonStyle(.bordered)
                    .help("About TeleDrive")
                    .accessibilityLabel("About TeleDrive")
                }
            }
        }
        .padding(14)
        .background(.regularMaterial)
    }
}
