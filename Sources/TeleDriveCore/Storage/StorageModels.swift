import CryptoKit
import Foundation
import UniformTypeIdentifiers

public enum StorageDestinationKind: String, Codable, Sendable {
    case savedMessages = "saved_messages"
    case privateChannel = "private_channel"
}

public struct StorageDestination: Identifiable, Equatable, Hashable, Codable, Sendable {
    public var id: Int64 { chatID }
    public let chatID: Int64
    public let title: String
    public let kind: StorageDestinationKind
    public let isDefault: Bool

    public init(chatID: Int64, title: String, kind: StorageDestinationKind, isDefault: Bool) {
        self.chatID = chatID
        self.title = title
        self.kind = kind
        self.isDefault = isDefault
    }
}

public enum TransferStatus: String, Codable, Equatable, Sendable {
    case queued
    case inProgress = "in_progress"
    case pausedForNetwork = "paused_for_network"
    case completed
    case failed
    case cancelled

    public var isTerminal: Bool {
        self == .completed || self == .failed || self == .cancelled
    }

    public var isActive: Bool {
        self == .queued || self == .inProgress || self == .pausedForNetwork
    }

    public var displayLabel: String {
        switch self {
        case .queued: return "Queued"
        case .inProgress: return "In Progress"
        case .pausedForNetwork: return "Waiting for Network"
        case .completed: return "Completed"
        case .failed: return "Failed"
        case .cancelled: return "Cancelled"
        }
    }
}

public struct UploadTaskRecord: Identifiable, Equatable, Sendable {
    public let id: UUID
    public var chatID: Int64
    public var sourcePath: String
    public var stagedPath: String?
    public var fileName: String
    public var fileSize: Int64
    public var mimeType: String
    public var sha256: String?
    public var status: TransferStatus
    public var bytesUploaded: Int64
    public var telegramTemporaryMessageID: Int64?
    public var telegramMessageID: Int64?
    public var telegramFileID: Int?
    public var remoteUniqueID: String?
    public var attemptCount: Int
    public var lastError: String?
    public var targetFolderID: UUID?
    public var batchID: UUID?
    public var batchTitle: String?
    public var relativePath: String?
    public let createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        chatID: Int64,
        sourcePath: String,
        stagedPath: String? = nil,
        fileName: String,
        fileSize: Int64,
        mimeType: String,
        sha256: String? = nil,
        status: TransferStatus = .queued,
        bytesUploaded: Int64 = 0,
        telegramTemporaryMessageID: Int64? = nil,
        telegramMessageID: Int64? = nil,
        telegramFileID: Int? = nil,
        remoteUniqueID: String? = nil,
        attemptCount: Int = 0,
        lastError: String? = nil,
        targetFolderID: UUID? = nil,
        batchID: UUID? = nil,
        batchTitle: String? = nil,
        relativePath: String? = nil,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.chatID = chatID
        self.sourcePath = sourcePath
        self.stagedPath = stagedPath
        self.fileName = fileName
        self.fileSize = fileSize
        self.mimeType = mimeType
        self.sha256 = sha256
        self.status = status
        self.bytesUploaded = bytesUploaded
        self.telegramTemporaryMessageID = telegramTemporaryMessageID
        self.telegramMessageID = telegramMessageID
        self.telegramFileID = telegramFileID
        self.remoteUniqueID = remoteUniqueID
        self.attemptCount = attemptCount
        self.lastError = lastError
        self.targetFolderID = targetFolderID
        self.batchID = batchID
        self.batchTitle = batchTitle
        self.relativePath = relativePath
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    public var progress: Double {
        guard fileSize > 0 else { return status == .completed ? 1.0 : 0.0 }
        return min(1.0, max(0.0, Double(bytesUploaded) / Double(fileSize)))
    }
}

public struct DownloadTaskRecord: Identifiable, Equatable, Sendable {
    public let id: UUID
    public var chatID: Int64
    public var telegramMessageID: Int64
    public var telegramFileID: Int
    public var fileName: String
    public var fileSize: Int64
    public var destinationPath: String
    public var status: TransferStatus
    public var bytesDownloaded: Int64
    public var expectedSHA256: String?
    public var attemptCount: Int
    public var lastError: String?
    public let createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        chatID: Int64,
        telegramMessageID: Int64,
        telegramFileID: Int,
        fileName: String,
        fileSize: Int64,
        destinationPath: String,
        status: TransferStatus = .queued,
        bytesDownloaded: Int64 = 0,
        expectedSHA256: String? = nil,
        attemptCount: Int = 0,
        lastError: String? = nil,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.chatID = chatID
        self.telegramMessageID = telegramMessageID
        self.telegramFileID = telegramFileID
        self.fileName = fileName
        self.fileSize = fileSize
        self.destinationPath = destinationPath
        self.status = status
        self.bytesDownloaded = bytesDownloaded
        self.expectedSHA256 = expectedSHA256
        self.attemptCount = attemptCount
        self.lastError = lastError
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    public var progress: Double {
        guard fileSize > 0 else { return status == .completed ? 1.0 : 0.0 }
        return min(1.0, max(0.0, Double(bytesDownloaded) / Double(fileSize)))
    }
}

public struct SyncCheckpoint: Equatable, Sendable {
    public let chatID: Int64
    public var newestMessageID: Int64
    public var oldestMessageID: Int64
    public var hasReachedBeginning: Bool
    public var lastSyncedAt: Date

    public init(
        chatID: Int64,
        newestMessageID: Int64 = 0,
        oldestMessageID: Int64 = 0,
        hasReachedBeginning: Bool = false,
        lastSyncedAt: Date = Date()
    ) {
        self.chatID = chatID
        self.newestMessageID = newestMessageID
        self.oldestMessageID = oldestMessageID
        self.hasReachedBeginning = hasReachedBeginning
        self.lastSyncedAt = lastSyncedAt
    }
}

public enum OperationKind: String, Codable, Sendable {
    case upload
    case download
    case sync
    case delete
}

public struct OperationHistoryEntry: Identifiable, Equatable, Sendable {
    public let id: UUID
    public let kind: OperationKind
    public let title: String
    public let detail: String
    public let succeeded: Bool
    public let timestamp: Date

    public init(
        id: UUID = UUID(),
        kind: OperationKind,
        title: String,
        detail: String,
        succeeded: Bool,
        timestamp: Date = Date()
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.detail = detail
        self.succeeded = succeeded
        self.timestamp = timestamp
    }
}

public struct ExtractedFileMetadata: Equatable, Sendable {
    public let fileName: String
    public let fileSize: Int64
    public let mimeType: String
    public let sha256: String
    public let modifiedAt: Date

    public init(fileName: String, fileSize: Int64, mimeType: String, sha256: String, modifiedAt: Date) {
        self.fileName = fileName
        self.fileSize = fileSize
        self.mimeType = mimeType
        self.sha256 = sha256
        self.modifiedAt = modifiedAt
    }
}

/// Validates file URLs and extracts metadata + streaming SHA-256 without loading large files into RAM.
public enum FileMetadataExtractor {
    /// Standard Telegram file upload limit (2 GiB).
    public static let standardTelegramMaxBytes: Int64 = 2 * 1024 * 1024 * 1024
    /// Telegram Premium file upload limit (4 GiB).
    public static let premiumTelegramMaxBytes: Int64 = 4 * 1024 * 1024 * 1024

    public static func maxAllowedBytes(isPremium: Bool) -> Int64 {
        isPremium ? premiumTelegramMaxBytes : standardTelegramMaxBytes
    }

    public static func extract(
        from url: URL,
        isPremium: Bool = false,
        computeChecksum: Bool = true
    ) throws -> ExtractedFileMetadata {
        guard url.isFileURL else {
            throw TeleDriveError.invalidFileURL(url.absoluteString)
        }
        let standardized = url.standardizedFileURL
        try FileSecurityGuard.assertNotSymbolicLink(at: standardized)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: standardized.path, isDirectory: &isDirectory) else {
            throw TeleDriveError.fileNotFound(standardized.lastPathComponent)
        }
        guard !isDirectory.boolValue else {
            throw TeleDriveError.directoryUploadUnsupported(standardized.lastPathComponent)
        }
        guard FileManager.default.isReadableFile(atPath: standardized.path) else {
            throw TeleDriveError.fileNotReadable(standardized.lastPathComponent)
        }

        let values = try standardized.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        let size = Int64(values.fileSize ?? 0)
        guard size > 0 else {
            throw TeleDriveError.emptyFileUnsupported(standardized.lastPathComponent)
        }

        let limit = maxAllowedBytes(isPremium: isPremium)
        guard size <= limit else {
            throw TeleDriveError.fileExceedsTelegramLimit(
                fileName: standardized.lastPathComponent,
                size: size,
                limit: limit
            )
        }

        let mimeType = resolveMIMEType(for: standardized)

        let hash = computeChecksum ? try computeStreamingSHA256(for: standardized) : ""
        let modifiedAt = values.contentModificationDate ?? Date()

        return ExtractedFileMetadata(
            fileName: standardized.lastPathComponent,
            fileSize: size,
            mimeType: mimeType,
            sha256: hash,
            modifiedAt: modifiedAt
        )
    }

    private static let fallbackMIMETypes: [String: String] = [
        "txt": "text/plain",
        "md": "text/markdown",
        "json": "application/json",
        "xml": "application/xml",
        "csv": "text/csv",
        "html": "text/html",
        "pdf": "application/pdf",
        "png": "image/png",
        "jpg": "image/jpeg",
        "jpeg": "image/jpeg",
        "gif": "image/gif",
        "webp": "image/webp",
        "heic": "image/heic",
        "mp4": "video/mp4",
        "mov": "video/quicktime",
        "mkv": "video/x-matroska",
        "mp3": "audio/mpeg",
        "m4a": "audio/mp4",
        "wav": "audio/wav",
        "zip": "application/zip",
        "gz": "application/gzip",
        "tar": "application/x-tar",
        "dmg": "application/x-apple-diskimage"
    ]

    public static func resolveMIMEType(for url: URL) -> String {
        let ext = url.pathExtension.lowercased()
        if !ext.isEmpty,
           let extType = UTType(filenameExtension: ext),
           let preferred = extType.preferredMIMEType {
            return preferred
        }
        if let utType = (try? url.resourceValues(forKeys: [.contentTypeKey]))?.contentType,
           let preferred = utType.preferredMIMEType {
            return preferred
        }
        if let fallback = fallbackMIMETypes[ext] {
            return fallback
        }
        return "application/octet-stream"
    }

    /// Streams file in 1 MiB chunks so multi-gigabyte files use constant ~1 MiB memory.
    public static func computeStreamingSHA256(for url: URL, chunkSize: Int = 1_048_576) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        while autoreleasepool(invoking: {
            let chunk = try? handle.read(upToCount: chunkSize)
            if let chunk, !chunk.isEmpty {
                hasher.update(data: chunk)
                return true
            }
            return false
        }) {}
        let digest = hasher.finalize()
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    /// Produces a collision-safe destination URL in a target directory (e.g. `report (2).pdf`).
    public static func uniqueDestinationURL(in directory: URL, preferredFileName: String) -> URL {
        let safeName = FileSecurityGuard.sanitizeFilename(preferredFileName)
        let initial = directory.appendingPathComponent(safeName)
        if !FileManager.default.fileExists(atPath: initial.path) {
            return initial
        }

        let base = initial.deletingPathExtension().lastPathComponent
        let ext = initial.pathExtension
        var index = 2
        while true {
            let candidateName = ext.isEmpty ? "\(base) (\(index))" : "\(base) (\(index)).\(ext)"
            let candidate = directory.appendingPathComponent(candidateName)
            if !FileManager.default.fileExists(atPath: candidate.path) {
                return candidate
            }
            index += 1
        }
    }
}
