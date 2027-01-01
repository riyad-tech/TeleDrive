import Foundation

/// Exponential backoff policy with bounded jitter and Telegram `FLOOD_WAIT` override.
public struct RetryPolicy: Equatable, Sendable {
    public let maxAttempts: Int
    public let baseDelaySeconds: TimeInterval
    public let maxDelaySeconds: TimeInterval
    public let jitterFraction: Double

    public init(
        maxAttempts: Int = 4,
        baseDelaySeconds: TimeInterval = 2.0,
        maxDelaySeconds: TimeInterval = 60.0,
        jitterFraction: Double = 0.25
    ) {
        self.maxAttempts = max(1, maxAttempts)
        self.baseDelaySeconds = max(0.1, baseDelaySeconds)
        self.maxDelaySeconds = max(baseDelaySeconds, maxDelaySeconds)
        self.jitterFraction = min(1.0, max(0.0, jitterFraction))
    }

    public func canRetry(attempt: Int) -> Bool {
        attempt < maxAttempts
    }

    /// Computes delay for a 1-based attempt number. `randomUnit` in `[0, 1]` allows deterministic testing.
    public func delay(
        forAttempt attempt: Int,
        rateLimitSeconds: Int? = nil,
        randomUnit: Double = Double.random(in: 0...1)
    ) -> TimeInterval {
        if let rateLimitSeconds, rateLimitSeconds > 0 {
            let clamped = min(TimeInterval(rateLimitSeconds), maxDelaySeconds)
            let jitter = clamped * jitterFraction * randomUnit
            return clamped + jitter
        }
        let exponent = max(0, attempt - 1)
        let raw = baseDelaySeconds * pow(2.0, Double(exponent))
        let capped = min(raw, maxDelaySeconds)
        let jitter = capped * jitterFraction * randomUnit
        return capped + jitter
    }
}

public enum TransferErrorClassification: Equatable, Sendable {
    case recoverable
    case rateLimited(seconds: Int)
    case permanent
}

public enum TransferErrorClassifier {
    public static func classify(_ error: TeleDriveError) -> TransferErrorClassification {
        switch error {
        case .rateLimited(let seconds):
            return .rateLimited(seconds: seconds)
        case .tdlibError(let code, let message):
            if let wait = TeleDriveError.floodWaitSeconds(from: message) {
                return .rateLimited(seconds: wait)
            }
            // 5xx, network timeout, or transient connection codes are recoverable.
            if code >= 500 || code == 408 || code == -1 {
                return .recoverable
            }
            let upper = message.uppercased()
            if upper.contains("TIMEOUT") || upper.contains("NETWORK") || upper.contains("CONNECTION") || upper.contains("RETRY") {
                return .recoverable
            }
            return .permanent
        case .notConnected, .databaseError:
            return .recoverable
        case .invalidFileURL,
             .fileNotFound,
             .fileNotReadable,
             .directoryUploadUnsupported,
             .emptyFileUnsupported,
             .fileExceedsTelegramLimit,
             .fileIntegrityMismatch,
             .remoteFileUnavailable,
             .transferCancelled,
             .missingAPIConfiguration,
             .invalidAPICredentials,
             .invalidPhoneNumber,
             .invalidVerificationCode,
             .emptyPassword,
             .invalidAuthState,
             .databaseEncryptionKeyMismatch,
             .transferLayerNotConfigured,
             .storageDirectoryFailed,
             .invalidFolderName,
             .folderNotFound,
             .deletionConfirmationRequired,
             .cannotRemoveSavedMessages,
             .previewFileTooLarge,
             .insufficientDiskSpace,
             .databaseCorrupted,
             .incompatibleBackupVersion,
             .unsafeFilePath,
             .symlinkNotAllowed,
             .unauthorizedDestination:
            return .permanent
        }
    }
}

/// Validates available disk capacity before staging uploads or exporting downloads.
public enum DiskSpaceValidator {
    /// Minimum headroom preserved above the required file size (50 MiB).
    public static let defaultSafetyMarginBytes: Int64 = 50 * 1024 * 1024

    public static func availableBytes(at directoryURL: URL) -> Int64? {
        let probeURL = directoryURL.isFileURL ? directoryURL : URL(fileURLWithPath: NSHomeDirectory())
        var target = probeURL
        while !FileManager.default.fileExists(atPath: target.path) && target.path != "/" {
            target = target.deletingLastPathComponent()
        }
        if let values = try? target.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]),
           let capacity = values.volumeAvailableCapacityForImportantUsage,
           capacity > 0 {
            return capacity
        }
        if let attrs = try? FileManager.default.attributesOfFileSystem(forPath: target.path),
           let free = attrs[.systemFreeSize] as? Int64,
           free > 0 {
            return free
        }
        return nil
    }

    public static func validateSpace(
        requiredBytes: Int64,
        at directoryURL: URL,
        safetyMarginBytes: Int64 = defaultSafetyMarginBytes
    ) throws {
        guard requiredBytes > 0 else { return }
        guard let available = availableBytes(at: directoryURL) else { return }
        let needed = requiredBytes + max(0, safetyMarginBytes)
        if available < needed {
            throw TeleDriveError.insufficientDiskSpace(required: needed, available: available)
        }
    }
}
