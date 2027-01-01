import AppKit
import Combine
import SwiftUI
import TeleDriveCore
import UniformTypeIdentifiers

public enum BrowserViewMode: String, CaseIterable, Identifiable, Sendable {
    case list = "List"
    case grid = "Grid"
    public var id: String { rawValue }
    public var icon: String { self == .list ? "list.bullet" : "square.grid.2x2" }
}

public enum SearchScopeMode: String, CaseIterable, Identifiable, Sendable {
    case currentFolder = "Current Folder"
    case currentDestination = "This Channel"
    case allDestinations = "All Channels"
    public var id: String { rawValue }
}

@MainActor
public final class AppModel: ObservableObject {
    @Published public var selectedSection: DriveSection = .allFiles
    @Published public var searchText = ""
    @Published public var searchScopeMode: SearchScopeMode = .currentFolder
    @Published public var sortOption: FileSortOption = .dateNewest
    @Published public var typeFilter: FileTypeCategory?
    @Published public var viewMode: BrowserViewMode = .list
    @Published public var isShowingInspector = false
    @Published public var isShowingDestinationSheet = false

    @Published public var currentFolderID: UUID?
    @Published public var selectedFileIDs: Set<DriveFile.ID> = []
    @Published public private(set) var currentFolders: [VirtualFolder] = []
    @Published public private(set) var allFoldersInDestination: [VirtualFolder] = []
    @Published public private(set) var breadcrumbs: [VirtualFolder] = []

    @Published public private(set) var files: [DriveFile] = []
    @Published public private(set) var uploadTasks: [UploadTaskRecord] = []
    @Published public private(set) var downloadTasks: [DownloadTaskRecord] = []
    @Published public private(set) var operationHistory: [OperationHistoryEntry] = []
    @Published public private(set) var storageDestination: StorageDestination?
    @Published public private(set) var destinations: [StorageDestination] = []
    @Published public private(set) var isSyncing = false
    @Published public private(set) var lastSyncedAt: Date?

    @Published public private(set) var authState: TelegramAuthState = .unconfigured
    @Published public private(set) var connectionState: TelegramConnectionState = .disconnected
    @Published public private(set) var isConnected = false
    @Published public private(set) var currentUser: TelegramUserProfile?
    @Published public private(set) var accountName = "Not connected"
    @Published public var statusMessage = "Connect your Telegram account to get started."
    @Published public var errorBanner: String?
    @Published public var isShowingLogin = false
    @Published public var themeChoice = "System"

    public let telegram: any TelegramServicing
    public let database: StorageDatabase
    public let storageIndex: TelegramStorageIndex
    public let uploadEngine: UploadEngine
    public let downloadEngine: DownloadEngine
    public let fileManagerService: FileManagerService
    public let previewCache: PreviewCacheManager

    private var cancellables = Set<AnyCancellable>()
    private var didAutoSyncForSession = false

    public init(
        telegram: (any TelegramServicing & TelegramStorageTransport)? = nil,
        database: StorageDatabase? = nil
    ) {
        let resolvedTelegram = telegram ?? TelegramService.shared
        let resolvedDB: StorageDatabase
        if let database {
            resolvedDB = database
        } else {
            do {
                resolvedDB = try StorageDatabase()
            } catch {
                resolvedDB = try! StorageDatabase(path: ":memory:")
            }
        }

        self.telegram = resolvedTelegram
        self.database = resolvedDB
        self.storageIndex = TelegramStorageIndex(transport: resolvedTelegram, database: resolvedDB)
        self.uploadEngine = UploadEngine(transport: resolvedTelegram, database: resolvedDB)
        self.downloadEngine = DownloadEngine(transport: resolvedTelegram, database: resolvedDB)
        self.fileManagerService = FileManagerService(
            transport: resolvedTelegram,
            database: resolvedDB,
            storageIndex: self.storageIndex
        )
        self.previewCache = PreviewCacheManager(transport: resolvedTelegram)
        self.themeChoice = UserDefaults.standard.string(forKey: "teleDrive.theme") ?? "System"
        self.authState = resolvedTelegram.authState
        self.connectionState = resolvedTelegram.connectionState

        bindServices()
        applyAuthState(resolvedTelegram.authState)
        reloadFolders()
        refreshOperationHistory()
    }

    private func bindServices() {
        telegram.authStatePublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] state in
                self?.applyAuthState(state)
            }
            .store(in: &cancellables)

        telegram.connectionStatePublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] state in
                self?.connectionState = state
            }
            .store(in: &cancellables)

        storageIndex.$files
            .receive(on: DispatchQueue.main)
            .sink { [weak self] updated in
                self?.files = updated
            }
            .store(in: &cancellables)

        storageIndex.$destination
            .receive(on: DispatchQueue.main)
            .sink { [weak self] dest in
                self?.storageDestination = dest
                self?.reloadFolders()
            }
            .store(in: &cancellables)

        storageIndex.$destinations
            .receive(on: DispatchQueue.main)
            .sink { [weak self] list in
                self?.destinations = list
            }
            .store(in: &cancellables)

        storageIndex.$isSyncing
            .receive(on: DispatchQueue.main)
            .sink { [weak self] syncing in
                self?.isSyncing = syncing
            }
            .store(in: &cancellables)

        storageIndex.$lastSyncedAt
            .receive(on: DispatchQueue.main)
            .sink { [weak self] date in
                self?.lastSyncedAt = date
            }
            .store(in: &cancellables)

        uploadEngine.$tasks
            .receive(on: DispatchQueue.main)
            .sink { [weak self] tasks in
                self?.uploadTasks = tasks
                self?.refreshOperationHistory()
            }
            .store(in: &cancellables)

        downloadEngine.$tasks
            .receive(on: DispatchQueue.main)
            .sink { [weak self] tasks in
                self?.downloadTasks = tasks
                self?.refreshOperationHistory()
            }
            .store(in: &cancellables)
    }

    private func applyAuthState(_ state: TelegramAuthState) {
        authState = state
        switch state {
        case .ready(let profile):
            isConnected = true
            currentUser = profile
            accountName = profile.displayName
            statusMessage = "Connected as \(profile.displayName)."
            if !didAutoSyncForSession {
                didAutoSyncForSession = true
                Task {
                    await refreshFiles(fullReconcile: false)
                    uploadEngine.scheduleQueueProcessing()
                }
            }
        case .unconfigured:
            didAutoSyncForSession = false
            isConnected = false
            currentUser = nil
            accountName = "Not connected"
            statusMessage = "Connect your Telegram account to get started."
        case .initializing, .waitTdlibParameters:
            isConnected = false
            statusMessage = "Starting Telegram session…"
        case .waitPhoneNumber:
            isConnected = false
            statusMessage = "Enter your phone number to sign in to Telegram."
        case .waitCode:
            isConnected = false
            statusMessage = "Enter the Telegram login code to continue."
        case .waitPassword:
            isConnected = false
            statusMessage = "Enter your Two-Step Verification password."
        case .waitEmailAddress, .waitEmailCode:
            isConnected = false
            statusMessage = "Complete Telegram email verification to continue."
        case .waitRegistration:
            isConnected = false
            statusMessage = "Register this phone number in the official Telegram app first."
        case .loggingOut:
            didAutoSyncForSession = false
            isConnected = false
            currentUser = nil
            accountName = "Signing out…"
            statusMessage = "Signing out of Telegram…"
        case .closing, .closed:
            didAutoSyncForSession = false
            isConnected = false
            currentUser = nil
            accountName = "Not connected"
            statusMessage = "Telegram session closed."
        case .failed(let message):
            isConnected = false
            statusMessage = message
            errorBanner = message
        }
    }

    // MARK: - Query-Powered Visible Files

    public var visibleFiles: [DriveFile] {
        let activeChatID = storageDestination?.chatID
        let scope: FileSearchScope
        switch selectedSection {
        case .allFiles:
            if let activeChatID {
                switch searchScopeMode {
                case .currentFolder:
                    scope = .currentFolder(chatID: activeChatID, folderID: currentFolderID)
                case .currentDestination:
                    scope = .currentDestination(chatID: activeChatID)
                case .allDestinations:
                    scope = .allDestinations
                }
            } else {
                scope = .allDestinations
            }
        case .recent, .largeFiles, .duplicates:
            if let activeChatID, searchScopeMode != .allDestinations {
                scope = .currentDestination(chatID: activeChatID)
            } else {
                scope = .allDestinations
            }
        case .uploads, .downloads, .activity:
            scope = activeChatID.map { .currentDestination(chatID: $0) } ?? .allDestinations
        }

        let quickFilter: FileQuickFilter
        switch selectedSection {
        case .recent: quickFilter = .recent(days: 14)
        case .largeFiles: quickFilter = .largeFiles(minBytes: 50 * 1024 * 1024)
        case .duplicates: quickFilter = .duplicates
        default: quickFilter = .none
        }

        let query = FileSearchQuery(
            text: searchText,
            typeFilter: typeFilter,
            quickFilter: quickFilter,
            sort: sortOption,
            scope: scope
        )
        return (try? fileManagerService.search(query)) ?? []
    }

    public var visibleFolders: [VirtualFolder] {
        guard selectedSection == .allFiles else { return [] }
        let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return currentFolders
        }
        return currentFolders.filter { $0.name.localizedCaseInsensitiveContains(trimmed) }
    }

    public var selectedFiles: [DriveFile] {
        let visible = visibleFiles
        return visible.filter { selectedFileIDs.contains($0.id) }
    }

    public var inspectedFile: DriveFile? {
        if let firstSelected = selectedFiles.first {
            return firstSelected
        }
        return nil
    }

    public var totalStoredBytes: Int64 {
        files.reduce(Int64(0)) { $0 + $1.size }
    }

    public var formattedTotalStoredSize: String {
        ByteCountFormatter.string(fromByteCount: totalStoredBytes, countStyle: .file)
    }

    public var activeUploads: [UploadTaskRecord] {
        uploadTasks.filter { $0.status.isActive }
    }

    public var failedUploads: [UploadTaskRecord] {
        uploadTasks.filter { $0.status == .failed }
    }

    public var activeDownloads: [DownloadTaskRecord] {
        downloadTasks.filter { $0.status.isActive }
    }

    public var failedDownloads: [DownloadTaskRecord] {
        downloadTasks.filter { $0.status == .failed }
    }

    // MARK: - Folder Navigation & CRUD

    public func reloadFolders() {
        guard let chatID = storageDestination?.chatID else {
            currentFolders = []
            allFoldersInDestination = []
            breadcrumbs = []
            return
        }
        currentFolders = (try? fileManagerService.childFolders(chatID: chatID, parentID: currentFolderID)) ?? []
        allFoldersInDestination = (try? fileManagerService.allFolders(chatID: chatID)) ?? []
        breadcrumbs = (try? fileManagerService.breadcrumbs(for: currentFolderID, chatID: chatID)) ?? []
    }

    public func openFolder(_ folderID: UUID?) {
        currentFolderID = folderID
        selectedFileIDs.removeAll()
        reloadFolders()
    }

    public func createFolder(name: String) {
        guard let chatID = storageDestination?.chatID else { return }
        do {
            let created = try fileManagerService.createFolder(chatID: chatID, name: name, parentID: currentFolderID)
            reloadFolders()
            statusMessage = "Created folder \"\(created.name)\"."
        } catch {
            errorBanner = error.localizedDescription
        }
    }

    public func renameFolder(_ folder: VirtualFolder, newName: String) {
        do {
            try fileManagerService.renameFolder(id: folder.id, newName: newName)
            reloadFolders()
            statusMessage = "Renamed folder to \"\(newName)\"."
        } catch {
            errorBanner = error.localizedDescription
        }
    }

    public func deleteFolder(_ folder: VirtualFolder) {
        do {
            if currentFolderID == folder.id {
                currentFolderID = folder.parentID
            }
            try fileManagerService.deleteFolder(id: folder.id)
            reloadFolders()
            storageIndex.loadCachedState()
            statusMessage = "Deleted folder \"\(folder.name)\". Contained files moved up."
        } catch {
            errorBanner = error.localizedDescription
        }
    }

    public func folderPathDescription(for file: DriveFile) -> String {
        guard let folderID = file.folderID else {
            return storageDestination?.title ?? "Root"
        }
        let chain = (try? fileManagerService.breadcrumbs(for: folderID, chatID: file.chatID)) ?? []
        if chain.isEmpty { return "Root" }
        return chain.map(\.name).joined(separator: " / ")
    }

    // MARK: - File Organization & Remote Deletion

    public func renameFileLocally(_ file: DriveFile, newDisplayName: String) {
        do {
            try fileManagerService.renameFileLocally(
                chatID: file.chatID,
                messageID: file.telegramMessageID,
                displayName: newDisplayName
            )
            statusMessage = "Updated local display name to \"\(newDisplayName)\"."
        } catch {
            errorBanner = error.localizedDescription
        }
    }

    public func moveFiles(_ filesToMove: [DriveFile], toFolderID: UUID?) {
        guard !filesToMove.isEmpty else { return }
        let grouped = Dictionary(grouping: filesToMove, by: \.chatID)
        do {
            for (chatID, group) in grouped {
                try fileManagerService.moveFiles(
                    chatID: chatID,
                    messageIDs: group.map(\.telegramMessageID),
                    toFolderID: toFolderID
                )
            }
            selectedFileIDs.removeAll()
            reloadFolders()
            statusMessage = "Moved \(filesToMove.count) file(s)."
        } catch {
            errorBanner = error.localizedDescription
        }
    }

    public func deleteRemoteFiles(_ filesToDelete: [DriveFile], confirmed: Bool) async {
        guard !filesToDelete.isEmpty else { return }
        let grouped = Dictionary(grouping: filesToDelete, by: \.chatID)
        do {
            for (chatID, group) in grouped {
                try await fileManagerService.deleteRemoteFiles(
                    chatID: chatID,
                    messageIDs: group.map(\.telegramMessageID),
                    confirmed: confirmed
                )
            }
            selectedFileIDs.removeAll()
            refreshOperationHistory()
            statusMessage = "Deleted \(filesToDelete.count) file(s) from Telegram."
        } catch {
            errorBanner = error.localizedDescription
        }
    }

    // MARK: - Quick Look Preview

    public func previewFile(_ file: DriveFile) {
        errorBanner = nil
        Task {
            do {
                statusMessage = "Preparing Quick Look preview for \(file.effectiveName)…"
                let url = try await previewCache.preparePreviewURL(for: file)
                QuickLookPresenter.shared.present(urls: [url])
                statusMessage = "Previewing \(file.effectiveName)."
            } catch {
                errorBanner = error.localizedDescription
                statusMessage = error.localizedDescription
            }
        }
    }

    public func previewSelectedFiles() {
        guard let first = selectedFiles.first else { return }
        previewFile(first)
    }

    // MARK: - Multi-Channel Storage

    public func switchDestination(_ dest: StorageDestination) {
        do {
            try fileManagerService.switchDestination(dest)
            currentFolderID = nil
            selectedFileIDs.removeAll()
            reloadFolders()
            statusMessage = "Switched to \(dest.title)."
            Task { await refreshFiles(fullReconcile: false) }
        } catch {
            errorBanner = error.localizedDescription
        }
    }

    public func addDestination(_ dest: StorageDestination) {
        do {
            try fileManagerService.addDestination(dest, makeActive: true)
            currentFolderID = nil
            selectedFileIDs.removeAll()
            reloadFolders()
            statusMessage = "Added storage channel \"\(dest.title)\"."
            Task { await refreshFiles(fullReconcile: false) }
        } catch {
            errorBanner = error.localizedDescription
        }
    }

    @discardableResult
    public func createPrivateChannel(title: String, description: String) async throws -> StorageDestination {
        let created = try await fileManagerService.createPrivateChannel(title: title, description: description)
        currentFolderID = nil
        selectedFileIDs.removeAll()
        reloadFolders()
        statusMessage = "Created private storage channel \"\(created.title)\"."
        return created
    }

    public func removeDestination(_ dest: StorageDestination) {
        do {
            try fileManagerService.removeDestination(chatID: dest.chatID)
            currentFolderID = nil
            selectedFileIDs.removeAll()
            reloadFolders()
            statusMessage = "Removed \"\(dest.title)\" from TeleDrive (remote Telegram messages were not deleted)."
        } catch {
            errorBanner = error.localizedDescription
        }
    }

    // MARK: - Lifecycle & Auth Actions

    public func bootstrap() async {
        await telegram.restoreSessionIfConfigured()
    }

    public func connect() {
        isShowingLogin = true
    }

    public func logOut() async {
        do {
            try await telegram.logOut()
            clearLocalStorageState()
            statusMessage = "Signed out of Telegram."
        } catch {
            errorBanner = "Sign out failed: \(error.localizedDescription)"
        }
    }

    public func resetAccount(clearAPICredentials: Bool) async {
        do {
            try await telegram.resetAccount(clearAPICredentials: clearAPICredentials)
            clearLocalStorageState()
            statusMessage = clearAPICredentials
                ? "Account reset and API credentials removed from Keychain."
                : "Local Telegram session reset."
        } catch {
            errorBanner = "Account reset failed: \(error.localizedDescription)"
        }
    }

    public func shutdown() {
        telegram.shutdown()
    }

    private func clearLocalStorageState() {
        uploadEngine.resetLocalQueue()
        downloadEngine.resetLocalQueue()
        storageIndex.resetLocalIndex()
        previewCache.clearCache()
        try? database.clearAllUserData()
        files = []
        currentFolders = []
        allFoldersInDestination = []
        breadcrumbs = []
        currentFolderID = nil
        selectedFileIDs.removeAll()
        uploadTasks = []
        downloadTasks = []
        operationHistory = []
        storageDestination = nil
        destinations = []
        lastSyncedAt = nil
    }

    // MARK: - Upload Actions (NSOpenPanel + Drag-and-Drop)

    public func presentUploadPanel() {
        guard isConnected else {
            connect()
            return
        }
        let panel = NSOpenPanel()
        panel.title = "Choose Files to Upload to TeleDrive"
        panel.prompt = "Upload"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.resolvesAliases = true

        if panel.runModal() == .OK, !panel.urls.isEmpty {
            enqueueUploads(panel.urls)
        }
    }

    public func enqueueUploads(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        guard isConnected else {
            errorBanner = TeleDriveError.notConnected.localizedDescription
            return
        }
        errorBanner = nil

        Task {
            do {
                let dest = try await storageIndex.ensureDefaultDestination()
                let created = try uploadEngine.enqueue(urls: urls, chatID: dest.chatID)
                statusMessage = "Queued \(created.count) file(s) for upload to \(dest.title)."
            } catch {
                errorBanner = error.localizedDescription
                statusMessage = error.localizedDescription
            }
        }
    }

    public func cancelUpload(_ task: UploadTaskRecord) {
        Task { await uploadEngine.cancelUpload(id: task.id) }
    }

    public func retryUpload(_ task: UploadTaskRecord) {
        do {
            try uploadEngine.retryUpload(id: task.id)
            errorBanner = nil
        } catch {
            errorBanner = error.localizedDescription
        }
    }

    public func dismissUpload(_ task: UploadTaskRecord) {
        uploadEngine.dismissUpload(id: task.id)
    }

    // MARK: - Download Actions (NSSavePanel + Native Downloads)

    public func downloadToDownloadsFolder(_ file: DriveFile) {
        guard isConnected else {
            errorBanner = TeleDriveError.notConnected.localizedDescription
            return
        }
        let downloadsDir = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
        let destination = FileMetadataExtractor.uniqueDestinationURL(in: downloadsDir, preferredFileName: file.effectiveName)
        startDownload(file: file, destinationURL: destination)
    }

    public func presentSaveAsPanel(for file: DriveFile) {
        guard isConnected else {
            errorBanner = TeleDriveError.notConnected.localizedDescription
            return
        }
        let panel = NSSavePanel()
        panel.title = "Save \(file.effectiveName)"
        panel.nameFieldStringValue = file.effectiveName
        panel.canCreateDirectories = true

        if panel.runModal() == .OK, let url = panel.url {
            startDownload(file: file, destinationURL: url)
        }
    }

    private func startDownload(file: DriveFile, destinationURL: URL) {
        errorBanner = nil
        Task {
            do {
                _ = try await downloadEngine.enqueueDownload(file: file, destinationURL: destinationURL)
                statusMessage = "Downloading \(file.effectiveName)…"
            } catch {
                errorBanner = error.localizedDescription
                statusMessage = "Download failed: \(error.localizedDescription)"
            }
        }
    }

    public func cancelDownload(_ task: DownloadTaskRecord) {
        Task { await downloadEngine.cancelDownload(id: task.id) }
    }

    public func retryDownload(_ task: DownloadTaskRecord) {
        Task {
            do {
                try await downloadEngine.retryDownload(id: task.id)
                errorBanner = nil
            } catch {
                errorBanner = error.localizedDescription
            }
        }
    }

    public func dismissDownload(_ task: DownloadTaskRecord) {
        downloadEngine.dismissDownload(id: task.id)
    }

    public func revealInFinder(_ path: String) {
        let url = URL(fileURLWithPath: path)
        if FileManager.default.fileExists(atPath: url.path) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else {
            errorBanner = "File no longer exists at \(url.lastPathComponent)."
        }
    }

    // MARK: - Sync & History

    public func refreshFiles(fullReconcile: Bool = false) async {
        guard isConnected else { return }
        errorBanner = nil
        do {
            let synced = try await storageIndex.sync(fullReconcile: fullReconcile)
            reloadFolders()
            statusMessage = "\(synced.count) files synced from \(storageDestination?.title ?? "Telegram")."
            refreshOperationHistory()
        } catch {
            errorBanner = error.localizedDescription
            statusMessage = error.localizedDescription
        }
    }

    public func refreshOperationHistory() {
        operationHistory = (try? database.fetchOperationHistory(limit: 100)) ?? []
    }
}
