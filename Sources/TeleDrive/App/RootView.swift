import SwiftUI
import TeleDriveCore

struct RootView: View {
    @EnvironmentObject private var model: AppModel
    @State private var destinationToRemove: StorageDestination?

    var body: some View {
        NavigationSplitView {
            sidebar
                .navigationSplitViewColumnWidth(min: 210, ideal: 240)
        } detail: {
            detailContent
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    model.isShowingInspector.toggle()
                } label: {
                    Label("Inspector", systemImage: "sidebar.right")
                }
                .keyboardShortcut("i", modifiers: [.command])
                .help("Toggle File Inspector (⌘I)")

                Button {
                    Task { await model.refreshFiles(fullReconcile: true) }
                } label: {
                    Label("Sync", systemImage: "arrow.clockwise")
                }
                .keyboardShortcut("r", modifiers: [.command])
                .help("Synchronize storage with Telegram (⌘R)")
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
        .sheet(isPresented: $model.isShowingDestinationSheet) {
            DestinationSheetView()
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
        switch model.selectedSection {
        case .allFiles, .recent, .largeFiles, .duplicates:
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
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "paperplane.fill")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 34, height: 34)
                    .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 9))
                VStack(alignment: .leading, spacing: 1) {
                    Text("TeleDrive").font(.headline)
                    Text(model.storageDestination?.title ?? "Saved Messages")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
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
                                    model.selectedSection == section ? Color.accentColor.opacity(0.13) : .clear,
                                    in: RoundedRectangle(cornerRadius: 8)
                                )
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(model.selectedSection == section ? Color.accentColor : .primary)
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
