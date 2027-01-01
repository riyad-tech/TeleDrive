import Foundation

/// Aggregated overview metrics for the TeleDrive Dashboard.
/// Clearly reports indexed file totals and never invents a Telegram account storage quota.
public struct DashboardSummary: Equatable, Sendable {
    public let totalIndexedFiles: Int
    public let totalIndexedBytes: Int64
    public let destinationCount: Int
    public let activeUploadCount: Int
    public let activeDownloadCount: Int
    public let failedUploadCount: Int
    public let failedDownloadCount: Int
    public let recentUploads: [UploadTaskRecord]
    public let recentDownloads: [DownloadTaskRecord]
    public let recentActivity: [OperationHistoryEntry]

    public var activeTransferCount: Int {
        activeUploadCount + activeDownloadCount
    }

    public var failedTransferCount: Int {
        failedUploadCount + failedDownloadCount
    }

    public var formattedIndexedSize: String {
        ByteCountFormatter.string(fromByteCount: totalIndexedBytes, countStyle: .file)
    }

    public static func build(
        files: [DriveFile],
        destinations: [StorageDestination],
        uploads: [UploadTaskRecord],
        downloads: [DownloadTaskRecord],
        activity: [OperationHistoryEntry],
        recentLimit: Int = 5
    ) -> DashboardSummary {
        let totalBytes = files.reduce(Int64(0)) { $0 + max(0, $1.size) }
        return DashboardSummary(
            totalIndexedFiles: files.count,
            totalIndexedBytes: totalBytes,
            destinationCount: destinations.count,
            activeUploadCount: uploads.filter { $0.status.isActive }.count,
            activeDownloadCount: downloads.filter { $0.status.isActive }.count,
            failedUploadCount: uploads.filter { $0.status == .failed }.count,
            failedDownloadCount: downloads.filter { $0.status == .failed }.count,
            recentUploads: Array(uploads.prefix(recentLimit)),
            recentDownloads: Array(downloads.prefix(recentLimit)),
            recentActivity: Array(activity.prefix(recentLimit))
        )
    }
}

/// Measures real bytes-per-second transfer speeds from actual byte progress samples.
/// Returns `nil` whenever speed cannot be reliably measured (never fabricates speeds).
public final class TransferMetricsTracker: @unchecked Sendable {
    private struct Sample {
        let bytes: Int64
        let timestamp: Date
    }

    private let lock = NSLock()
    private var samples: [UUID: Sample] = [:]
    private var latestRates: [UUID: Double] = [:]
    private let minimumIntervalSeconds: TimeInterval

    public init(minimumIntervalSeconds: TimeInterval = 0.5) {
        self.minimumIntervalSeconds = minimumIntervalSeconds
    }

    @discardableResult
    public func recordSample(taskID: UUID, transferredBytes: Int64, at timestamp: Date = Date()) -> Double? {
        lock.lock()
        defer { lock.unlock() }

        guard transferredBytes >= 0 else { return nil }
        guard let previous = samples[taskID] else {
            samples[taskID] = Sample(bytes: transferredBytes, timestamp: timestamp)
            return nil
        }

        let elapsed = timestamp.timeIntervalSince(previous.timestamp)
        let deltaBytes = transferredBytes - previous.bytes
        guard elapsed >= minimumIntervalSeconds, deltaBytes > 0 else {
            return latestRates[taskID]
        }

        let bytesPerSecond = Double(deltaBytes) / elapsed
        samples[taskID] = Sample(bytes: transferredBytes, timestamp: timestamp)
        latestRates[taskID] = bytesPerSecond
        return bytesPerSecond
    }

    public func bytesPerSecond(for taskID: UUID) -> Double? {
        lock.lock()
        defer { lock.unlock() }
        return latestRates[taskID]
    }

    public func formattedSpeed(for taskID: UUID) -> String? {
        guard let bps = bytesPerSecond(for: taskID), bps > 0 else { return nil }
        let formatted = ByteCountFormatter.string(fromByteCount: Int64(bps), countStyle: .file)
        return "\(formatted)/s"
    }

    public func clear(taskID: UUID) {
        lock.lock()
        defer { lock.unlock() }
        samples.removeValue(forKey: taskID)
        latestRates.removeValue(forKey: taskID)
    }

    public func clearAll() {
        lock.lock()
        defer { lock.unlock() }
        samples.removeAll()
        latestRates.removeAll()
    }
}
