import Foundation

/// High-level coordinator for virtual folders, file rename/move/delete, search/sort/filter, and multi-channel destinations.
@MainActor
public final class FileManagerService {
    private let transport: any TelegramStorageTransport
    private let database: StorageDatabase
    private let storageIndex: TelegramStorageIndex
    public let queryEngine: FileQueryEngine

    public init(
        transport: any TelegramStorageTransport,
        database: StorageDatabase,
        storageIndex: TelegramStorageIndex
    ) {
        self.transport = transport
        self.database = database
        self.storageIndex = storageIndex
        self.queryEngine = FileQueryEngine(database: database)
    }

    // MARK: - Folders

    @discardableResult
    public func createFolder(chatID: Int64, name: String, parentID: UUID? = nil) throws -> VirtualFolder {
        try database.createFolder(chatID: chatID, name: name, parentID: parentID)
    }

    public func renameFolder(id: UUID, newName: String) throws {
        try database.renameFolder(id: id, newName: newName)
    }

    public func deleteFolder(id: UUID) throws {
        try database.deleteFolder(id: id)
    }

    public func childFolders(chatID: Int64, parentID: UUID?) throws -> [VirtualFolder] {
        try database.fetchFolders(chatID: chatID, parentID: parentID, allInChat: false)
    }

    public func allFolders(chatID: Int64) throws -> [VirtualFolder] {
        try database.fetchFolders(chatID: chatID, allInChat: true)
    }

    public func breadcrumbs(for folderID: UUID?, chatID: Int64) throws -> [VirtualFolder] {
        try database.breadcrumbs(for: folderID, chatID: chatID)
    }

    // MARK: - File Organization & Remote Deletion

    /// Updates ONLY the local display name in SQLite; does not modify the remote Telegram document filename.
    public func renameFileLocally(chatID: Int64, messageID: Int64, displayName: String?) throws {
        try database.renameFileLocally(chatID: chatID, messageID: messageID, displayName: displayName)
        storageIndex.loadCachedState()
    }

    public func moveFiles(chatID: Int64, messageIDs: [Int64], toFolderID: UUID?) throws {
        try database.moveFiles(chatID: chatID, messageIDs: messageIDs, toFolderID: toFolderID)
        storageIndex.loadCachedState()
    }

    /// Permanently deletes files from Telegram and local SQLite. Requires explicit `confirmed == true`
    /// and verifies `chatID` is a registered TeleDrive storage destination.
    public func deleteRemoteFiles(chatID: Int64, messageIDs: [Int64], confirmed: Bool) async throws {
        guard confirmed else {
            throw TeleDriveError.deletionConfirmationRequired
        }
        guard !messageIDs.isEmpty else { return }

        let registeredDestinations = try database.fetchAllDestinations()
        guard registeredDestinations.contains(where: { $0.chatID == chatID }) else {
            throw TeleDriveError.unauthorizedDestination(chatID)
        }

        try await transport.deleteRemoteMessages(chatID: chatID, messageIDs: messageIDs)
        try database.deleteFiles(chatID: chatID, messageIDs: messageIDs)
        try? database.recordOperation(
            OperationHistoryEntry(
                kind: .delete,
                title: "Deleted \(messageIDs.count) file(s) from Telegram",
                detail: "Chat \(chatID), messages: \(messageIDs.map(String.init).joined(separator: ", "))",
                succeeded: true
            )
        )
        storageIndex.loadCachedState()
    }

    // MARK: - Search / Sort / Filter

    public func search(_ query: FileSearchQuery) throws -> [DriveFile] {
        try queryEngine.execute(query)
    }

    // MARK: - Multi-Channel Storage

    public func discoverPrivateChannels() async throws -> [StorageDestination] {
        try await transport.listPrivateChannels()
    }

    public func createPrivateChannel(title: String, description: String = "TeleDrive private cloud storage") async throws -> StorageDestination {
        let created = try await transport.createPrivateStorageChannel(title: title, description: description)
        try storageIndex.addDestination(created, makeActive: true)
        return created
    }

    public func addDestination(_ destination: StorageDestination, makeActive: Bool = true) throws {
        try storageIndex.addDestination(destination, makeActive: makeActive)
    }

    public func switchDestination(_ destination: StorageDestination) throws {
        try storageIndex.selectDestination(destination)
    }

    /// Removes a destination locally without touching any remote Telegram messages.
    public func removeDestination(chatID: Int64) throws {
        try storageIndex.removeDestination(chatID: chatID)
    }
}
