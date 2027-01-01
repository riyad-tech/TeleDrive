import Foundation

/// Persistent SQLite repository for TeleDrive metadata, transfer queues, sync checkpoints, and operation history.
/// Never stores Telegram API secrets or session credentials.
public final class StorageDatabase: Sendable {
    public let sqlite: SQLiteDatabase

    public static var defaultDatabaseURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return appSupport
            .appendingPathComponent("TeleDrive", isDirectory: true)
            .appendingPathComponent("teledrive.sqlite")
    }

    public init(path: String? = nil) throws {
        let dbPath = path ?? Self.defaultDatabaseURL.path
        self.sqlite = try SQLiteDatabase(path: dbPath)
        try sqlite.migrate(Self.migrations)
    }

    public static let migrations: [SQLiteMigration] = [
        SQLiteMigration(
            version: 1,
            name: "initial_storage_schema",
            statements: [
                """
                CREATE TABLE IF NOT EXISTS storage_destinations (
                    chat_id INTEGER PRIMARY KEY,
                    title TEXT NOT NULL,
                    kind TEXT NOT NULL,
                    is_default INTEGER NOT NULL DEFAULT 0,
                    updated_at REAL NOT NULL
                );
                """,
                """
                CREATE TABLE IF NOT EXISTS files (
                    chat_id INTEGER NOT NULL,
                    telegram_message_id INTEGER NOT NULL,
                    telegram_file_id INTEGER NOT NULL,
                    remote_file_id TEXT NOT NULL,
                    remote_unique_id TEXT NOT NULL,
                    name TEXT NOT NULL,
                    size INTEGER NOT NULL,
                    mime_type TEXT NOT NULL,
                    modified_at REAL NOT NULL,
                    local_path TEXT,
                    sha256 TEXT,
                    is_duplicate INTEGER NOT NULL DEFAULT 0,
                    PRIMARY KEY (chat_id, telegram_message_id)
                );
                """,
                "CREATE INDEX IF NOT EXISTS idx_files_remote_unique_id ON files(remote_unique_id);",
                "CREATE INDEX IF NOT EXISTS idx_files_name_size ON files(name, size);",
                "CREATE INDEX IF NOT EXISTS idx_files_modified_at ON files(modified_at DESC);",
                """
                CREATE TABLE IF NOT EXISTS upload_queue (
                    id TEXT PRIMARY KEY,
                    chat_id INTEGER NOT NULL,
                    source_path TEXT NOT NULL,
                    staged_path TEXT,
                    file_name TEXT NOT NULL,
                    file_size INTEGER NOT NULL,
                    mime_type TEXT NOT NULL,
                    sha256 TEXT,
                    status TEXT NOT NULL,
                    bytes_uploaded INTEGER NOT NULL DEFAULT 0,
                    telegram_temp_message_id INTEGER,
                    telegram_message_id INTEGER,
                    telegram_file_id INTEGER,
                    remote_unique_id TEXT,
                    attempt_count INTEGER NOT NULL DEFAULT 0,
                    last_error TEXT,
                    created_at REAL NOT NULL,
                    updated_at REAL NOT NULL
                );
                """,
                "CREATE INDEX IF NOT EXISTS idx_upload_queue_status ON upload_queue(status, created_at);",
                """
                CREATE TABLE IF NOT EXISTS download_queue (
                    id TEXT PRIMARY KEY,
                    chat_id INTEGER NOT NULL,
                    telegram_message_id INTEGER NOT NULL,
                    telegram_file_id INTEGER NOT NULL,
                    file_name TEXT NOT NULL,
                    file_size INTEGER NOT NULL,
                    destination_path TEXT NOT NULL,
                    status TEXT NOT NULL,
                    bytes_downloaded INTEGER NOT NULL DEFAULT 0,
                    expected_sha256 TEXT,
                    attempt_count INTEGER NOT NULL DEFAULT 0,
                    last_error TEXT,
                    created_at REAL NOT NULL,
                    updated_at REAL NOT NULL
                );
                """,
                "CREATE INDEX IF NOT EXISTS idx_download_queue_status ON download_queue(status, created_at);",
                """
                CREATE TABLE IF NOT EXISTS sync_checkpoints (
                    chat_id INTEGER PRIMARY KEY,
                    newest_message_id INTEGER NOT NULL DEFAULT 0,
                    oldest_message_id INTEGER NOT NULL DEFAULT 0,
                    has_reached_beginning INTEGER NOT NULL DEFAULT 0,
                    last_synced_at REAL NOT NULL
                );
                """,
                """
                CREATE TABLE IF NOT EXISTS operation_history (
                    id TEXT PRIMARY KEY,
                    kind TEXT NOT NULL,
                    title TEXT NOT NULL,
                    detail TEXT NOT NULL,
                    succeeded INTEGER NOT NULL,
                    timestamp REAL NOT NULL
                );
                """,
                "CREATE INDEX IF NOT EXISTS idx_operation_history_ts ON operation_history(timestamp DESC);"
            ]
        )
    ]

    public func schemaVersion() throws -> Int {
        try sqlite.currentSchemaVersion()
    }

    // MARK: - Storage Destinations

    public func upsertDestination(_ destination: StorageDestination) throws {
        try sqlite.inTransaction {
            if destination.isDefault {
                try sqlite.executeUnlocked("UPDATE storage_destinations SET is_default = 0;")
            }
            try sqlite.executeUnlocked(
                """
                INSERT INTO storage_destinations (chat_id, title, kind, is_default, updated_at)
                VALUES (?, ?, ?, ?, ?)
                ON CONFLICT(chat_id) DO UPDATE SET
                    title = excluded.title,
                    kind = excluded.kind,
                    is_default = excluded.is_default,
                    updated_at = excluded.updated_at;
                """,
                bindings: [
                    .integer(destination.chatID),
                    .text(destination.title),
                    .text(destination.kind.rawValue),
                    .integer(destination.isDefault ? 1 : 0),
                    .real(Date().timeIntervalSince1970)
                ]
            )
        }
    }

    public func fetchDefaultDestination() throws -> StorageDestination? {
        let rows = try sqlite.query(
            "SELECT * FROM storage_destinations ORDER BY is_default DESC, updated_at DESC LIMIT 1;"
        )
        return rows.first.flatMap(Self.decodeDestination)
    }

    public func fetchAllDestinations() throws -> [StorageDestination] {
        let rows = try sqlite.query("SELECT * FROM storage_destinations ORDER BY is_default DESC, title ASC;")
        return rows.compactMap(Self.decodeDestination)
    }

    // MARK: - Files

    public func upsertFiles(_ files: [DriveFile]) throws {
        guard !files.isEmpty else { return }
        try sqlite.inTransaction {
            for file in files {
                try sqlite.executeUnlocked(
                    """
                    INSERT INTO files (
                        chat_id, telegram_message_id, telegram_file_id, remote_file_id,
                        remote_unique_id, name, size, mime_type, modified_at,
                        local_path, sha256, is_duplicate
                    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    ON CONFLICT(chat_id, telegram_message_id) DO UPDATE SET
                        telegram_file_id = excluded.telegram_file_id,
                        remote_file_id = excluded.remote_file_id,
                        remote_unique_id = excluded.remote_unique_id,
                        name = excluded.name,
                        size = excluded.size,
                        mime_type = excluded.mime_type,
                        modified_at = excluded.modified_at,
                        local_path = COALESCE(excluded.local_path, files.local_path),
                        sha256 = COALESCE(excluded.sha256, files.sha256),
                        is_duplicate = excluded.is_duplicate;
                    """,
                    bindings: [
                        .integer(file.chatID),
                        .integer(file.telegramMessageID),
                        .integer(Int64(file.telegramFileID)),
                        .text(file.remoteFileID),
                        .text(file.remoteUniqueID),
                        .text(file.name),
                        .integer(file.size),
                        .text(file.mimeType),
                        .real(file.modifiedAt.timeIntervalSince1970),
                        file.localURL.map { .text($0.path) } ?? .null,
                        file.sha256.map { .text($0) } ?? .null,
                        .integer(file.isDuplicate ? 1 : 0)
                    ]
                )
            }
            try recomputeDuplicateFlagsUnlocked()
        }
    }

    public func deleteFiles(chatID: Int64, messageIDs: [Int64]) throws {
        guard !messageIDs.isEmpty else { return }
        try sqlite.inTransaction {
            for messageID in messageIDs {
                try sqlite.executeUnlocked(
                    "DELETE FROM files WHERE chat_id = ? AND telegram_message_id = ?;",
                    bindings: [.integer(chatID), .integer(messageID)]
                )
            }
            try recomputeDuplicateFlagsUnlocked()
        }
    }

    public func replaceAllFiles(for chatID: Int64, with files: [DriveFile]) throws {
        try sqlite.inTransaction {
            try sqlite.executeUnlocked("DELETE FROM files WHERE chat_id = ?;", bindings: [.integer(chatID)])
            for file in files {
                try sqlite.executeUnlocked(
                    """
                    INSERT INTO files (
                        chat_id, telegram_message_id, telegram_file_id, remote_file_id,
                        remote_unique_id, name, size, mime_type, modified_at,
                        local_path, sha256, is_duplicate
                    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
                    """,
                    bindings: [
                        .integer(file.chatID),
                        .integer(file.telegramMessageID),
                        .integer(Int64(file.telegramFileID)),
                        .text(file.remoteFileID),
                        .text(file.remoteUniqueID),
                        .text(file.name),
                        .integer(file.size),
                        .text(file.mimeType),
                        .real(file.modifiedAt.timeIntervalSince1970),
                        file.localURL.map { .text($0.path) } ?? .null,
                        file.sha256.map { .text($0) } ?? .null,
                        .integer(0)
                    ]
                )
            }
            try recomputeDuplicateFlagsUnlocked()
        }
    }

    public func fetchFiles(chatID: Int64? = nil) throws -> [DriveFile] {
        let rows: [SQLiteRow]
        if let chatID {
            rows = try sqlite.query(
                "SELECT * FROM files WHERE chat_id = ? ORDER BY modified_at DESC, telegram_message_id DESC;",
                bindings: [.integer(chatID)]
            )
        } else {
            rows = try sqlite.query("SELECT * FROM files ORDER BY modified_at DESC, telegram_message_id DESC;")
        }
        return rows.compactMap(Self.decodeFile)
    }

    public func findDuplicates(name: String, size: Int64, remoteUniqueID: String? = nil) throws -> [DriveFile] {
        let rows: [SQLiteRow]
        if let remoteUniqueID, !remoteUniqueID.isEmpty {
            rows = try sqlite.query(
                "SELECT * FROM files WHERE remote_unique_id = ? OR (name = ? AND size = ?);",
                bindings: [.text(remoteUniqueID), .text(name), .integer(size)]
            )
        } else {
            rows = try sqlite.query(
                "SELECT * FROM files WHERE name = ? AND size = ?;",
                bindings: [.text(name), .integer(size)]
            )
        }
        return rows.compactMap(Self.decodeFile)
    }

    private func recomputeDuplicateFlagsUnlocked() throws {
        try sqlite.executeUnlocked("UPDATE files SET is_duplicate = 0;")
        try sqlite.executeUnlocked("""
            UPDATE files SET is_duplicate = 1
            WHERE (remote_unique_id != '' AND remote_unique_id IN (
                SELECT remote_unique_id FROM files WHERE remote_unique_id != '' GROUP BY remote_unique_id HAVING COUNT(*) > 1
            ))
            OR (name, size) IN (
                SELECT name, size FROM files GROUP BY name, size HAVING COUNT(*) > 1
            );
            """)
    }

    // MARK: - Upload Queue

    public func upsertUploadTask(_ task: UploadTaskRecord) throws {
        try sqlite.execute(
            """
            INSERT INTO upload_queue (
                id, chat_id, source_path, staged_path, file_name, file_size, mime_type,
                sha256, status, bytes_uploaded, telegram_temp_message_id, telegram_message_id,
                telegram_file_id, remote_unique_id, attempt_count, last_error, created_at, updated_at
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET
                staged_path = excluded.staged_path,
                status = excluded.status,
                bytes_uploaded = excluded.bytes_uploaded,
                telegram_temp_message_id = excluded.telegram_temp_message_id,
                telegram_message_id = excluded.telegram_message_id,
                telegram_file_id = excluded.telegram_file_id,
                remote_unique_id = excluded.remote_unique_id,
                attempt_count = excluded.attempt_count,
                last_error = excluded.last_error,
                updated_at = excluded.updated_at;
            """,
            bindings: [
                .text(task.id.uuidString),
                .integer(task.chatID),
                .text(task.sourcePath),
                task.stagedPath.map { .text($0) } ?? .null,
                .text(task.fileName),
                .integer(task.fileSize),
                .text(task.mimeType),
                task.sha256.map { .text($0) } ?? .null,
                .text(task.status.rawValue),
                .integer(task.bytesUploaded),
                task.telegramTemporaryMessageID.map { .integer($0) } ?? .null,
                task.telegramMessageID.map { .integer($0) } ?? .null,
                task.telegramFileID.map { .integer(Int64($0)) } ?? .null,
                task.remoteUniqueID.map { .text($0) } ?? .null,
                .integer(Int64(task.attemptCount)),
                task.lastError.map { .text($0) } ?? .null,
                .real(task.createdAt.timeIntervalSince1970),
                .real(task.updatedAt.timeIntervalSince1970)
            ]
        )
    }

    public func fetchUploadTasks() throws -> [UploadTaskRecord] {
        let rows = try sqlite.query("SELECT * FROM upload_queue ORDER BY created_at DESC;")
        return rows.compactMap(Self.decodeUploadTask)
    }

    public func deleteUploadTask(id: UUID) throws {
        try sqlite.execute("DELETE FROM upload_queue WHERE id = ?;", bindings: [.text(id.uuidString)])
    }

    // MARK: - Download Queue

    public func upsertDownloadTask(_ task: DownloadTaskRecord) throws {
        try sqlite.execute(
            """
            INSERT INTO download_queue (
                id, chat_id, telegram_message_id, telegram_file_id, file_name, file_size,
                destination_path, status, bytes_downloaded, expected_sha256,
                attempt_count, last_error, created_at, updated_at
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT(id) DO UPDATE SET
                destination_path = excluded.destination_path,
                status = excluded.status,
                bytes_downloaded = excluded.bytes_downloaded,
                attempt_count = excluded.attempt_count,
                last_error = excluded.last_error,
                updated_at = excluded.updated_at;
            """,
            bindings: [
                .text(task.id.uuidString),
                .integer(task.chatID),
                .integer(task.telegramMessageID),
                .integer(Int64(task.telegramFileID)),
                .text(task.fileName),
                .integer(task.fileSize),
                .text(task.destinationPath),
                .text(task.status.rawValue),
                .integer(task.bytesDownloaded),
                task.expectedSHA256.map { .text($0) } ?? .null,
                .integer(Int64(task.attemptCount)),
                task.lastError.map { .text($0) } ?? .null,
                .real(task.createdAt.timeIntervalSince1970),
                .real(task.updatedAt.timeIntervalSince1970)
            ]
        )
    }

    public func fetchDownloadTasks() throws -> [DownloadTaskRecord] {
        let rows = try sqlite.query("SELECT * FROM download_queue ORDER BY created_at DESC;")
        return rows.compactMap(Self.decodeDownloadTask)
    }

    public func deleteDownloadTask(id: UUID) throws {
        try sqlite.execute("DELETE FROM download_queue WHERE id = ?;", bindings: [.text(id.uuidString)])
    }

    // MARK: - Sync Checkpoints

    public func saveSyncCheckpoint(_ checkpoint: SyncCheckpoint) throws {
        try sqlite.execute(
            """
            INSERT INTO sync_checkpoints (
                chat_id, newest_message_id, oldest_message_id, has_reached_beginning, last_synced_at
            ) VALUES (?, ?, ?, ?, ?)
            ON CONFLICT(chat_id) DO UPDATE SET
                newest_message_id = excluded.newest_message_id,
                oldest_message_id = excluded.oldest_message_id,
                has_reached_beginning = excluded.has_reached_beginning,
                last_synced_at = excluded.last_synced_at;
            """,
            bindings: [
                .integer(checkpoint.chatID),
                .integer(checkpoint.newestMessageID),
                .integer(checkpoint.oldestMessageID),
                .integer(checkpoint.hasReachedBeginning ? 1 : 0),
                .real(checkpoint.lastSyncedAt.timeIntervalSince1970)
            ]
        )
    }

    public func fetchSyncCheckpoint(chatID: Int64) throws -> SyncCheckpoint? {
        let rows = try sqlite.query("SELECT * FROM sync_checkpoints WHERE chat_id = ?;", bindings: [.integer(chatID)])
        guard let row = rows.first, let id = row.int64("chat_id") else { return nil }
        return SyncCheckpoint(
            chatID: id,
            newestMessageID: row.int64("newest_message_id") ?? 0,
            oldestMessageID: row.int64("oldest_message_id") ?? 0,
            hasReachedBeginning: row.bool("has_reached_beginning"),
            lastSyncedAt: Date(timeIntervalSince1970: row.double("last_synced_at") ?? 0)
        )
    }

    // MARK: - Operation History

    public func recordOperation(_ entry: OperationHistoryEntry) throws {
        try sqlite.execute(
            """
            INSERT INTO operation_history (id, kind, title, detail, succeeded, timestamp)
            VALUES (?, ?, ?, ?, ?, ?);
            """,
            bindings: [
                .text(entry.id.uuidString),
                .text(entry.kind.rawValue),
                .text(entry.title),
                .text(entry.detail),
                .integer(entry.succeeded ? 1 : 0),
                .real(entry.timestamp.timeIntervalSince1970)
            ]
        )
    }

    public func fetchOperationHistory(limit: Int = 100) throws -> [OperationHistoryEntry] {
        let rows = try sqlite.query(
            "SELECT * FROM operation_history ORDER BY timestamp DESC LIMIT ?;",
            bindings: [.integer(Int64(limit))]
        )
        return rows.compactMap { row in
            guard let idStr = row.string("id"),
                  let id = UUID(uuidString: idStr),
                  let kindRaw = row.string("kind"),
                  let kind = OperationKind(rawValue: kindRaw),
                  let title = row.string("title"),
                  let detail = row.string("detail")
            else { return nil }
            return OperationHistoryEntry(
                id: id,
                kind: kind,
                title: title,
                detail: detail,
                succeeded: row.bool("succeeded"),
                timestamp: Date(timeIntervalSince1970: row.double("timestamp") ?? 0)
            )
        }
    }

    /// Wipes all cached metadata, queues, checkpoints, and history (called on logout / account reset).
    public func clearAllUserData() throws {
        try sqlite.inTransaction {
            try sqlite.executeUnlocked("DELETE FROM files;")
            try sqlite.executeUnlocked("DELETE FROM upload_queue;")
            try sqlite.executeUnlocked("DELETE FROM download_queue;")
            try sqlite.executeUnlocked("DELETE FROM sync_checkpoints;")
            try sqlite.executeUnlocked("DELETE FROM storage_destinations;")
            try sqlite.executeUnlocked("DELETE FROM operation_history;")
        }
    }

    // MARK: - Row Decoders

    private static func decodeDestination(_ row: SQLiteRow) -> StorageDestination? {
        guard let chatID = row.int64("chat_id"),
              let title = row.string("title"),
              let kindRaw = row.string("kind"),
              let kind = StorageDestinationKind(rawValue: kindRaw)
        else { return nil }
        return StorageDestination(chatID: chatID, title: title, kind: kind, isDefault: row.bool("is_default"))
    }

    private static func decodeFile(_ row: SQLiteRow) -> DriveFile? {
        guard let chatID = row.int64("chat_id"),
              let msgID = row.int64("telegram_message_id"),
              let fileID = row.int("telegram_file_id"),
              let name = row.string("name"),
              let size = row.int64("size"),
              let mimeType = row.string("mime_type")
        else { return nil }
        return DriveFile(
            id: msgID,
            chatID: chatID,
            telegramMessageID: msgID,
            telegramFileID: fileID,
            remoteFileID: row.string("remote_file_id") ?? "",
            remoteUniqueID: row.string("remote_unique_id") ?? "",
            name: name,
            size: size,
            mimeType: mimeType,
            modifiedAt: Date(timeIntervalSince1970: row.double("modified_at") ?? 0),
            localURL: row.string("local_path").map { URL(fileURLWithPath: $0) },
            sha256: row.string("sha256"),
            isDuplicate: row.bool("is_duplicate")
        )
    }

    private static func decodeUploadTask(_ row: SQLiteRow) -> UploadTaskRecord? {
        guard let idStr = row.string("id"),
              let id = UUID(uuidString: idStr),
              let chatID = row.int64("chat_id"),
              let sourcePath = row.string("source_path"),
              let fileName = row.string("file_name"),
              let fileSize = row.int64("file_size"),
              let mimeType = row.string("mime_type"),
              let statusRaw = row.string("status"),
              let status = TransferStatus(rawValue: statusRaw)
        else { return nil }
        return UploadTaskRecord(
            id: id,
            chatID: chatID,
            sourcePath: sourcePath,
            stagedPath: row.string("staged_path"),
            fileName: fileName,
            fileSize: fileSize,
            mimeType: mimeType,
            sha256: row.string("sha256"),
            status: status,
            bytesUploaded: row.int64("bytes_uploaded") ?? 0,
            telegramTemporaryMessageID: row.int64("telegram_temp_message_id"),
            telegramMessageID: row.int64("telegram_message_id"),
            telegramFileID: row.int("telegram_file_id"),
            remoteUniqueID: row.string("remote_unique_id"),
            attemptCount: row.int("attempt_count") ?? 0,
            lastError: row.string("last_error"),
            createdAt: Date(timeIntervalSince1970: row.double("created_at") ?? 0),
            updatedAt: Date(timeIntervalSince1970: row.double("updated_at") ?? 0)
        )
    }

    private static func decodeDownloadTask(_ row: SQLiteRow) -> DownloadTaskRecord? {
        guard let idStr = row.string("id"),
              let id = UUID(uuidString: idStr),
              let chatID = row.int64("chat_id"),
              let msgID = row.int64("telegram_message_id"),
              let fileID = row.int("telegram_file_id"),
              let fileName = row.string("file_name"),
              let fileSize = row.int64("file_size"),
              let destPath = row.string("destination_path"),
              let statusRaw = row.string("status"),
              let status = TransferStatus(rawValue: statusRaw)
        else { return nil }
        return DownloadTaskRecord(
            id: id,
            chatID: chatID,
            telegramMessageID: msgID,
            telegramFileID: fileID,
            fileName: fileName,
            fileSize: fileSize,
            destinationPath: destPath,
            status: status,
            bytesDownloaded: row.int64("bytes_downloaded") ?? 0,
            expectedSHA256: row.string("expected_sha256"),
            attemptCount: row.int("attempt_count") ?? 0,
            lastError: row.string("last_error"),
            createdAt: Date(timeIntervalSince1970: row.double("created_at") ?? 0),
            updatedAt: Date(timeIntervalSince1970: row.double("updated_at") ?? 0)
        )
    }
}
