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
    @Published public var selectedSection: DriveSection = .dashboard {
        didSet { refreshVisibleFiles() }
    }
    @Published public var searchText = "" {
        didSet { refreshVisibleFiles() }
    }
    @Published public var searchScopeMode: SearchScopeMode = .currentFolder {
        didSet { refreshVisibleFiles() }
    }
    @Published public var sortOption: FileSortOption = .dateNewest {
        didSet {
            preferences.sortOptionRaw = sortOption.rawValue
            refreshVisibleFiles()
        }
    }
    @Published public var typeFilter: FileTypeCategory? {
        didSet { refreshVisibleFiles() }
    }
    @Published public var viewMode: BrowserViewMode = .list {
        didSet { preferences.viewModeRaw = viewMode.rawValue }
    }
    @Published public var isShowingInspector = false
    @Published public var isShowingDestinationSheet = false
    @Published public var isShowingUpdateSheet = false
    @Published public var previewingFile: DriveFile?
    @Published public private(set) var updateState: UpdateCheckState = .idle
    @Published public var focusSearchToken = UUID()
    @Published public var requestNewFolderToken = UUID()

    @Published public var currentFolderID: UUID? {
        didSet { refreshVisibleFiles() }
    }
    @Published public var selectedFileIDs: Set<DriveFile.ID> = []
    @Published public private(set) var currentFolders: [VirtualFolder] = []
    @Published public private(set) var allFoldersInDestination: [VirtualFolder] = []
    @Published public private(set) var breadcrumbs: [VirtualFolder] = []

    @Published public private(set) var files: [DriveFile] = []
    @Published public private(set) var visibleFiles: [DriveFile] = []
    @Published public private(set) var uploadTasks: [UploadTaskRecord] = []
    @Published public private(set) var downloadTasks: [DownloadTaskRecord] = []
    @Published public private(set) var operationHistory: [OperationHistoryEntry] = []
    @Published public private(set) var storageDestination: StorageDestination?
    @Published public private(set) var destinations: [StorageDestination] = []
    @Published public private(set) var isSyncing = false
    @Published public private(set) var lastSyncedAt: Date?

    @Published public private(set) var favoriteFileKeys: Set<String> = []
    @Published public private(set) var pinnedFolderIDs: Set<UUID> = []
    @Published public private(set) var recentlyOpenedKeys: [String] = []

    @Published public private(set) var startupState: StartupState = .initializing
    @Published public private(set) var authState: TelegramAuthState = .unconfigured
    @Published public private(set) var connectionState: TelegramConnectionState = .disconnected
    @Published public private(set) var isConnected = false
    @Published public private(set) var currentUser: TelegramUserProfile?
    @Published public private(set) var accountName = "Not connected"
    @Published public var statusMessage = "Connect your Telegram account to get started."
    @Published public var errorBanner: String?
    @Published public var isShowingLogin = false

    @Published public var themeChoice: String = "System" {
        didSet {
            if let parsed = AppTheme(rawValue: themeChoice) {
                preferences.theme = parsed
            }
        }
    }
    @Published public var notificationsEnabled: Bool = true {
        didSet { preferences.notificationsEnabled = notificationsEnabled }
    }
    @Published public var showMenuBarExtra: Bool = true {
        didSet { preferences.showMenuBarExtra = showMenuBarExtra }
    }
    @Published public var trackRecentlyOpened: Bool = true {
        didSet {
            preferences.trackRecentlyOpened = trackRecentlyOpened
            if !trackRecentlyOpened {
                recentlyOpenedKeys = []
            }
        }
    }

    public let telegram: any TelegramServicing
    public let database: StorageDatabase
    public let storageIndex: TelegramStorageIndex
    public let uploadEngine: UploadEngine
    public let folderUploadCoordinator: FolderUploadCoordinator
    public let downloadEngine: DownloadEngine
    public let fileManagerService: FileManagerService
    public let previewCache: PreviewCacheManager
    public let preferences: AppPreferencesStore
    public let transferMetrics: TransferMetricsTracker
    public let notificationService: any UserNotificationDelivering
    public let backgroundSyncScheduler: BackgroundSyncScheduler
    public let backupManager: DatabaseBackupManager
    public let maintenanceService: StorageMaintenanceService
    public let updateService: UpdateService

    @Published public private(set) var lastHealthReport: DatabaseHealthReport?
    @Published public private(set) var diskUsageReport: DiskUsageReport?

    private var cancellables = Set<AnyCancellable>()
    private var hasBootstrapped = false
    private var didAutoSyncForSession = false
    private var previousUploadStatuses: [UUID: TransferStatus] = [:]
    private var previousDownloadStatuses: [UUID: TransferStatus] = [:]
    private var previousConnectionState: TelegramConnectionState = .disconnected

    public init(
        telegram: (any TelegramServicing & TelegramStorageTransport)? = nil,
        database: StorageDatabase? = nil,
        preferences: AppPreferencesStore = AppPreferencesStore(),
        notificationService: (any UserNotificationDelivering)? = nil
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
        self.preferences = preferences
        self.transferMetrics = TransferMetricsTracker()
        self.notificationService = notificationService ?? MacNotificationService(preferences: preferences)
        self.storageIndex = TelegramStorageIndex(transport: resolvedTelegram, database: resolvedDB)
        self.uploadEngine = UploadEngine(transport: resolvedTelegram, database: resolvedDB)
        self.folderUploadCoordinator = FolderUploadCoordinator(database: resolvedDB, uploadEngine: self.uploadEngine)
        self.downloadEngine = DownloadEngine(transport: resolvedTelegram, database: resolvedDB)
        self.fileManagerService = FileManagerService(
            transport: resolvedTelegram,
            database: resolvedDB,
            storageIndex: self.storageIndex
        )
        self.previewCache = PreviewCacheManager(transport: resolvedTelegram)
        self.backgroundSyncScheduler = BackgroundSyncScheduler(
            transport: resolvedTelegram,
            storageIndex: self.storageIndex
        )
        self.backupManager = DatabaseBackupManager()
        self.maintenanceService = StorageMaintenanceService(database: resolvedDB)
        self.updateService = UpdateService(currentVersion: SemanticVersion(major: 1, minor: 0, patch: 0))

        // Hydrate persisted preferences.
        self.themeChoice = preferences.theme.rawValue
        self.viewMode = BrowserViewMode(rawValue: preferences.viewModeRaw) ?? .list
        self.sortOption = FileSortOption(rawValue: preferences.sortOptionRaw) ?? .dateNewest
        self.notificationsEnabled = preferences.notificationsEnabled
        self.showMenuBarExtra = preferences.showMenuBarExtra
        self.trackRecentlyOpened = preferences.trackRecentlyOpened
        self.favoriteFileKeys = preferences.favoriteFileKeys
        self.pinnedFolderIDs = preferences.pinnedFolderIDs
        self.recentlyOpenedKeys = preferences.recentlyOpenedFileKeys

        self.authState = resolvedTelegram.authState
        self.connectionState = resolvedTelegram.connectionState
        self.previousConnectionState = resolvedTelegram.connectionState

        bindServices()
        applyAuthState(resolvedTelegram.authState)
        reloadFolders()
        refreshVisibleFiles()
        refreshOperationHistory()
        // Keep init() fast and non-blocking: database health checks, recursive disk usage scans,
        // and Telegram session restoration run asynchronously in `bootstrap()`.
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
                self?.handleConnectionStateChange(state)
            }
            .store(in: &cancellables)

        storageIndex.$files
            .receive(on: DispatchQueue.main)
            .sink { [weak self] updated in
                self?.files = updated
                self?.refreshVisibleFiles()
            }
            .store(in: &cancellables)

        storageIndex.$destination
            .receive(on: DispatchQueue.main)
            .sink { [weak self] dest in
                self?.storageDestination = dest
                self?.reloadFolders()
                self?.refreshVisibleFiles()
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
                self?.handleUploadTasksUpdate(tasks)
            }
            .store(in: &cancellables)

        downloadEngine.$tasks
            .receive(on: DispatchQueue.main)
            .sink { [weak self] tasks in
                self?.handleDownloadTasksUpdate(tasks)
            }
            .store(in: &cancellables)

        updateService.$state
            .receive(on: DispatchQueue.main)
            .sink { [weak self] state in
                self?.updateState = state
            }
            .store(in: &cancellables)
    }

    private func handleConnectionStateChange(_ state: TelegramConnectionState) {
        let prev = previousConnectionState
        previousConnectionState = state
        connectionState = state

        if isConnected {
            if prev == .ready && (state == .waitingForNetwork || state == .disconnected) {
                Task { await notificationService.deliver(.connectionLost) }
            } else if (prev == .waitingForNetwork || prev == .disconnected) && state == .ready {
                Task { await notificationService.deliver(.connectionRestored) }
            }
        }
    }

    private func handleUploadTasksUpdate(_ tasks: [UploadTaskRecord]) {
        for task in tasks {
            if task.status == .inProgress {
                transferMetrics.recordSample(taskID: task.id, transferredBytes: task.bytesUploaded)
            } else if task.status.isTerminal {
                transferMetrics.clear(taskID: task.id)
            }

            let prev = previousUploadStatuses[task.id]
            if prev != task.status {
                if task.status == .completed && prev == .inProgress {
                    Task { await notificationService.deliver(.uploadCompleted(fileName: task.fileName)) }
                } else if task.status == .failed && prev == .inProgress {
                    Task { await notificationService.deliver(.uploadFailed(fileName: task.fileName, reason: task.lastError ?? "Unknown error")) }
                }
            }
            previousUploadStatuses[task.id] = task.status
        }
        uploadTasks = tasks
        refreshOperationHistory()
    }

    private func handleDownloadTasksUpdate(_ tasks: [DownloadTaskRecord]) {
        for task in tasks {
            if task.status == .inProgress {
                transferMetrics.recordSample(taskID: task.id, transferredBytes: task.bytesDownloaded)
            } else if task.status.isTerminal {
                transferMetrics.clear(taskID: task.id)
            }

            let prev = previousDownloadStatuses[task.id]
            if prev != task.status {
                if task.status == .completed && prev == .inProgress {
                    Task { await notificationService.deliver(.downloadCompleted(fileName: task.fileName)) }
                } else if task.status == .failed && prev == .inProgress {
                    Task { await notificationService.deliver(.downloadFailed(fileName: task.fileName, reason: task.lastError ?? "Unknown error")) }
                }
            }
            previousDownloadStatuses[task.id] = task.status
        }
        downloadTasks = tasks
        refreshOperationHistory()
    }

    public func formattedSpeed(for taskID: UUID) -> String? {
        transferMetrics.formattedSpeed(for: taskID)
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
                backgroundSyncScheduler.start()
                Task {
                    _ = await notificationService.requestPermissionIfNeeded()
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

    // MARK: - Memoized Query Execution

    public func refreshVisibleFiles() {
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
        case .recent, .favorites, .largeFiles, .duplicates:
            if let activeChatID, searchScopeMode != .allDestinations {
                scope = .currentDestination(chatID: activeChatID)
            } else {
                scope = .allDestinations
            }
        case .dashboard, .transfers, .activity:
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
        var results = (try? fileManagerService.search(query)) ?? []
        if selectedSection == .favorites {
            results = results.filter { favoriteFileKeys.contains(AppPreferencesStore.fileKey(for: $0)) }
        }
        visibleFiles = results
    }

    // MARK: - Dashboard, Quick Access & Computed Views

    public var dashboardSummary: DashboardSummary {
        DashboardSummary.build(
            files: files,
            destinations: destinations,
            uploads: uploadTasks,
            downloads: downloadTasks,
            activity: operationHistory
        )
    }

    public var visibleFolders: [VirtualFolder] {
        guard selectedSection == .allFiles else { return [] }
        let trimmed = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return currentFolders
        }
        return currentFolders.filter { $0.name.localizedCaseInsensitiveContains(trimmed) }
    }

    public var pinnedFolders: [VirtualFolder] {
        allFoldersInDestination.filter { pinnedFolderIDs.contains($0.id) }
    }

    public var recentlyOpenedFiles: [DriveFile] {
        let byKey = Dictionary(uniqueKeysWithValues: files.map { (AppPreferencesStore.fileKey(for: $0), $0) })
        return recentlyOpenedKeys.compactMap { byKey[$0] }
    }

    public var recentFilesForMenuBar: [DriveFile] {
        Array(files.sorted(by: { $0.modifiedAt > $1.modifiedAt }).prefix(5))
    }

    public var selectedFiles: [DriveFile] {
        visibleFiles.filter { selectedFileIDs.contains($0.id) }
    }

    public var inspectedFile: DriveFile? {
        selectedFiles.first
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

    // MARK: - Quick Access Actions

    public func toggleFavorite(_ file: DriveFile) {
        let isFav = preferences.toggleFavorite(for: file)
        favoriteFileKeys = preferences.favoriteFileKeys
        statusMessage = isFav ? "Added \"\(file.effectiveName)\" to Favorites." : "Removed \"\(file.effectiveName)\" from Favorites."
        if selectedSection == .favorites {
            refreshVisibleFiles()
        }
    }

    public func isFavorite(_ file: DriveFile) -> Bool {
        favoriteFileKeys.contains(AppPreferencesStore.fileKey(for: file))
    }

    public func togglePinFolder(_ folder: VirtualFolder) {
        let pinned = preferences.togglePinnedFolder(folder.id)
        pinnedFolderIDs = preferences.pinnedFolderIDs
        statusMessage = pinned ? "Pinned folder \"\(folder.name)\"." : "Unpinned folder \"\(folder.name)\"."
    }

    public func isPinnedFolder(_ folder: VirtualFolder) -> Bool {
        pinnedFolderIDs.contains(folder.id)
    }

    public func triggerSearchFocus() {
        if selectedSection == .dashboard || selectedSection == .transfers || selectedSection == .activity {
            selectedSection = .allFiles
        }
        focusSearchToken = UUID()
    }

    public func triggerNewFolder() {
        guard isConnected else { return }
        if selectedSection != .allFiles {
            selectedSection = .allFiles
        }
        requestNewFolderToken = UUID()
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
            if pinnedFolderIDs.contains(folder.id) {
                _ = preferences.togglePinnedFolder(folder.id)
                pinnedFolderIDs = preferences.pinnedFolderIDs
            }
            try fileManagerService.deleteFolder(id: folder.id)
            reloadFolders()
            storageIndex.loadCachedState()
            refreshVisibleFiles()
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
            refreshVisibleFiles()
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
            refreshVisibleFiles()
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
            refreshVisibleFiles()
            refreshOperationHistory()
            statusMessage = "Deleted \(filesToDelete.count) file(s) from Telegram."
        } catch {
            errorBanner = error.localizedDescription
        }
    }

    // MARK: - Universal Preview & Quick Look

    public func recordFileOpened(_ file: DriveFile) {
        preferences.recordRecentlyOpened(file)
        recentlyOpenedKeys = preferences.recentlyOpenedFileKeys
    }

    public func previewFile(_ file: DriveFile, preferNativePanelIfCached: Bool = false) {
        errorBanner = nil
        recordFileOpened(file)

        if preferNativePanelIfCached, let cachedURL = previewCache.existingCachedURL(for: file) {
            QuickLookPresenter.shared.toggle(urls: [cachedURL])
            statusMessage = "Previewing \(file.effectiveName)."
            return
        }

        // Prevent duplicate preview sheets if the user double-clicks an already-previewing file.
        if previewingFile?.id == file.id {
            return
        }

        // Cancel any in-flight preview download when switching to a different file.
        if let current = previewingFile, current.id != file.id {
            previewCache.cancelActivePreview()
        }

        // Open Universal Preview Sheet (handles cached inline preview, live download progress,
        // large-file confirmation, and metadata fallback cleanly without blocking).
        previewingFile = file
    }

    public func previewSelectedFiles() {
        guard !selectedFiles.isEmpty else { return }
        let cachedURLs = selectedFiles.compactMap { previewCache.existingCachedURL(for: $0) }
        if cachedURLs.count == selectedFiles.count && !cachedURLs.isEmpty {
            QuickLookPresenter.shared.toggle(urls: cachedURLs)
            if let first = selectedFiles.first {
                recordFileOpened(first)
                statusMessage = "Previewing \(first.effectiveName)."
            }
        } else if let first = selectedFiles.first {
            previewFile(first, preferNativePanelIfCached: false)
        }
    }

    // MARK: - Multi-Channel Storage

    public func switchDestination(_ dest: StorageDestination) {
        do {
            try fileManagerService.switchDestination(dest)
            currentFolderID = nil
            selectedFileIDs.removeAll()
            reloadFolders()
            refreshVisibleFiles()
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
            refreshVisibleFiles()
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
        refreshVisibleFiles()
        statusMessage = "Created private storage channel \"\(created.title)\"."
        return created
    }

    public func removeDestination(_ dest: StorageDestination) {
        do {
            try fileManagerService.removeDestination(chatID: dest.chatID)
            currentFolderID = nil
            selectedFileIDs.removeAll()
            reloadFolders()
            refreshVisibleFiles()
            statusMessage = "Removed \"\(dest.title)\" from TeleDrive (remote Telegram messages were not deleted)."
        } catch {
            errorBanner = error.localizedDescription
        }
    }

    // MARK: - Lifecycle & Auth Actions

    /// Non-blocking staged startup pipeline. Safe to call repeatedly; prevents duplicate initialization.
    public func bootstrap(forceRetry: Bool = false) async {
        if hasBootstrapped && !forceRetry { return }
        hasBootstrapped = true

        startupState = .loadingDatabase
        let db = self.database
        let maintenance = self.maintenanceService
        let (health, usage) = await Task.detached(priority: .utility) { () -> (DatabaseHealthReport?, DiskUsageReport) in
            let healthReport = try? db.sqlite.checkHealth()
            let diskReport = maintenance.measureDiskUsage()
            return (healthReport, diskReport)
        }.value

        lastHealthReport = health
        diskUsageReport = usage

        var degradedReason: String?
        if let health, !health.isHealthy {
            degradedReason = "Local database integrity check reported issues. Run Maintenance in Settings."
            errorBanner = degradedReason
        }

        startupState = .restoringSession
        // Restore Telegram session asynchronously without blocking UI interaction.
        Task { @MainActor [weak self] in
            await self?.telegram.restoreSessionIfConfigured()
        }

        if let degradedReason {
            startupState = .degraded(degradedReason)
        } else {
            startupState = .ready
        }
    }

    public func connect() {
        isShowingLogin = true
    }

    public func retryTelegramSession() async {
        errorBanner = nil
        await telegram.restoreSessionIfConfigured()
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
        backgroundSyncScheduler.stop()
        _ = try? database.sqlite.checkpointWAL(truncate: true)
        telegram.shutdown()
        StructuredLogger.shared.log(.info, category: .recovery, "TeleDrive completed graceful shutdown")
    }

    public func handleSystemSleep() {
        backgroundSyncScheduler.handleSystemSleep()
    }

    public func handleSystemWake() {
        backgroundSyncScheduler.handleSystemWake()
    }

    public func clearLocalCachesAndHistory() {
        previewCache.clearCache()
        preferences.recentlyOpenedFileKeys = []
        recentlyOpenedKeys = []
        let logDir = StructuredLogger.shared.currentLogDirectoryURL()
        if FileManager.default.fileExists(atPath: logDir.path) {
            try? FileManager.default.removeItem(at: logDir)
        }
        diskUsageReport = maintenanceService.measureDiskUsage()
        statusMessage = "Cleared preview cache, recently opened history, and diagnostic logs."
    }

    public func checkForUpdates() async {
        await updateService.checkForUpdates()
    }

    public func downloadAvailableUpdate(_ release: AppUpdateRelease) async {
        do {
            _ = try await updateService.downloadUpdate(release)
        } catch let error as UpdateError where error == .downloadCancelled {
            // Cancelled cleanly by user.
        } catch {
            errorBanner = error.localizedDescription
        }
    }

    public func cancelUpdateDownload() {
        updateService.cancelDownload()
    }

    public func runStorageMaintenance() {
        do {
            let report = try maintenanceService.runMaintenance()
            lastHealthReport = report.healthReport
            diskUsageReport = report.diskUsageAfter
            statusMessage = "Maintenance complete: DB \(report.healthReport.isHealthy ? "healthy" : "needs repair"), \(report.orphanedMetadataRepaired) orphan(s) repaired, \(report.orphanedStagingDirectoriesRemoved) temp folder(s) cleaned."
        } catch {
            errorBanner = "Maintenance failed: \(error.localizedDescription)"
        }
    }

    public func presentExportBackupPanel() {
        let panel = NSSavePanel()
        panel.title = "Export TeleDrive Database Backup"
        panel.nameFieldStringValue = "TeleDrive-Backup.sqlite"
        panel.canCreateDirectories = true

        if panel.runModal() == .OK, let url = panel.url {
            do {
                let info = try backupManager.createBackup(from: database, destinationURL: url)
                statusMessage = "Database backup saved to \(info.url.lastPathComponent) (schema v\(info.schemaVersion))."
            } catch {
                errorBanner = "Backup failed: \(error.localizedDescription)"
            }
        }
    }

    public func selectBackupURLForRestore() -> URL? {
        let panel = NSOpenPanel()
        panel.title = "Choose TeleDrive Database Backup to Restore"
        panel.prompt = "Select Backup"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        return panel.runModal() == .OK ? panel.url : nil
    }

    public func restoreDatabaseBackup(from backupURL: URL, confirmed: Bool) {
        guard database.sqlite.path != ":memory:" else {
            errorBanner = "Cannot restore over an in-memory database."
            return
        }
        do {
            let liveURL = URL(fileURLWithPath: database.sqlite.path)
            _ = try backupManager.restoreBackup(from: backupURL, to: liveURL, confirmed: confirmed)
            storageIndex.loadCachedState()
            reloadFolders()
            refreshVisibleFiles()
            refreshOperationHistory()
            lastHealthReport = try? database.sqlite.checkHealth()
            diskUsageReport = maintenanceService.measureDiskUsage()
            statusMessage = "Restored database from \(backupURL.lastPathComponent). Restart TeleDrive for full reload."
        } catch {
            errorBanner = "Restore failed: \(error.localizedDescription)"
        }
    }

    private func clearLocalStorageState() {
        backgroundSyncScheduler.stop()
        uploadEngine.resetLocalQueue()
        downloadEngine.resetLocalQueue()
        storageIndex.resetLocalIndex()
        previewCache.clearCache()
        transferMetrics.clearAll()
        preferences.clearQuickAccessData()
        try? database.clearAllUserData()

        files = []
        visibleFiles = []
        currentFolders = []
        allFoldersInDestination = []
        breadcrumbs = []
        currentFolderID = nil
        selectedFileIDs.removeAll()
        favoriteFileKeys = []
        pinnedFolderIDs = []
        recentlyOpenedKeys = []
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

    public var folderUploadBatches: [FolderUploadBatchSummary] {
        uploadEngine.folderUploadBatches
    }

    public func presentUploadFolderPanel() {
        guard isConnected else {
            connect()
            return
        }
        let panel = NSOpenPanel()
        panel.title = "Choose Folder to Upload to TeleDrive"
        panel.prompt = "Upload Folder"
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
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
        let targetFolderID = currentFolderID

        Task {
            do {
                let dest = try await storageIndex.ensureDefaultDestination()
                var regularFiles: [URL] = []
                var directories: [URL] = []

                for url in urls {
                    var isDir: ObjCBool = false
                    if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
                        directories.append(url)
                    } else {
                        regularFiles.append(url)
                    }
                }

                var totalQueuedFiles = 0
                var totalCreatedFolders = 0
                var totalSkipped = 0

                if !regularFiles.isEmpty {
                    let created = try uploadEngine.enqueue(
                        urls: regularFiles,
                        chatID: dest.chatID,
                        targetFolderID: targetFolderID
                    )
                    totalQueuedFiles += created.count
                }

                for dirURL in directories {
                    let result = try folderUploadCoordinator.enqueueFolder(
                        at: dirURL,
                        chatID: dest.chatID,
                        parentFolderID: targetFolderID
                    )
                    totalQueuedFiles += result.enqueuedFilesCount
                    totalCreatedFolders += result.createdFoldersCount
                    totalSkipped += result.skippedInaccessibleCount
                }

                reloadFolders()
                refreshVisibleFiles()
                refreshOperationHistory()

                if !directories.isEmpty {
                    let skipNote = totalSkipped > 0 ? " (\(totalSkipped) skipped)" : ""
                    statusMessage = "Queued \(totalQueuedFiles) file(s) across \(totalCreatedFolders) virtual folder(s) for \(dest.title)\(skipNote)."
                } else {
                    statusMessage = "Queued \(totalQueuedFiles) file(s) for upload to \(dest.title)."
                }
            } catch {
                errorBanner = error.localizedDescription
                statusMessage = error.localizedDescription
            }
        }
    }

    public func cancelFolderUpload(batchID: UUID) {
        Task { await uploadEngine.cancelBatch(batchID: batchID) }
    }

    public func retryFailedInFolderUpload(batchID: UUID) {
        let count = uploadEngine.retryFailedInBatch(batchID: batchID)
        if count > 0 {
            errorBanner = nil
            statusMessage = "Retrying \(count) failed file(s) in folder upload."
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
            refreshVisibleFiles()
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
