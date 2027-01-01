import SwiftUI
import TeleDriveCore
import UniformTypeIdentifiers

struct FileBrowserView: View {
    @EnvironmentObject private var model: AppModel
    @State private var selectedFileID: DriveFile.ID?
    @State private var isDropTargeted = false

    var body: some View {
        VStack(spacing: 0) {
            headerBar

            if let errorBanner = model.errorBanner {
                errorStrip(errorBanner)
            }

            if !model.activeUploads.isEmpty || !model.activeDownloads.isEmpty {
                activeTransfersStrip
            }

            if !model.failedUploads.isEmpty {
                failedUploadsStrip
            }

            mainContent
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .overlay {
            if isDropTargeted && model.isConnected {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
                    .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
                    .padding(16)
                    .overlay {
                        VStack(spacing: 8) {
                            Image(systemName: "arrow.up.doc.fill")
                                .font(.system(size: 32))
                                .foregroundStyle(Color.accentColor)
                            Text("Drop files to upload to \(model.storageDestination?.title ?? "Saved Messages")")
                                .font(.headline)
                        }
                    }
                    .allowsHitTesting(false)
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            handleDrop(providers: providers)
        }
    }

    private var headerBar: some View {
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(model.selectedSection.rawValue)
                        .font(.largeTitle.bold())
                    if model.isSyncing {
                        ProgressView().controlSize(.small)
                    }
                }
                Text(model.statusMessage)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            TextField("Search files", text: $model.searchText)
                .textFieldStyle(.roundedBorder)
                .frame(width: 220)
        }
        .padding(.horizontal, 24)
        .padding(.top, 20)
        .padding(.bottom, 14)
    }

    private func errorStrip(_ message: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
            Text(message)
                .font(.caption)
                .lineLimit(2)
            Spacer()
            Button {
                model.errorBanner = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.caption)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Color.red.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
        .padding(.horizontal, 24)
        .padding(.bottom, 10)
    }

    private var activeTransfersStrip: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(model.activeUploads.prefix(2)) { task in
                HStack(spacing: 10) {
                    Image(systemName: "arrow.up.circle.fill").foregroundStyle(Color.accentColor)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(task.fileName).font(.caption.weight(.medium)).lineLimit(1)
                            Spacer()
                            Text("\(Int(task.progress * 100))%")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        ProgressView(value: task.progress)
                    }
                    Button { model.cancelUpload(task) } label: {
                        Image(systemName: "xmark.circle").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Cancel upload")
                }
            }

            ForEach(model.activeDownloads.prefix(2)) { task in
                HStack(spacing: 10) {
                    Image(systemName: "arrow.down.circle.fill").foregroundStyle(.green)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(task.fileName).font(.caption.weight(.medium)).lineLimit(1)
                            Spacer()
                            Text("\(Int(task.progress * 100))%")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        ProgressView(value: task.progress)
                    }
                    Button { model.cancelDownload(task) } label: {
                        Image(systemName: "xmark.circle").foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .help("Cancel download")
                }
            }
        }
        .padding(12)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
        .padding(.horizontal, 24)
        .padding(.bottom, 10)
    }

    private var failedUploadsStrip: some View {
        HStack(spacing: 10) {
            Image(systemName: "arrow.up.circle.badge.exclamationmark")
                .foregroundStyle(.orange)
            Text("\(model.failedUploads.count) upload(s) failed.")
                .font(.caption.weight(.medium))
            Spacer()
            Button("View & Retry") {
                model.selectedSection = .uploads
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
        .padding(.horizontal, 24)
        .padding(.bottom, 10)
    }

    @ViewBuilder
    private var mainContent: some View {
        if !model.isConnected {
            ContentUnavailableView {
                Label("Connect Telegram", systemImage: "paperplane")
            } description: {
                Text("Sign in with your Telegram account to use Saved Messages as your private macOS cloud storage.")
            } actions: {
                Button("Connect Telegram") { model.connect() }
                    .buttonStyle(.borderedProminent)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if model.visibleFiles.isEmpty {
            ContentUnavailableView {
                Label(model.searchText.isEmpty ? "No files in storage yet" : "No matching files", systemImage: "folder")
            } description: {
                Text(
                    model.searchText.isEmpty
                        ? "Drag and drop files here or click Upload to store documents in Telegram Saved Messages."
                        : "Try a different search query."
                )
            } actions: {
                if model.searchText.isEmpty {
                    HStack {
                        Button("Upload Files…") { model.presentUploadPanel() }
                            .buttonStyle(.borderedProminent)
                        Button("Sync from Telegram") {
                            Task { await model.refreshFiles(fullReconcile: true) }
                        }
                        .buttonStyle(.bordered)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            Table(model.visibleFiles, selection: $selectedFileID) {
                TableColumn("Name") { file in
                    HStack(spacing: 8) {
                        Image(systemName: file.symbol)
                            .foregroundStyle(Color.accentColor)
                            .frame(width: 18)
                        Text(file.name)
                            .lineLimit(1)
                        if file.isDuplicate {
                            Text("Duplicate")
                                .font(.caption2)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Color.orange.opacity(0.15), in: Capsule())
                                .foregroundStyle(.orange)
                        }
                    }
                }

                TableColumn("Size") { file in
                    Text(file.formattedSize)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
                .width(96)

                TableColumn("Modified") { file in
                    Text(file.modifiedAt.formatted(date: .abbreviated, time: .shortened))
                        .foregroundStyle(.secondary)
                }
                .width(160)

                TableColumn("Actions") { file in
                    HStack(spacing: 6) {
                        Button {
                            model.downloadToDownloadsFolder(file)
                        } label: {
                            Image(systemName: "arrow.down.circle")
                        }
                        .buttonStyle(.borderless)
                        .help("Download to Downloads folder")

                        Button {
                            model.presentSaveAsPanel(for: file)
                        } label: {
                            Image(systemName: "square.and.arrow.down")
                        }
                        .buttonStyle(.borderless)
                        .help("Save As…")
                    }
                }
                .width(72)
            }
            .padding(.horizontal, 16)
        }
    }

    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        guard model.isConnected else { return false }
        let fileProviders = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
        guard !fileProviders.isEmpty else { return false }

        Task { @MainActor in
            var urls: [URL] = []
            for provider in fileProviders {
                if let url = await loadFileURL(from: provider) {
                    urls.append(url)
                }
            }
            if !urls.isEmpty {
                model.enqueueUploads(urls)
            }
        }
        return true
    }

    private func loadFileURL(from provider: NSItemProvider) async -> URL? {
        await withCheckedContinuation { continuation in
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                if let data = item as? Data, let url = URL(dataRepresentation: data, relativeTo: nil) {
                    continuation.resume(returning: url)
                } else if let url = item as? URL {
                    continuation.resume(returning: url)
                } else {
                    continuation.resume(returning: nil)
                }
            }
        }
    }
}
