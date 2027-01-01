import SwiftUI
import TeleDriveCore
import UniformTypeIdentifiers

struct FileBrowserView: View {
    @EnvironmentObject private var model: AppModel
    @State private var selectedFile: DriveFile.ID?

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text(model.selectedSection.rawValue).font(.largeTitle.bold())
                    Text(model.statusMessage).font(.subheadline).foregroundStyle(.secondary)
                }
                Spacer()
                TextField("Search files", text: $model.searchText)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 230)
            }
            .padding(.horizontal, 28)
            .padding(.top, 26)
            .padding(.bottom, 20)

            if model.isUploading {
                VStack(alignment: .leading, spacing: 6) {
                    HStack { Text("Uploading files…"); Spacer(); Text("\(Int(model.uploadProgress * 100))%") }
                        .font(.caption)
                    ProgressView(value: model.uploadProgress)
                }
                .padding(.horizontal, 28)
                .padding(.bottom, 14)
            }

            if !model.isConnected {
                ContentUnavailableView {
                    Label("Connect Telegram", systemImage: "paperplane")
                } description: {
                    Text("Sign in with your Telegram account to use your Saved Messages as your private cloud.")
                } actions: {
                    Button("Connect Telegram") { model.connect() }.buttonStyle(.borderedProminent)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if model.visibleFiles.isEmpty {
                ContentUnavailableView {
                    Label("No files yet", systemImage: "folder")
                } description: {
                    Text("Upload a document to begin building your Telegram cloud library.")
                } actions: {
                    Button("Choose Files") { model.isShowingImporter = true }.buttonStyle(.borderedProminent)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Table(model.visibleFiles, selection: $selectedFile) {
                    TableColumn("Name") { file in
                        Label(file.name, systemImage: file.symbol)
                            .lineLimit(1)
                    }
                    TableColumn("Size") { file in Text(file.formattedSize).foregroundStyle(.secondary) }
                        .width(100)
                    TableColumn("Modified") { file in Text(file.modifiedAt.formatted(date: .abbreviated, time: .shortened)).foregroundStyle(.secondary) }
                        .width(190)
                }
                .padding(.horizontal, 18)
            }
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }
}
