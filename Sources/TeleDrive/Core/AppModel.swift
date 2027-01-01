import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class AppModel: ObservableObject {
    @Published var selectedSection: DriveSection = .allFiles
    @Published var searchText = ""
    @Published var files: [DriveFile] = []
    @Published var isConnected = false
    @Published var accountName = "Not connected"
    @Published var statusMessage = "Connect your Telegram account to get started."
    @Published var isShowingLogin = false
    @Published var isShowingImporter = false
    @Published var isUploading = false
    @Published var uploadProgress = 0.0
    @Published var themeChoice = "System"

    private let telegram = TelegramService.shared

    init() {
        themeChoice = UserDefaults.standard.string(forKey: "teleDrive.theme") ?? "System"
    }

    var visibleFiles: [DriveFile] {
        let base = searchText.isEmpty ? files : files.filter { $0.name.localizedCaseInsensitiveContains(searchText) }
        switch selectedSection {
        case .allFiles, .recent: return base
        case .uploads: return base
        case .downloads: return []
        case .favorites: return []
        }
    }

    func connect() {
        isShowingLogin = true
    }

    func importFiles(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        Task {
            isUploading = true
            uploadProgress = 0
            defer { isUploading = false }
            for (index, url) in urls.enumerated() {
                do {
                    let access = url.startAccessingSecurityScopedResource()
                    defer { if access { url.stopAccessingSecurityScopedResource() } }
                    try await telegram.upload(fileURL: url)
                    uploadProgress = Double(index + 1) / Double(urls.count)
                } catch {
                    statusMessage = "Upload failed: \(error.localizedDescription)"
                    return
                }
            }
            statusMessage = "Upload completed. Refresh your Telegram storage to view files."
            await refreshFiles()
        }
    }

    func refreshFiles() async {
        do {
            files = try await telegram.fetchStorageFiles()
            statusMessage = "\(files.count) files loaded from Telegram."
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    func download(_ file: DriveFile) {
        Task {
            do {
                try await telegram.download(file: file)
            } catch {
                statusMessage = "Download failed: \(error.localizedDescription)"
            }
        }
    }
}
