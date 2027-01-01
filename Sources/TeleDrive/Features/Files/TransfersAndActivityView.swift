import SwiftUI
import TeleDriveCore

enum TransferCenterFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case active = "Active"
    case uploads = "Uploads"
    case downloads = "Downloads"
    case failed = "Failed"
    case completed = "Completed"

    var id: String { rawValue }
}

struct TransferCenterView: View {
    @EnvironmentObject private var model: AppModel
    @State private var filter: TransferCenterFilter = .all

    private var filteredUploads: [UploadTaskRecord] {
        switch filter {
        case .all, .uploads: return model.uploadTasks
        case .active: return model.uploadTasks.filter { $0.status.isActive }
        case .downloads: return []
        case .failed: return model.uploadTasks.filter { $0.status == .failed }
        case .completed: return model.uploadTasks.filter { $0.status == .completed }
        }
    }

    private var filteredDownloads: [DownloadTaskRecord] {
        switch filter {
        case .all, .downloads: return model.downloadTasks
        case .active: return model.downloadTasks.filter { $0.status.isActive }
        case .uploads: return []
        case .failed: return model.downloadTasks.filter { $0.status == .failed }
        case .completed: return model.downloadTasks.filter { $0.status == .completed }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Transfer Center").font(.largeTitle.bold())
                    Text("\(model.activeUploads.count + model.activeDownloads.count) active • \(model.failedUploads.count + model.failedDownloads.count) failed")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Clear Completed") {
                    model.uploadEngine.clearCompletedUploads()
                    model.downloadEngine.clearCompletedDownloads()
                }
                .buttonStyle(.bordered)
                .disabled(
                    !model.uploadTasks.contains(where: { $0.status == .completed }) &&
                    !model.downloadTasks.contains(where: { $0.status == .completed })
                )

                Button("Upload Files…") {
                    model.presentUploadPanel()
                }
                .buttonStyle(.borderedProminent)
                .disabled(!model.isConnected)
            }
            .padding(.horizontal, 24)
            .padding(.top, 20)
            .padding(.bottom, 12)

            Picker("Filter", selection: $filter) {
                ForEach(TransferCenterFilter.allCases) { item in
                    Text(item.rawValue).tag(item)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 24)
            .padding(.bottom, 12)

            if filteredUploads.isEmpty && filteredDownloads.isEmpty {
                ContentUnavailableView {
                    Label("No transfers", systemImage: "arrow.up.arrow.down.circle")
                } description: {
                    Text(filter == .all
                        ? "Upload files or download items from Telegram to monitor live progress here."
                        : "No transfers match the \"\(filter.rawValue)\" filter.")
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    if !filteredUploads.isEmpty {
                        Section("Uploads (\(filteredUploads.count))") {
                            ForEach(filteredUploads) { task in
                                UploadTaskRow(task: task)
                                    .padding(.vertical, 4)
                            }
                        }
                    }
                    if !filteredDownloads.isEmpty {
                        Section("Downloads (\(filteredDownloads.count))") {
                            ForEach(filteredDownloads) { task in
                                DownloadTaskRow(task: task)
                                    .padding(.vertical, 4)
                            }
                        }
                    }
                }
                .listStyle(.inset)
            }
        }
        .background(TeleDriveTheme.Colors.windowBackground)
    }
}

private struct UploadTaskRow: View {
    @EnvironmentObject private var model: AppModel
    let task: UploadTaskRecord

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: statusIcon)
                    .foregroundStyle(statusColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text(task.fileName).font(.headline).lineLimit(1)
                    HStack(spacing: 6) {
                        Text("\(ByteCountFormatter.string(fromByteCount: task.fileSize, countStyle: .file)) • \(task.status.displayLabel)")
                        if task.status == .inProgress, let speed = model.formattedSpeed(for: task.id) {
                            Text("• \(speed)")
                                .monospacedDigit()
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                Spacer()
                actionButtons
            }

            if task.status.isActive {
                ProgressView(value: task.progress)
                HStack {
                    Text("\(ByteCountFormatter.string(fromByteCount: task.bytesUploaded, countStyle: .file)) of \(ByteCountFormatter.string(fromByteCount: task.fileSize, countStyle: .file))")
                    Spacer()
                    Text("\(Int(task.progress * 100))%").monospacedDigit()
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
            }

            if let error = task.lastError, !error.isEmpty {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Upload \(task.fileName), \(task.status.displayLabel)")
    }

    @ViewBuilder
    private var actionButtons: some View {
        HStack(spacing: 8) {
            if task.status.isActive {
                Button("Cancel") { model.cancelUpload(task) }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }
            if task.status == .failed || task.status == .cancelled || task.status == .pausedForNetwork {
                Button("Retry") { model.retryUpload(task) }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            }
            if task.status.isTerminal {
                Button("Dismiss") { model.dismissUpload(task) }
                    .buttonStyle(.plain)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var statusIcon: String {
        switch task.status {
        case .queued: return "clock"
        case .inProgress: return "arrow.up.circle.fill"
        case .pausedForNetwork: return "wifi.exclamationmark"
        case .completed: return "checkmark.circle.fill"
        case .failed: return "exclamationmark.triangle.fill"
        case .cancelled: return "xmark.circle"
        }
    }

    private var statusColor: Color {
        switch task.status {
        case .queued, .cancelled: return .secondary
        case .inProgress: return .accentColor
        case .pausedForNetwork: return .orange
        case .completed: return .green
        case .failed: return .red
        }
    }
}

private struct DownloadTaskRow: View {
    @EnvironmentObject private var model: AppModel
    let task: DownloadTaskRecord

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: statusIcon)
                    .foregroundStyle(statusColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text(task.fileName).font(.headline).lineLimit(1)
                    HStack(spacing: 6) {
                        Text("\(ByteCountFormatter.string(fromByteCount: task.fileSize, countStyle: .file)) • \(task.status.displayLabel)")
                        if task.status == .inProgress, let speed = model.formattedSpeed(for: task.id) {
                            Text("• \(speed)")
                                .monospacedDigit()
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                Spacer()
                HStack(spacing: 8) {
                    if task.status == .completed {
                        Button("Show in Finder") { model.revealInFinder(task.destinationPath) }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    }
                    if task.status.isActive {
                        Button("Cancel") { model.cancelDownload(task) }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    }
                    if task.status == .failed || task.status == .cancelled {
                        Button("Retry") { model.retryDownload(task) }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                    }
                    if task.status.isTerminal {
                        Button("Dismiss") { model.dismissDownload(task) }
                            .buttonStyle(.plain)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            if task.status.isActive {
                ProgressView(value: task.progress)
                HStack {
                    Text("\(ByteCountFormatter.string(fromByteCount: task.bytesDownloaded, countStyle: .file)) of \(ByteCountFormatter.string(fromByteCount: task.fileSize, countStyle: .file))")
                    Spacer()
                    Text("\(Int(task.progress * 100))%").monospacedDigit()
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
            }

            if let error = task.lastError, !error.isEmpty {
                Label(error, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Download \(task.fileName), \(task.status.displayLabel)")
    }

    private var statusIcon: String {
        switch task.status {
        case .queued: return "clock"
        case .inProgress: return "arrow.down.circle.fill"
        case .pausedForNetwork: return "wifi.exclamationmark"
        case .completed: return "checkmark.circle.fill"
        case .failed: return "exclamationmark.triangle.fill"
        case .cancelled: return "xmark.circle"
        }
    }

    private var statusColor: Color {
        switch task.status {
        case .queued, .cancelled: return .secondary
        case .inProgress: return .green
        case .pausedForNetwork: return .orange
        case .completed: return .green
        case .failed: return .red
        }
    }
}

struct StorageActivityView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Storage Activity").font(.largeTitle.bold())
                    if let lastSync = model.lastSyncedAt {
                        Text("Last synced \(lastSync.formatted(date: .abbreviated, time: .shortened))")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("Recent uploads, downloads, and synchronization events")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Button("Refresh") {
                    model.refreshOperationHistory()
                }
                .buttonStyle(.bordered)
            }
            .padding(.horizontal, 24)
            .padding(.top, 20)
            .padding(.bottom, 14)

            if model.operationHistory.isEmpty {
                ContentUnavailableView {
                    Label("No activity yet", systemImage: "list.bullet.rectangle")
                } description: {
                    Text("Storage operations such as syncs, uploads, and downloads will appear here.")
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(model.operationHistory) { entry in
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: entry.succeeded ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                            .foregroundStyle(entry.succeeded ? .green : .orange)
                            .padding(.top, 2)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(entry.title).font(.headline)
                            Text(entry.detail)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                        Spacer()
                        Text(entry.timestamp.formatted(date: .abbreviated, time: .shortened))
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.vertical, 3)
                }
                .listStyle(.inset)
            }
        }
        .background(TeleDriveTheme.Colors.windowBackground)
    }
}
