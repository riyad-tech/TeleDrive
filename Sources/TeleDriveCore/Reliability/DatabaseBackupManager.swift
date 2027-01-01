import Foundation

public struct BackupInfo: Identifiable, Equatable, Sendable {
    public var id: String { url.path }
    public let url: URL
    public let createdAt: Date
    public let sizeBytes: Int64
    public let schemaVersion: Int

    public init(url: URL, createdAt: Date, sizeBytes: Int64, schemaVersion: Int) {
        self.url = url
        self.createdAt = createdAt
        self.sizeBytes = sizeBytes
        self.schemaVersion = schemaVersion
    }
}

public struct BackupValidationResult: Equatable, Sendable {
    public let isValid: Bool
    public let schemaVersion: Int
    public let fileCount: Int
    public let folderCount: Int
    public let healthReport: DatabaseHealthReport
}

/// Manages safe SQLite online backups, validation, version-checked restore, rotation, and corruption quarantine.
/// Backups contain ONLY local metadata/queues/folders — never Telegram API credentials or session keys.
public final class DatabaseBackupManager: Sendable {
    public static let latestSupportedSchemaVersion: Int = StorageDatabase.migrations.map(\.version).max() ?? 2

    private let backupsDirectoryURL: URL
    private let maxRetainedBackups: Int
    private let logger: StructuredLogger

    public init(
        backupsDirectoryURL: URL? = nil,
        maxRetainedBackups: Int = 5,
        logger: StructuredLogger = .shared
    ) {
        if let backupsDirectoryURL {
            self.backupsDirectoryURL = backupsDirectoryURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            self.backupsDirectoryURL = appSupport.appendingPathComponent("TeleDrive/Backups", isDirectory: true)
        }
        self.maxRetainedBackups = max(1, maxRetainedBackups)
        self.logger = logger
    }

    @discardableResult
    public func createBackup(from database: StorageDatabase, destinationURL: URL? = nil) throws -> BackupInfo {
        let targetURL: URL
        if let destinationURL {
            targetURL = destinationURL
        } else {
            try FileManager.default.createDirectory(
                at: backupsDirectoryURL,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withFullDate, .withTime, .withDashSeparatorInDate]
            let stamp = formatter.string(from: Date()).replacingOccurrences(of: ":", with: "-")
            targetURL = backupsDirectoryURL.appendingPathComponent("teledrive-backup-\(stamp).sqlite")
        }

        // Write to a temp file first, validate integrity, then move atomically into place.
        let tempURL = targetURL.deletingLastPathComponent()
            .appendingPathComponent(".\(targetURL.lastPathComponent).tmp")
        if FileManager.default.fileExists(atPath: tempURL.path) {
            try? FileManager.default.removeItem(at: tempURL)
        }

        try database.sqlite.backup(to: tempURL.path)
        let validation = try validateBackup(at: tempURL)
        guard validation.isValid else {
            try? FileManager.default.removeItem(at: tempURL)
            throw TeleDriveError.databaseCorrupted("Created backup failed integrity check.")
        }

        if FileManager.default.fileExists(atPath: targetURL.path) {
            try FileManager.default.removeItem(at: targetURL)
        }
        try FileManager.default.moveItem(at: tempURL, to: targetURL)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: targetURL.path)

        if destinationURL == nil {
            rotateBackups()
        }

        let size = (try? targetURL.resourceValues(forKeys: [.fileSizeKey]).fileSize).map(Int64.init) ?? 0
        logger.log(.info, category: .database, "Created validated SQLite backup", metadata: [
            "path": targetURL.lastPathComponent,
            "schemaVersion": "\(validation.schemaVersion)",
            "files": "\(validation.fileCount)"
        ])
        return BackupInfo(url: targetURL, createdAt: Date(), sizeBytes: size, schemaVersion: validation.schemaVersion)
    }

    public func validateBackup(at url: URL) throws -> BackupValidationResult {
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw TeleDriveError.fileNotFound(url.lastPathComponent)
        }
        try FileSecurityGuard.assertNotSymbolicLink(at: url)

        let inspected = try SQLiteDatabase(path: url.path)
        let health = try inspected.checkHealth()
        guard health.isHealthy else {
            throw TeleDriveError.databaseCorrupted(health.integrityMessages.joined(separator: "; "))
        }

        if health.schemaVersion > Self.latestSupportedSchemaVersion {
            throw TeleDriveError.incompatibleBackupVersion(
                backupVersion: health.schemaVersion,
                supportedVersion: Self.latestSupportedSchemaVersion
            )
        }

        // Confirm required core tables exist.
        let tables = try inspected.query("SELECT name FROM sqlite_master WHERE type = 'table';")
            .compactMap { $0.string("name") }
        let tableSet = Set(tables)
        guard tableSet.contains("files"), tableSet.contains("storage_destinations"), tableSet.contains("schema_migrations") else {
            throw TeleDriveError.databaseCorrupted("Backup file is missing required TeleDrive schema tables.")
        }

        let fileCount = try inspected.query("SELECT COUNT(*) AS c FROM files;").first?.int("c") ?? 0
        let folderCount = tableSet.contains("folders")
            ? (try inspected.query("SELECT COUNT(*) AS c FROM folders;").first?.int("c") ?? 0)
            : 0

        return BackupValidationResult(
            isValid: true,
            schemaVersion: health.schemaVersion,
            fileCount: fileCount,
            folderCount: folderCount,
            healthReport: health
        )
    }

    /// Restores a validated backup over `liveDatabaseURL` after creating a pre-restore safety snapshot.
    /// Requires explicit `confirmed == true` so user data is never silently overwritten.
    @discardableResult
    public func restoreBackup(from backupURL: URL, to liveDatabaseURL: URL, confirmed: Bool) throws -> URL? {
        guard confirmed else {
            throw TeleDriveError.deletionConfirmationRequired
        }

        try FileSecurityGuard.validateRestorePaths(backupURL: backupURL, liveDatabaseURL: liveDatabaseURL)
        _ = try validateBackup(at: backupURL)

        var safetySnapshotURL: URL?
        if FileManager.default.fileExists(atPath: liveDatabaseURL.path) {
            let stamp = Int(Date().timeIntervalSince1970)
            let snapshot = liveDatabaseURL.deletingPathExtension()
                .appendingPathExtension("pre-restore-\(stamp).sqlite")
            try? FileManager.default.copyItem(at: liveDatabaseURL, to: snapshot)
            FileSecurityGuard.enforceOwnerOnlyPermissions(at: snapshot, isDirectory: false)
            safetySnapshotURL = snapshot
        }

        // Remove WAL/SHM sidecars for the live DB so SQLite starts cleanly from the restored snapshot.
        for suffix in ["-wal", "-shm"] {
            let sidecar = URL(fileURLWithPath: liveDatabaseURL.path + suffix)
            if FileManager.default.fileExists(atPath: sidecar.path) {
                try? FileManager.default.removeItem(at: sidecar)
            }
        }

        let tempRestore = liveDatabaseURL.deletingLastPathComponent()
            .appendingPathComponent(".\(liveDatabaseURL.lastPathComponent).restore-tmp")
        if FileManager.default.fileExists(atPath: tempRestore.path) {
            try? FileManager.default.removeItem(at: tempRestore)
        }
        try FileManager.default.copyItem(at: backupURL, to: tempRestore)
        if FileManager.default.fileExists(atPath: liveDatabaseURL.path) {
            try FileManager.default.removeItem(at: liveDatabaseURL)
        }
        try FileManager.default.moveItem(at: tempRestore, to: liveDatabaseURL)

        // Ensure any v1 backup is seamlessly migrated forward to the latest schema.
        _ = try StorageDatabase(path: liveDatabaseURL.path)
        logger.log(.info, category: .recovery, "Restored SQLite database from backup", metadata: [
            "backup": backupURL.lastPathComponent
        ])
        return safetySnapshotURL
    }

    /// Quarantines a corrupted database file instead of deleting it so user data is never silently discarded.
    public func quarantineCorruptedDatabase(at liveDatabaseURL: URL) throws -> URL {
        let stamp = Int(Date().timeIntervalSince1970)
        let quarantineURL = liveDatabaseURL.deletingPathExtension()
            .appendingPathExtension("corrupted-\(stamp).sqlite")
        if FileManager.default.fileExists(atPath: liveDatabaseURL.path) {
            try FileManager.default.moveItem(at: liveDatabaseURL, to: quarantineURL)
        }
        for suffix in ["-wal", "-shm"] {
            let sidecar = URL(fileURLWithPath: liveDatabaseURL.path + suffix)
            if FileManager.default.fileExists(atPath: sidecar.path) {
                let targetSidecar = URL(fileURLWithPath: quarantineURL.path + suffix)
                try? FileManager.default.moveItem(at: sidecar, to: targetSidecar)
            }
        }
        logger.log(.warning, category: .recovery, "Quarantined corrupted SQLite database", metadata: [
            "quarantinedFile": quarantineURL.lastPathComponent
        ])
        return quarantineURL
    }

    public func listBackups() -> [BackupInfo] {
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: backupsDirectoryURL,
            includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        return urls
            .filter { $0.pathExtension == "sqlite" }
            .compactMap { url -> BackupInfo? in
                let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
                let size = Int64(values?.fileSize ?? 0)
                let date = values?.contentModificationDate ?? Date.distantPast
                return BackupInfo(url: url, createdAt: date, sizeBytes: size, schemaVersion: Self.latestSupportedSchemaVersion)
            }
            .sorted(by: { $0.createdAt > $1.createdAt })
    }

    private func rotateBackups() {
        let existing = listBackups()
        guard existing.count > maxRetainedBackups else { return }
        for old in existing.dropFirst(maxRetainedBackups) {
            try? FileManager.default.removeItem(at: old.url)
        }
    }
}
