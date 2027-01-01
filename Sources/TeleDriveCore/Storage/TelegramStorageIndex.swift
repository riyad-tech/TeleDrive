import Combine
import Foundation

/// Synchronizes and indexes Telegram storage messages into SQLite while treating Telegram as the source of truth.
@MainActor
public final class TelegramStorageIndex: ObservableObject {
    @Published public private(set) var destination: StorageDestination?
    @Published public private(set) var destinations: [StorageDestination] = []
    @Published public private(set) var files: [DriveFile] = []
    @Published public private(set) var isSyncing = false
    @Published public private(set) var lastSyncedAt: Date?
    @Published public private(set) var lastError: String?

    private let transport: any TelegramStorageTransport
    private let database: StorageDatabase
    private var cancellables = Set<AnyCancellable>()

    public init(transport: any TelegramStorageTransport, database: StorageDatabase) {
        self.transport = transport
        self.database = database
        loadCachedState()
        bindTransportEvents()
    }

    public func loadCachedState() {
        destinations = (try? database.fetchAllDestinations()) ?? []
        destination = (try? database.fetchDefaultDestination()) ?? destinations.first
        if let dest = destination {
            files = (try? database.fetchFiles(chatID: dest.chatID)) ?? []
            lastSyncedAt = (try? database.fetchSyncCheckpoint(chatID: dest.chatID))?.lastSyncedAt
        } else {
            files = (try? database.fetchFiles()) ?? []
        }
    }

    public func selectDestination(_ newDestination: StorageDestination) throws {
        try database.upsertDestination(
            StorageDestination(
                chatID: newDestination.chatID,
                title: newDestination.title,
                kind: newDestination.kind,
                isDefault: true
            )
        )
        loadCachedState()
    }

    public func addDestination(_ newDestination: StorageDestination, makeActive: Bool = false) throws {
        try database.upsertDestination(
            StorageDestination(
                chatID: newDestination.chatID,
                title: newDestination.title,
                kind: newDestination.kind,
                isDefault: makeActive
            )
        )
        loadCachedState()
    }

    /// Removes a destination from local TeleDrive metadata ONLY. Never deletes remote Telegram messages.
    public func removeDestination(chatID: Int64) throws {
        if let target = destinations.first(where: { $0.chatID == chatID }), target.kind == .savedMessages {
            throw TeleDriveError.cannotRemoveSavedMessages
        }
        try database.removeDestination(chatID: chatID)
        loadCachedState()
        if let first = destinations.first, destination == nil {
            try database.setDefaultDestination(chatID: first.chatID)
            loadCachedState()
        }
    }

    private func bindTransportEvents() {
        transport.storageEventPublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] event in
                self?.handleEvent(event)
            }
            .store(in: &cancellables)
    }

    private func handleEvent(_ event: TelegramStorageEvent) {
        switch event {
        case .newMessage(let message):
            guard let dest = destination, message.chatID == dest.chatID else { return }
            upsertSingleMessage(message)

        case .messageSendSucceeded(_, let message):
            guard let dest = destination, message.chatID == dest.chatID else { return }
            upsertSingleMessage(message)

        case .messagesDeleted(let chatID, let messageIDs, _):
            guard let dest = destination, chatID == dest.chatID else { return }
            try? database.deleteFiles(chatID: chatID, messageIDs: messageIDs)
            files = (try? database.fetchFiles(chatID: chatID)) ?? files
            try? database.recordOperation(
                OperationHistoryEntry(
                    kind: .delete,
                    title: "Removed \(messageIDs.count) deleted Telegram file(s)",
                    detail: "Reconciled remote deletion from chat \(chatID)",
                    succeeded: true
                )
            )

        default:
            break
        }
    }

    private func upsertSingleMessage(_ message: TelegramStorageMessage) {
        let driveFile = message.toDriveFile()
        do {
            try database.upsertFiles([driveFile])
            if var checkpoint = try database.fetchSyncCheckpoint(chatID: message.chatID) {
                if message.messageID > checkpoint.newestMessageID {
                    checkpoint.newestMessageID = message.messageID
                }
                if checkpoint.oldestMessageID == 0 || message.messageID < checkpoint.oldestMessageID {
                    checkpoint.oldestMessageID = message.messageID
                }
                checkpoint.lastSyncedAt = Date()
                try database.saveSyncCheckpoint(checkpoint)
                lastSyncedAt = checkpoint.lastSyncedAt
            }
            files = try database.fetchFiles(chatID: message.chatID)
        } catch {
            lastError = error.localizedDescription
        }
    }

    /// Resolves Saved Messages as the default destination if none is configured yet.
    @discardableResult
    public func ensureDefaultDestination() async throws -> StorageDestination {
        if let existing = destination {
            return existing
        }
        let resolved = try await transport.resolveSavedMessagesChat()
        try database.upsertDestination(resolved)
        loadCachedState()
        return resolved
    }

    /// Performs incremental sync if an initial sync has already completed, or resumes/starts paginated initial sync.
    @discardableResult
    public func sync(chatID explicitChatID: Int64? = nil, pageSize: Int = 50, fullReconcile: Bool = false) async throws -> [DriveFile] {
        guard transport.isReady else { throw TeleDriveError.notConnected }
        guard !isSyncing else { return files }

        isSyncing = true
        lastError = nil
        defer { isSyncing = false }

        do {
            let dest: StorageDestination
            if let explicitChatID, let found = destinations.first(where: { $0.chatID == explicitChatID }) {
                dest = found
            } else {
                dest = try await ensureDefaultDestination()
            }

            if fullReconcile {
                try await performFullReconcileSync(chatID: dest.chatID, pageSize: pageSize)
            } else if let checkpoint = try database.fetchSyncCheckpoint(chatID: dest.chatID),
                      checkpoint.hasReachedBeginning,
                      checkpoint.newestMessageID > 0 {
                try await performIncrementalSync(chatID: dest.chatID, checkpoint: checkpoint, pageSize: pageSize)
            } else {
                try await performPaginatedBackfillSync(chatID: dest.chatID, pageSize: pageSize)
            }

            _ = try? database.recoverOrphanedMetadata(chatID: dest.chatID)
            let updated = try database.fetchFiles(chatID: dest.chatID)
            if destination?.chatID == dest.chatID {
                files = updated
                lastSyncedAt = Date()
            }
            try? database.recordOperation(
                OperationHistoryEntry(
                    kind: .sync,
                    title: "Synced \(dest.title)",
                    detail: "\(updated.count) files indexed from Telegram",
                    succeeded: true
                )
            )
            return updated
        } catch {
            let mapped = TeleDriveError.from(error)
            lastError = mapped.localizedDescription
            try? database.recordOperation(
                OperationHistoryEntry(
                    kind: .sync,
                    title: "Sync failed",
                    detail: mapped.localizedDescription,
                    succeeded: false
                )
            )
            throw mapped
        }
    }

    /// Paginates backward from the last saved `oldestMessageID` (or 0) until Telegram returns no older messages.
    private func performPaginatedBackfillSync(chatID: Int64, pageSize: Int) async throws {
        var checkpoint = (try database.fetchSyncCheckpoint(chatID: chatID)) ?? SyncCheckpoint(chatID: chatID)
        var cursor: Int64 = checkpoint.oldestMessageID

        while true {
            let page = try await transport.getChatHistory(chatID: chatID, fromMessageID: cursor, limit: pageSize)
            if page.rawCount == 0 {
                checkpoint.hasReachedBeginning = true
                checkpoint.lastSyncedAt = Date()
                try database.saveSyncCheckpoint(checkpoint)
                break
            }

            let driveFiles = page.messages.map { $0.toDriveFile() }
            if !driveFiles.isEmpty {
                try database.upsertFiles(driveFiles)
            }

            if let maxID = page.messages.map(\.messageID).max(), maxID > checkpoint.newestMessageID {
                checkpoint.newestMessageID = maxID
            }

            guard let oldestRawID = page.oldestRawMessageID, oldestRawID != cursor else {
                checkpoint.hasReachedBeginning = true
                checkpoint.lastSyncedAt = Date()
                try database.saveSyncCheckpoint(checkpoint)
                break
            }

            checkpoint.oldestMessageID = oldestRawID
            checkpoint.lastSyncedAt = Date()
            try database.saveSyncCheckpoint(checkpoint)
            cursor = oldestRawID
        }
    }

    /// Fetches only messages newer than `checkpoint.newestMessageID`.
    private func performIncrementalSync(chatID: Int64, checkpoint initial: SyncCheckpoint, pageSize: Int) async throws {
        var checkpoint = initial
        var cursor: Int64 = 0
        var highestSeen = checkpoint.newestMessageID

        while true {
            let page = try await transport.getChatHistory(chatID: chatID, fromMessageID: cursor, limit: pageSize)
            if page.rawCount == 0 {
                break
            }

            let newerMessages = page.messages.filter { $0.messageID > checkpoint.newestMessageID }
            if !newerMessages.isEmpty {
                try database.upsertFiles(newerMessages.map { $0.toDriveFile() })
                if let maxID = newerMessages.map(\.messageID).max(), maxID > highestSeen {
                    highestSeen = maxID
                }
            }

            guard let oldestRawID = page.oldestRawMessageID, oldestRawID != cursor else {
                break
            }
            // Stop paging once we have crossed into already-indexed history.
            if oldestRawID <= checkpoint.newestMessageID {
                break
            }
            cursor = oldestRawID
        }

        checkpoint.newestMessageID = highestSeen
        checkpoint.lastSyncedAt = Date()
        try database.saveSyncCheckpoint(checkpoint)
    }

    /// Rebuilds the local index for `chatID` directly from Telegram history so remotely deleted messages are purged.
    private func performFullReconcileSync(chatID: Int64, pageSize: Int) async throws {
        var collected: [DriveFile] = []
        var cursor: Int64 = 0
        var newestID: Int64 = 0
        var oldestID: Int64 = 0

        while true {
            let page = try await transport.getChatHistory(chatID: chatID, fromMessageID: cursor, limit: pageSize)
            if page.rawCount == 0 { break }

            let mapped = page.messages.map { $0.toDriveFile() }
            collected.append(contentsOf: mapped)

            if let maxID = page.messages.map(\.messageID).max(), maxID > newestID {
                newestID = maxID
            }

            guard let oldestRawID = page.oldestRawMessageID, oldestRawID != cursor else { break }
            oldestID = oldestRawID
            cursor = oldestRawID
        }

        try database.replaceAllFiles(for: chatID, with: collected)
        let checkpoint = SyncCheckpoint(
            chatID: chatID,
            newestMessageID: newestID,
            oldestMessageID: oldestID,
            hasReachedBeginning: true,
            lastSyncedAt: Date()
        )
        try database.saveSyncCheckpoint(checkpoint)
    }

    public func detectDuplicates(name: String, size: Int64, remoteUniqueID: String? = nil) -> [DriveFile] {
        (try? database.findDuplicates(name: name, size: size, remoteUniqueID: remoteUniqueID)) ?? []
    }

    public func resetLocalIndex() {
        destination = nil
        destinations = []
        files = []
        lastSyncedAt = nil
        lastError = nil
    }
}
