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
        ),
        SQLiteMigration(
            version: 2,
            name: "virtual_folders_and_file_metadata",
            statements: [
                """
                CREATE TABLE IF NOT EXISTS folders (
                    id TEXT PRIMARY KEY,
                    chat_id INTEGER NOT NULL,
                    parent_id TEXT,
                    name TEXT NOT NULL,
                    created_at REAL NOT NULL,
                    updated_at REAL NOT NULL
                );
                """,
                "CREATE INDEX IF NOT EXISTS idx_folders_chat_parent ON folders(chat_id, parent_id);",
                "CREATE INDEX IF NOT EXISTS idx_folders_chat_name ON folders(chat_id, name);",
                "ALTER TABLE files ADD COLUMN display_name TEXT;",
                "ALTER TABLE files ADD COLUMN folder_id TEXT;",
                "CREATE INDEX IF NOT EXISTS idx_files_chat_folder ON files(chat_id, folder_id);",
                "CREATE INDEX IF NOT EXISTS idx_files_chat_size ON files(chat_id, size);",
                "CREATE INDEX IF NOT EXISTS idx_files_chat_mime ON files(chat_id, mime_type);",
                "CREATE INDEX IF NOT EXISTS idx_files_display_name ON files(display_name);"
            ]
        ),
        SQLiteMigration(
            version: 3,
            name: "upload_queue_folder_batches",
            statements: [
                "ALTER TABLE upload_queue ADD COLUMN target_folder_id TEXT;",
                "ALTER TABLE upload_queue ADD COLUMN batch_id TEXT;",
                "ALTER TABLE upload_queue ADD COLUMN batch_title TEXT;",
                "ALTER TABLE upload_queue ADD COLUMN relative_path TEXT;",
                "CREATE INDEX IF NOT EXISTS idx_upload_queue_batch ON upload_queue(batch_id);"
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

    public func setDefaultDestination(chatID: Int64) throws {
        try sqlite.inTransaction {
            try sqlite.executeUnlocked("UPDATE storage_destinations SET is_default = 0;")
            try sqlite.executeUnlocked(
                "UPDATE storage_destinations SET is_default = 1, updated_at = ? WHERE chat_id = ?;",
                bindings: [.real(Date().timeIntervalSince1970), .integer(chatID)]
            )
        }
    }

    /// Safely removes a storage destination and its local cached metadata/checkpoints.
    /// Never deletes remote Telegram messages.
    public func removeDestination(chatID: Int64) throws {
        try sqlite.inTransaction {
            try sqlite.executeUnlocked("DELETE FROM files WHERE chat_id = ?;", bindings: [.integer(chatID)])
            try sqlite.executeUnlocked("DELETE FROM folders WHERE chat_id = ?;", bindings: [.integer(chatID)])
            try sqlite.executeUnlocked("DELETE FROM sync_checkpoints WHERE chat_id = ?;", bindings: [.integer(chatID)])
            try sqlite.executeUnlocked("DELETE FROM storage_destinations WHERE chat_id = ?;", bindings: [.integer(chatID)])
        }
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
                        remote_unique_id, name, display_name, folder_id, size, mime_type, modified_at,
                        local_path, sha256, is_duplicate
                    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    ON CONFLICT(chat_id, telegram_message_id) DO UPDATE SET
                        telegram_file_id = excluded.telegram_file_id,
                        remote_file_id = excluded.remote_file_id,
                        remote_unique_id = excluded.remote_unique_id,
                        name = excluded.name,
                        display_name = COALESCE(excluded.display_name, files.display_name),
                        folder_id = COALESCE(excluded.folder_id, files.folder_id),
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
                        file.displayName.map { .text($0) } ?? .null,
                        file.folderID.map { .text($0.uuidString) } ?? .null,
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
            // Preserve local display names, folder assignments, and SHA-256 checksums across full Telegram syncs.
            let existingRows = try sqlite.queryUnlocked(
                "SELECT telegram_message_id, display_name, folder_id, sha256, local_path FROM files WHERE chat_id = ?;",
                bindings: [.integer(chatID)]
            )
            var preserved: [Int64: (displayName: String?, folderID: String?, sha256: String?, localPath: String?)] = [:]
            for row in existingRows {
                if let msgID = row.int64("telegram_message_id") {
                    preserved[msgID] = (
                        row.string("display_name"),
                        row.string("folder_id"),
                        row.string("sha256"),
                        row.string("local_path")
                    )
                }
            }

            try sqlite.executeUnlocked("DELETE FROM files WHERE chat_id = ?;", bindings: [.integer(chatID)])
            for file in files {
                let prev = preserved[file.telegramMessageID]
                let displayName = file.displayName ?? prev?.displayName
                let folderID = file.folderID?.uuidString ?? prev?.folderID
                let sha256 = file.sha256 ?? prev?.sha256
                let localPath = file.localURL?.path ?? prev?.localPath

                try sqlite.executeUnlocked(
                    """
                    INSERT INTO files (
                        chat_id, telegram_message_id, telegram_file_id, remote_file_id,
                        remote_unique_id, name, display_name, folder_id, size, mime_type, modified_at,
                        local_path, sha256, is_duplicate
                    ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
                    """,
                    bindings: [
                        .integer(file.chatID),
                        .integer(file.telegramMessageID),
                        .integer(Int64(file.telegramFileID)),
                        .text(file.remoteFileID),
                        .text(file.remoteUniqueID),
                        .text(file.name),
                        displayName.map { .text($0) } ?? .null,
                        folderID.map { .text($0) } ?? .null,
                        .integer(file.size),
                        .text(file.mimeType),
                        .real(file.modifiedAt.timeIntervalSince1970),
                        localPath.map { .text($0) } ?? .null,
                        sha256.map { .text($0) } ?? .null,
                        .integer(0)
                    ]
                )
            }
            try recomputeDuplicateFlagsUnlocked()
            try recoverOrphanedMetadataUnlocked(chatID: chatID)
        }
    }

    public func queryFiles(whereSQL: String, orderSQL: String, bindings: [SQLiteValue]) throws -> [DriveFile] {
        let sql = "SELECT * FROM files \(whereSQL) \(orderSQL);"
        let rows = try sqlite.query(sql, bindings: bindings)
        return rows.compactMap(Self.decodeFile)
    }

    public func renameFileLocally(chatID: Int64, messageID: Int64, displayName: String?) throws {
        let cleaned = displayName?.trimmingCharacters(in: .whitespacesAndNewlines)
        let value: SQLiteValue = (cleaned?.isEmpty == false) ? .text(cleaned!) : .null
        try sqlite.execute(
            "UPDATE files SET display_name = ? WHERE chat_id = ? AND telegram_message_id = ?;",
            bindings: [value, .integer(chatID), .integer(messageID)]
        )
    }

    public func moveFiles(chatID: Int64, messageIDs: [Int64], toFolderID: UUID?) throws {
        guard !messageIDs.isEmpty else { return }
        try sqlite.inTransaction {
            if let folderID = toFolderID {
                let exists = try sqlite.queryUnlocked(
                    "SELECT id FROM folders WHERE id = ? AND chat_id = ?;",
                    bindings: [.text(folderID.uuidString), .integer(chatID)]
                )
                guard !exists.isEmpty else {
                    throw TeleDriveError.folderNotFound
                }
            }
            let folderValue: SQLiteValue = toFolderID.map { .text($0.uuidString) } ?? .null
            for msgID in messageIDs {
                try sqlite.executeUnlocked(
                    "UPDATE files SET folder_id = ? WHERE chat_id = ? AND telegram_message_id = ?;",
                    bindings: [folderValue, .integer(chatID), .integer(msgID)]
                )
            }
        }
    }

    // MARK: - Virtual Folders

    @discardableResult
    public func createFolder(chatID: Int64, name: String, parentID: UUID? = nil) throws -> VirtualFolder {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw TeleDriveError.invalidFolderName }

        let now = Date()
        let folder = VirtualFolder(chatID: chatID, parentID: parentID, name: trimmed, createdAt: now, updatedAt: now)
        try sqlite.inTransaction {
            if let parentID {
                let parentExists = try sqlite.queryUnlocked(
                    "SELECT id FROM folders WHERE id = ? AND chat_id = ?;",
                    bindings: [.text(parentID.uuidString), .integer(chatID)]
                )
                guard !parentExists.isEmpty else { throw TeleDriveError.folderNotFound }
            }
            try sqlite.executeUnlocked(
                """
                INSERT INTO folders (id, chat_id, parent_id, name, created_at, updated_at)
                VALUES (?, ?, ?, ?, ?, ?);
                """,
                bindings: [
                    .text(folder.id.uuidString),
                    .integer(chatID),
                    parentID.map { .text($0.uuidString) } ?? .null,
                    .text(trimmed),
                    .real(now.timeIntervalSince1970),
                    .real(now.timeIntervalSince1970)
                ]
            )
        }
        return folder
    }

    public func renameFolder(id: UUID, newName: String) throws {
        let trimmed = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw TeleDriveError.invalidFolderName }
        try sqlite.execute(
            "UPDATE folders SET name = ?, updated_at = ? WHERE id = ?;",
            bindings: [.text(trimmed), .real(Date().timeIntervalSince1970), .text(id.uuidString)]
        )
    }

    /// Deletes a virtual folder and safely reparents any contained files and subfolders to its parent folder (or root).
    /// Never deletes remote Telegram files.
    public func deleteFolder(id: UUID) throws {
        try sqlite.inTransaction {
            let rows = try sqlite.queryUnlocked("SELECT chat_id, parent_id FROM folders WHERE id = ?;", bindings: [.text(id.uuidString)])
            guard let row = rows.first, let chatID = row.int64("chat_id") else {
                throw TeleDriveError.folderNotFound
            }
            let parentValue: SQLiteValue = row.string("parent_id").map { .text($0) } ?? .null

            // Reparent files and child folders up to the deleted folder's parent so nothing is orphaned.
            try sqlite.executeUnlocked(
                "UPDATE files SET folder_id = ? WHERE chat_id = ? AND folder_id = ?;",
                bindings: [parentValue, .integer(chatID), .text(id.uuidString)]
            )
            try sqlite.executeUnlocked(
                "UPDATE folders SET parent_id = ?, updated_at = ? WHERE chat_id = ? AND parent_id = ?;",
                bindings: [parentValue, .real(Date().timeIntervalSince1970), .integer(chatID), .text(id.uuidString)]
            )
            try sqlite.executeUnlocked("DELETE FROM folders WHERE id = ?;", bindings: [.text(id.uuidString)])
        }
    }

    public func fetchFolders(chatID: Int64, parentID: UUID? = nil, allInChat: Bool = false) throws -> [VirtualFolder] {
        let rows: [SQLiteRow]
        if allInChat {
            rows = try sqlite.query(
                "SELECT * FROM folders WHERE chat_id = ? ORDER BY LOWER(name) ASC;",
                bindings: [.integer(chatID)]
            )
        } else if let parentID {
            rows = try sqlite.query(
                "SELECT * FROM folders WHERE chat_id = ? AND parent_id = ? ORDER BY LOWER(name) ASC;",
                bindings: [.integer(chatID), .text(parentID.uuidString)]
            )
        } else {
            rows = try sqlite.query(
                "SELECT * FROM folders WHERE chat_id = ? AND parent_id IS NULL ORDER BY LOWER(name) ASC;",
                bindings: [.integer(chatID)]
            )
        }
        return rows.compactMap(Self.decodeFolder)
    }

    public func breadcrumbs(for folderID: UUID?, chatID: Int64) throws -> [VirtualFolder] {
        guard let folderID else { return [] }
        let all = try fetchFolders(chatID: chatID, allInChat: true)
        let byID = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })

        var chain: [VirtualFolder] = []
        var visited = Set<UUID>()
        var currentID: UUID? = folderID
        while let id = currentID, !visited.contains(id), let folder = byID[id] {
            visited.insert(id)
            chain.append(folder)
            currentID = folder.parentID
        }
        return chain.reversed()
    }

    /// Repairs orphaned file `folder_id` references and broken/cyclic folder `parent_id` pointers.
    @discardableResult
    public func recoverOrphanedMetadata(chatID: Int64) throws -> Int {
        try sqlite.inTransaction {
            try recoverOrphanedMetadataUnlocked(chatID: chatID)
        }
    }

    @discardableResult
    private func recoverOrphanedMetadataUnlocked(chatID: Int64) throws -> Int {
        let folderRows = try sqlite.queryUnlocked(
            "SELECT id, parent_id FROM folders WHERE chat_id = ?;",
            bindings: [.integer(chatID)]
        )
        var parentByID: [String: String?] = [:]
        for row in folderRows {
            if let id = row.string("id") {
                parentByID[id] = row.string("parent_id")
            }
        }
        let validIDs = Set(parentByID.keys)
        var repairedCount = 0

        // 1. Repair folders with missing parents or cycles.
        for (id, parentOpt) in parentByID {
            guard let parent = parentOpt else { continue }
            var broken = !validIDs.contains(parent) || parent == id
            if !broken {
                var seen: Set<String> = [id]
                var cursor: String? = parent
                while let c = cursor {
                    if seen.contains(c) {
                        broken = true
                        break
                    }
                    seen.insert(c)
                    cursor = parentByID[c] ?? nil
                }
            }
            if broken {
                try sqlite.executeUnlocked(
                    "UPDATE folders SET parent_id = NULL WHERE id = ?;",
                    bindings: [.text(id)]
                )
                repairedCount += 1
            }
        }

        // 2. Repair files whose folder_id does not exist in `folders`.
        let orphanFileRows = try sqlite.queryUnlocked(
            """
            SELECT telegram_message_id FROM files
            WHERE chat_id = ? AND folder_id IS NOT NULL
              AND folder_id NOT IN (SELECT id FROM folders WHERE chat_id = ?);
            """,
            bindings: [.integer(chatID), .integer(chatID)]
        )
        if !orphanFileRows.isEmpty {
            try sqlite.executeUnlocked(
                """
                UPDATE files SET folder_id = NULL
                WHERE chat_id = ? AND folder_id IS NOT NULL
                  AND folder_id NOT IN (SELECT id FROM folders WHERE chat_id = ?);
                """,
                bindings: [.integer(chatID), .integer(chatID)]
            )
            repairedCount += orphanFileRows.count
        }
        return repairedCount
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
                telegram_file_id, remote_unique_id, attempt_count, last_error,
                target_folder_id, batch_id, batch_title, relative_path, created_at, updated_at
            ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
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
                target_folder_id = excluded.target_folder_id,
                batch_id = excluded.batch_id,
                batch_title = excluded.batch_title,
                relative_path = excluded.relative_path,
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
                task.targetFolderID.map { .text($0.uuidString) } ?? .null,
                task.batchID.map { .text($0.uuidString) } ?? .null,
                task.batchTitle.map { .text($0) } ?? .null,
                task.relativePath.map { .text($0) } ?? .null,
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
            try sqlite.executeUnlocked("DELETE FROM folders;")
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
            displayName: row.string("display_name"),
            folderID: row.string("folder_id").flatMap(UUID.init(uuidString:)),
            size: size,
            mimeType: mimeType,
            modifiedAt: Date(timeIntervalSince1970: row.double("modified_at") ?? 0),
            localURL: row.string("local_path").map { URL(fileURLWithPath: $0) },
            sha256: row.string("sha256"),
            isDuplicate: row.bool("is_duplicate")
        )
    }

    private static func decodeFolder(_ row: SQLiteRow) -> VirtualFolder? {
        guard let idStr = row.string("id"),
              let id = UUID(uuidString: idStr),
              let chatID = row.int64("chat_id"),
              let name = row.string("name")
        else { return nil }
        return VirtualFolder(
            id: id,
            chatID: chatID,
            parentID: row.string("parent_id").flatMap(UUID.init(uuidString:)),
            name: name,
            createdAt: Date(timeIntervalSince1970: row.double("created_at") ?? 0),
            updatedAt: Date(timeIntervalSince1970: row.double("updated_at") ?? 0)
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
            targetFolderID: row.string("target_folder_id").flatMap(UUID.init(uuidString:)),
            batchID: row.string("batch_id").flatMap(UUID.init(uuidString:)),
            batchTitle: row.string("batch_title"),
            relativePath: row.string("relative_path"),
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
