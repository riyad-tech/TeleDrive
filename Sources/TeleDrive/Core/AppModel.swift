import AppKit
import Combine
import SwiftUI
import TeleDriveCore
import UniformTypeIdentifiers

@MainActor
public final class AppModel: ObservableObject {
    @Published public var selectedSection: DriveSection = .allFiles
    @Published public var searchText = ""
    @Published public private(set) var files: [DriveFile] = []
    @Published public private(set) var uploadTasks: [UploadTaskRecord] = []
    @Published public private(set) var downloadTasks: [DownloadTaskRecord] = []
    @Published public private(set) var operationHistory: [OperationHistoryEntry] = []
    @Published public private(set) var storageDestination: StorageDestination?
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
                // Fallback to in-memory SQLite only if App Support is unavailable.
                resolvedDB = try! StorageDatabase(path: ":memory:")
            }
        }

        self.telegram = resolvedTelegram
        self.database = resolvedDB
        self.storageIndex = TelegramStorageIndex(transport: resolvedTelegram, database: resolvedDB)
        self.uploadEngine = UploadEngine(transport: resolvedTelegram, database: resolvedDB)
        self.downloadEngine = DownloadEngine(transport: resolvedTelegram, database: resolvedDB)
        self.themeChoice = UserDefaults.standard.string(forKey: "teleDrive.theme") ?? "System"
        self.authState = resolvedTelegram.authState
        self.connectionState = resolvedTelegram.connectionState

        bindServices()
        applyAuthState(resolvedTelegram.authState)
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

    // MARK: - Computed Views & Metrics

    public var visibleFiles: [DriveFile] {
        let filtered = searchText.isEmpty
            ? files
            : files.filter { $0.name.localizedCaseInsensitiveContains(searchText) }
        switch selectedSection {
        case .allFiles:
            return filtered
        case .recent:
            return Array(filtered.sorted(by: { $0.modifiedAt > $1.modifiedAt }).prefix(30))
        case .uploads, .downloads, .activity:
            return filtered
        }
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
        try? database.clearAllUserData()
        files = []
        uploadTasks = []
        downloadTasks = []
        operationHistory = []
        storageDestination = nil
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
        let destination = FileMetadataExtractor.uniqueDestinationURL(in: downloadsDir, preferredFileName: file.name)
        startDownload(file: file, destinationURL: destination)
    }

    public func presentSaveAsPanel(for file: DriveFile) {
        guard isConnected else {
            errorBanner = TeleDriveError.notConnected.localizedDescription
            return
        }
        let panel = NSSavePanel()
        panel.title = "Save \(file.name)"
        panel.nameFieldStringValue = file.name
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
                statusMessage = "Downloading \(file.name)…"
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
