import SwiftUI
import TeleDriveCore

/// Universal File Preview Sheet handling cached previews, remote Telegram download progress,
/// explicit large-file download confirmation, native inline Quick Look, and graceful metadata fallback.
struct FilePreviewSheet: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss

    let file: DriveFile

    @State private var localURL: URL?
    @State private var isLoading = false
    @State private var requiresLargeFileConfirmation = false
    @State private var errorMessage: String?

    private var formatKind: PreviewFormatKind {
        PreviewFormatKind.classify(fileName: file.effectiveName, mimeType: file.mimeType)
    }

    var body: some View {
        VStack(spacing: 0) {
            // Header
            HStack(spacing: 12) {
                Image(systemName: file.symbol)
                    .font(.title3)
                    .foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text(file.effectiveName)
                        .font(.headline)
                        .lineLimit(1)
                    Text("\(formatKind.rawValue) • \(file.formattedSize) • \(localURL != nil ? "Cached locally" : "Remote on Telegram")")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()

                if let localURL {
                    Button {
                        QuickLookPresenter.shared.present(urls: [localURL])
                    } label: {
                        Label("Full-Size Quick Look", systemImage: "arrow.up.left.and.arrow.down.right")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                Button {
                    model.downloadToDownloadsFolder(file)
                } label: {
                    Label("Download", systemImage: "arrow.down.circle")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button {
                    model.previewCache.cancelActivePreview()
                    dismiss()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title3)
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.escape, modifiers: [])
            }
            .padding(14)

            Divider()

            // Content Area
            Group {
                if let localURL {
                    if formatKind.supportsNativeQuickLook {
                        InlineQuickLookView(url: localURL)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        unsupportedMetadataFallback(cachedURL: localURL)
                    }
                } else if isLoading {
                    VStack(spacing: 14) {
                        ProgressView(value: model.previewCache.downloadProgress > 0 ? model.previewCache.downloadProgress : nil)
                            .frame(width: 260)
                        Text(model.previewCache.downloadProgress > 0
                             ? "Downloading from Telegram for preview… \(Int(model.previewCache.downloadProgress * 100))%"
                             : "Requesting file from Telegram…")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Button("Cancel") {
                            model.previewCache.cancelActivePreview()
                            isLoading = false
                            dismiss()
                        }
                        .buttonStyle(.bordered)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if requiresLargeFileConfirmation {
                    VStack(spacing: 14) {
                        Image(systemName: "arrow.down.doc.fill")
                            .font(.system(size: 38))
                            .foregroundStyle(.orange)
                        Text("Large File Preview")
                            .font(.title3.weight(.semibold))
                        Text("\"\(file.effectiveName)\" is \(file.formattedSize), which exceeds the automatic preview limit (\(ByteCountFormatter.string(fromByteCount: model.previewCache.maxAutoPreviewBytes, countStyle: .file))).")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 420)
                        HStack(spacing: 10) {
                            Button("Download to Preview") {
                                Task { await loadPreview(allowLargeFile: true) }
                            }
                            .buttonStyle(.borderedProminent)
                            Button("Save to Downloads") {
                                model.downloadToDownloadsFolder(file)
                                dismiss()
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                    .padding(24)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let errorMessage {
                    VStack(spacing: 14) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 36))
                            .foregroundStyle(.orange)
                        Text("Preview Unavailable")
                            .font(.title3.weight(.semibold))
                        Text(errorMessage)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 420)
                        HStack(spacing: 10) {
                            Button("Retry Preview") {
                                Task { await loadPreview(allowLargeFile: false) }
                            }
                            .buttonStyle(.borderedProminent)
                            Button("Download File") {
                                model.downloadToDownloadsFolder(file)
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                    .padding(24)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    unsupportedMetadataFallback(cachedURL: nil)
                }
            }
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .frame(minWidth: 720, minHeight: 540)
        .task(id: file.id) {
            await loadPreview(allowLargeFile: false)
        }
        .onDisappear {
            model.previewCache.cancelActivePreview()
        }
    }

    private func unsupportedMetadataFallback(cachedURL: URL?) -> some View {
        VStack(spacing: 16) {
            FileThumbnailView(file: file, cachedURL: cachedURL, size: 96)
            Text(file.effectiveName)
                .font(.title3.weight(.semibold))
            Text("Native inline preview is not available for \(file.mimeType).")
                .font(.subheadline)
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 6) {
                LabeledContent("File Type", value: "\(file.fileCategory.rawValue) (\(file.mimeType))")
                LabeledContent("File Size", value: file.formattedSize)
                LabeledContent("Uploaded", value: file.modifiedAt.formatted(date: .abbreviated, time: .shortened))
                LabeledContent("Folder", value: model.folderPathDescription(for: file))
                LabeledContent("Cache Status", value: cachedURL != nil ? "Cached locally" : "Stored on Telegram")
            }
            .font(.caption)
            .padding(14)
            .frame(maxWidth: 400)
            .background(TeleDriveTheme.Colors.surface, in: RoundedRectangle(cornerRadius: 10))

            HStack(spacing: 10) {
                if let cachedURL {
                    Button("Try System Quick Look") {
                        QuickLookPresenter.shared.present(urls: [cachedURL])
                    }
                    .buttonStyle(.bordered)
                }
                Button("Download to Downloads") {
                    model.downloadToDownloadsFolder(file)
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func loadPreview(allowLargeFile: Bool) async {
        errorMessage = nil
        requiresLargeFileConfirmation = false

        if let existing = model.previewCache.existingCachedURL(for: file) {
            localURL = existing
            return
        }

        isLoading = true
        defer { isLoading = false }

        do {
            let prepared = try await model.previewCache.preparePreviewURL(for: file, allowLargeFile: allowLargeFile)
            localURL = prepared
            model.recordFileOpened(file)
        } catch let error as TeleDriveError {
            if case .previewFileTooLarge = error {
                requiresLargeFileConfirmation = true
            } else {
                errorMessage = error.localizedDescription
            }
        } catch is CancellationError {
            // Cancelled cleanly when switching files or dismissing.
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
