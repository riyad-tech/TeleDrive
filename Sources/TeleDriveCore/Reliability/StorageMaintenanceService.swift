import Foundation

public struct DiskUsageReport: Equatable, Sendable {
    public let databaseBytes: Int64
    public let previewCacheBytes: Int64
    public let stagingBytes: Int64
    public let backupsBytes: Int64
    public let logsBytes: Int64
    public let tdlibCacheBytes: Int64
    public let availableVolumeBytes: Int64?

    public var totalManagedBytes: Int64 {
        databaseBytes + previewCacheBytes + stagingBytes + backupsBytes + logsBytes + tdlibCacheBytes
    }

    public var formattedTotal: String {
        ByteCountFormatter.string(fromByteCount: totalManagedBytes, countStyle: .file)
    }
}

public struct MaintenanceReport: Equatable, Sendable {
    public let healthReport: DatabaseHealthReport
    public let walCheckpoint: WALCheckpointResult
    public let orphanedMetadataRepaired: Int
    public let orphanedStagingDirectoriesRemoved: Int
    public let diskUsageAfter: DiskUsageReport
    public let completedAt: Date
}

/// Performs safe local storage maintenance: WAL checkpoint, integrity checks, orphan metadata repair,
/// orphaned staging cleanup, and disk usage monitoring.
/// NEVER deletes user-owned files or remote Telegram messages.
public final class StorageMaintenanceService: Sendable {
    private let database: StorageDatabase
    private let appSupportRootURL: URL
    private let logger: StructuredLogger

    public init(
        database: StorageDatabase,
        appSupportRootURL: URL? = nil,
        logger: StructuredLogger = .shared
    ) {
        self.database = database
        if let appSupportRootURL {
            self.appSupportRootURL = appSupportRootURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            self.appSupportRootURL = appSupport.appendingPathComponent("TeleDrive", isDirectory: true)
        }
        self.logger = logger
    }

    public func measureDiskUsage() -> DiskUsageReport {
        let dbFile = URL(fileURLWithPath: database.sqlite.path)
        var dbBytes = fileSize(dbFile)
        if database.sqlite.path != ":memory:" {
            dbBytes += fileSize(URL(fileURLWithPath: database.sqlite.path + "-wal"))
            dbBytes += fileSize(URL(fileURLWithPath: database.sqlite.path + "-shm"))
        }

        return DiskUsageReport(
            databaseBytes: dbBytes,
            previewCacheBytes: directorySize(appSupportRootURL.appendingPathComponent("PreviewCache")),
            stagingBytes: directorySize(appSupportRootURL.appendingPathComponent("Staging")),
            backupsBytes: directorySize(appSupportRootURL.appendingPathComponent("Backups")),
            logsBytes: directorySize(appSupportRootURL.appendingPathComponent("Logs")),
            tdlibCacheBytes: directorySize(appSupportRootURL.appendingPathComponent("TDLib")),
            availableVolumeBytes: DiskSpaceValidator.availableBytes(at: appSupportRootURL)
        )
    }

    /// Runs safe local maintenance without ever touching user files or Telegram messages.
    public func runMaintenance() throws -> MaintenanceReport {
        let wal = try database.sqlite.checkpointWAL(truncate: true)
        try database.sqlite.optimize()
        let health = try database.sqlite.checkHealth()

        // Repair orphaned virtual folder references across every configured destination.
        var totalRepaired = 0
        let destinations = (try? database.fetchAllDestinations()) ?? []
        for dest in destinations {
            totalRepaired += (try? database.recoverOrphanedMetadata(chatID: dest.chatID)) ?? 0
        }

        // Remove orphaned staging directories not referenced by any active or retryable upload task.
        let removedStaging = cleanupOrphanedStagingDirectories()
        let usage = measureDiskUsage()

        logger.log(.info, category: .maintenance, "Completed storage maintenance", metadata: [
            "dbHealthy": "\(health.isHealthy)",
            "walFramesCheckpointed": "\(wal.checkpointedFrames)",
            "orphansRepaired": "\(totalRepaired)",
            "stagingRemoved": "\(removedStaging)"
        ])

        return MaintenanceReport(
            healthReport: health,
            walCheckpoint: wal,
            orphanedMetadataRepaired: totalRepaired,
            orphanedStagingDirectoriesRemoved: removedStaging,
            diskUsageAfter: usage,
            completedAt: Date()
        )
    }

    private func cleanupOrphanedStagingDirectories() -> Int {
        let stagingDir = appSupportRootURL.appendingPathComponent("Staging", isDirectory: true)
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: stagingDir,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return 0
        }

        let liveTasks = (try? database.fetchUploadTasks()) ?? []
        let activeIDs = Set(
            liveTasks
                .filter { !$0.status.isTerminal || $0.status == .failed }
                .map { $0.id.uuidString }
        )

        var removed = 0
        for entry in entries {
            if !activeIDs.contains(entry.lastPathComponent) {
                if (try? FileManager.default.removeItem(at: entry)) != nil {
                    removed += 1
                }
            }
        }
        return removed
    }

    private func fileSize(_ url: URL) -> Int64 {
        guard FileManager.default.fileExists(atPath: url.path),
              let values = try? url.resourceValues(forKeys: [.fileSizeKey]),
              let size = values.fileSize else {
            return 0
        }
        return Int64(size)
    }

    private func directorySize(_ url: URL) -> Int64 {
        guard let enumerator = FileManager.default.enumerator(
            at: url,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey]
        ) else {
            return 0
        }
        var total: Int64 = 0
        for case let item as URL in enumerator {
            guard let values = try? item.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  values.isRegularFile == true else { continue }
            total += Int64(values.fileSize ?? 0)
        }
        return total
    }
}
