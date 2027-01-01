import SwiftUI
import TeleDriveCore

struct FileInspectorView: View {
    @EnvironmentObject private var model: AppModel
    let file: DriveFile
    let onRename: (DriveFile) -> Void
    let onMove: ([DriveFile]) -> Void
    let onDelete: ([DriveFile]) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(spacing: 10) {
                    FileThumbnailView(
                        file: file,
                        cachedURL: model.previewCache.existingCachedURL(for: file),
                        size: 96
                    )
                    Text(file.effectiveName)
                        .font(.headline)
                        .multilineTextAlignment(.center)
                        .lineLimit(3)
                    Text(file.formattedSize)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 8)

                HStack(spacing: 8) {
                    Button {
                        model.previewFile(file)
                    } label: {
                        Label("Quick Look", systemImage: "eye")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)

                    Button {
                        model.downloadToDownloadsFolder(file)
                    } label: {
                        Label("Download", systemImage: "arrow.down.circle")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }

                Divider()

                VStack(alignment: .leading, spacing: 8) {
                    Text("DETAILS")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.tertiary)

                    inspectorRow("Type", value: "\(file.fileCategory.rawValue) (\(file.mimeType))")
                    inspectorRow("Size", value: file.formattedSize)
                    inspectorRow("Preview Status", value: model.previewCache.existingCachedURL(for: file) != nil ? "Cached locally" : "Remote (downloads on preview)")
                    inspectorRow("Uploaded", value: file.modifiedAt.formatted(date: .abbreviated, time: .shortened))

                    if file.displayName != nil && file.displayName != file.name {
                        inspectorRow("Local Name", value: file.effectiveName)
                        inspectorRow("Telegram File", value: file.name)
                    } else {
                        inspectorRow("Telegram File", value: file.name)
                    }

                    inspectorRow("Folder", value: model.folderPathDescription(for: file))
                    inspectorRow("Message ID", value: "\(file.telegramMessageID)")

                    if file.isDuplicate {
                        Label("Duplicate detected in storage", systemImage: "doc.on.doc.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }

                    if let sha = file.sha256, !sha.isEmpty {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("SHA-256")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Text(sha)
                                .font(.system(.caption2, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .textSelection(.enabled)
                                .lineLimit(2)
                        }
                    }
                }

                Divider()

                VStack(alignment: .leading, spacing: 8) {
                    Button { model.toggleFavorite(file) } label: {
                        Label(
                            model.isFavorite(file) ? "Remove from Favorites" : "Add to Favorites",
                            systemImage: model.isFavorite(file) ? "star.slash" : "star"
                        )
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.bordered)

                    Button { onRename(file) } label: {
                        Label("Rename Display Name…", systemImage: "pencil")
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.bordered)

                    Button { onMove([file]) } label: {
                        Label("Move to Folder…", systemImage: "folder")
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.bordered)

                    Button { model.presentSaveAsPanel(for: file) } label: {
                        Label("Save As…", systemImage: "square.and.arrow.down")
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.bordered)

                    Button(role: .destructive) { onDelete([file]) } label: {
                        Label("Delete from Telegram…", systemImage: "trash")
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.bordered)
                }
            }
            .padding(16)
        }
        .frame(width: 260)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.45))
    }

    private func inspectorRow(_ label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.caption)
                .textSelection(.enabled)
        }
    }
}
