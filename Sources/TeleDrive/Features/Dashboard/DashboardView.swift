import SwiftUI
import TeleDriveCore

struct DashboardView: View {
    @EnvironmentObject private var model: AppModel

    private var summary: DashboardSummary { model.dashboardSummary }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: TeleDriveTheme.Spacing.xl) {
                header

                if !model.isConnected {
                    VStack(spacing: TeleDriveTheme.Spacing.lg) {
                        TeleDriveWordmarkLockup(size: .prominent)
                        Text("Personal cloud storage powered by your Telegram account.")
                            .font(.headline)
                            .foregroundStyle(.primary)
                        Text("Sign in with Telegram to view your indexed files, virtual folders, transfers, and recent activity.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 420)
                        Button("Connect Telegram") { model.connect() }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.large)
                    }
                    .frame(maxWidth: .infinity, minHeight: 340)
                } else {
                    kpiGrid

                    if !model.pinnedFolders.isEmpty || !model.recentlyOpenedFiles.isEmpty {
                        quickAccessSection
                    }

                    destinationsSection

                    HStack(alignment: .top, spacing: TeleDriveTheme.Spacing.lg) {
                        recentTransfersColumn
                        recentActivityColumn
                    }
                }
            }
            .padding(TeleDriveTheme.Spacing.xl)
        }
        .background(TeleDriveTheme.Colors.windowBackground)
    }

    private var header: some View {
        HStack(alignment: .center) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Overview")
                    .font(.largeTitle.bold())
                Text(model.statusMessage)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if model.isConnected {
                HStack(spacing: TeleDriveTheme.Spacing.sm) {
                    Button {
                        Task { await model.refreshFiles(fullReconcile: true) }
                    } label: {
                        Label("Sync Now", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(.bordered)
                    .disabled(model.isSyncing)

                    Button {
                        model.presentUploadPanel()
                    } label: {
                        Label("Upload Files…", systemImage: "arrow.up.doc")
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
        }
    }

    private var kpiGrid: some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 190, maximum: 280), spacing: TeleDriveTheme.Spacing.md)],
            spacing: TeleDriveTheme.Spacing.md
        ) {
            TeleDriveMetricCard(
                title: "Indexed Files",
                value: "\(summary.totalIndexedFiles)",
                subtitle: "Across \(max(1, summary.destinationCount)) destination(s)",
                systemImage: "doc.on.doc",
                tint: .accentColor
            )
            TeleDriveMetricCard(
                title: "Indexed Size",
                value: summary.formattedIndexedSize,
                subtitle: "Local index total — not Telegram quota",
                systemImage: "internaldrive",
                tint: .blue
            )
            TeleDriveMetricCard(
                title: "Active Transfers",
                value: "\(summary.activeTransferCount)",
                subtitle: "\(summary.activeUploadCount) upload(s), \(summary.activeDownloadCount) download(s)",
                systemImage: "arrow.up.arrow.down.circle",
                tint: summary.activeTransferCount > 0 ? .green : .secondary
            )
            TeleDriveMetricCard(
                title: "Failed Transfers",
                value: "\(summary.failedTransferCount)",
                subtitle: summary.failedTransferCount == 0 ? "All transfers healthy" : "Open Transfer Center to retry",
                systemImage: "exclamationmark.triangle",
                tint: summary.failedTransferCount > 0 ? .orange : .secondary
            )
        }
    }

    private var quickAccessSection: some View {
        VStack(alignment: .leading, spacing: TeleDriveTheme.Spacing.md) {
            TeleDriveSectionHeader(title: "Quick Access")

            if !model.pinnedFolders.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Pinned Folders")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: TeleDriveTheme.Spacing.sm) {
                            ForEach(model.pinnedFolders) { folder in
                                Button {
                                    model.selectedSection = .allFiles
                                    model.openFolder(folder.id)
                                } label: {
                                    Label(folder.name, systemImage: "pin.fill")
                                        .font(.callout)
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 7)
                                        .background(TeleDriveTheme.Colors.surface, in: RoundedRectangle(cornerRadius: TeleDriveTheme.Radius.sm))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }

            if !model.recentlyOpenedFiles.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Recently Opened")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: 200, maximum: 260), spacing: TeleDriveTheme.Spacing.sm)],
                        spacing: TeleDriveTheme.Spacing.sm
                    ) {
                        ForEach(model.recentlyOpenedFiles.prefix(6)) { file in
                            Button {
                                model.previewFile(file)
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: file.symbol)
                                        .foregroundStyle(Color.accentColor)
                                        .frame(width: 22)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(file.effectiveName)
                                            .font(.callout.weight(.medium))
                                            .lineLimit(1)
                                        Text(file.formattedSize)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                }
                                .padding(10)
                                .background(TeleDriveTheme.Colors.surface, in: RoundedRectangle(cornerRadius: TeleDriveTheme.Radius.sm))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    private var destinationsSection: some View {
        VStack(alignment: .leading, spacing: TeleDriveTheme.Spacing.md) {
            TeleDriveSectionHeader(title: "Storage Destinations", actionLabel: "Add Channel…") {
                model.isShowingDestinationSheet = true
            }

            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 220, maximum: 300), spacing: TeleDriveTheme.Spacing.md)],
                spacing: TeleDriveTheme.Spacing.md
            ) {
                ForEach(model.destinations) { dest in
                    let isActive = model.storageDestination?.chatID == dest.chatID
                    Button {
                        model.switchDestination(dest)
                        model.selectedSection = .allFiles
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: dest.kind == .savedMessages ? "bookmark.fill" : "lock.shield.fill")
                                .font(.title3)
                                .foregroundStyle(Color.accentColor)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(dest.title).font(.callout.weight(.semibold)).lineLimit(1)
                                Text(dest.kind == .savedMessages ? "Default Telegram Cloud" : "Private Channel")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if isActive {
                                TeleDriveStatusPill(text: "Active", tint: .accentColor)
                            }
                        }
                        .padding(12)
                        .background(TeleDriveTheme.Colors.surface, in: RoundedRectangle(cornerRadius: TeleDriveTheme.Radius.md))
                        .overlay {
                            RoundedRectangle(cornerRadius: TeleDriveTheme.Radius.md)
                                .strokeBorder(isActive ? Color.accentColor.opacity(0.6) : TeleDriveTheme.Colors.separator.opacity(0.4), lineWidth: 1)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var recentTransfersColumn: some View {
        VStack(alignment: .leading, spacing: TeleDriveTheme.Spacing.sm) {
            TeleDriveSectionHeader(title: "Recent Transfers", actionLabel: "Open Transfer Center") {
                model.selectedSection = .transfers
            }

            if summary.recentUploads.isEmpty && summary.recentDownloads.isEmpty {
                Text("No uploads or downloads yet.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(TeleDriveTheme.Colors.surface, in: RoundedRectangle(cornerRadius: TeleDriveTheme.Radius.md))
            } else {
                VStack(spacing: 8) {
                    ForEach(summary.recentUploads.prefix(3)) { task in
                        HStack(spacing: 8) {
                            Image(systemName: "arrow.up.circle.fill")
                                .foregroundStyle(task.status == .failed ? .red : .accentColor)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(task.fileName).font(.caption.weight(.medium)).lineLimit(1)
                                Text(task.status.displayLabel).font(.caption2).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if task.status.isActive {
                                Text("\(Int(task.progress * 100))%").font(.caption2.monospacedDigit())
                            }
                        }
                        .padding(10)
                        .background(TeleDriveTheme.Colors.surface, in: RoundedRectangle(cornerRadius: TeleDriveTheme.Radius.sm))
                    }
                    ForEach(summary.recentDownloads.prefix(3)) { task in
                        HStack(spacing: 8) {
                            Image(systemName: "arrow.down.circle.fill")
                                .foregroundStyle(task.status == .failed ? .red : .green)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(task.fileName).font(.caption.weight(.medium)).lineLimit(1)
                                Text(task.status.displayLabel).font(.caption2).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if task.status.isActive {
                                Text("\(Int(task.progress * 100))%").font(.caption2.monospacedDigit())
                            }
                        }
                        .padding(10)
                        .background(TeleDriveTheme.Colors.surface, in: RoundedRectangle(cornerRadius: TeleDriveTheme.Radius.sm))
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var recentActivityColumn: some View {
        VStack(alignment: .leading, spacing: TeleDriveTheme.Spacing.sm) {
            TeleDriveSectionHeader(title: "Recent Activity", actionLabel: "View All") {
                model.selectedSection = .activity
            }

            if summary.recentActivity.isEmpty {
                Text("No storage activity recorded yet.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(TeleDriveTheme.Colors.surface, in: RoundedRectangle(cornerRadius: TeleDriveTheme.Radius.md))
            } else {
                VStack(spacing: 8) {
                    ForEach(summary.recentActivity) { entry in
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: entry.succeeded ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                .font(.caption)
                                .foregroundStyle(entry.succeeded ? .green : .orange)
                                .padding(.top, 2)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.title).font(.caption.weight(.medium)).lineLimit(1)
                                Text(entry.detail).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer()
                            Text(entry.timestamp.formatted(date: .omitted, time: .shortened))
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                        .padding(10)
                        .background(TeleDriveTheme.Colors.surface, in: RoundedRectangle(cornerRadius: TeleDriveTheme.Radius.sm))
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
