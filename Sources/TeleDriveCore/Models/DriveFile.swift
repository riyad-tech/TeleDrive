import Foundation

public struct DriveFile: Identifiable, Hashable, Sendable {
    /// Stable local identifier (matches `telegramMessageID` for Telegram-backed files).
    public let id: Int64
    public var chatID: Int64
    public var telegramMessageID: Int64
    public var telegramFileID: Int
    public var remoteFileID: String
    public var remoteUniqueID: String
    /// Original document filename reported by Telegram.
    public var name: String
    /// Optional local display name override (does not rename the remote Telegram document).
    public var displayName: String?
    /// Virtual folder ID in local SQLite metadata (`nil` = destination root).
    public var folderID: UUID?
    public var size: Int64
    public var mimeType: String
    public var modifiedAt: Date
    public var localURL: URL?
    public var sha256: String?
    public var isDuplicate: Bool

    public init(
        id: Int64,
        chatID: Int64 = 0,
        telegramMessageID: Int64? = nil,
        telegramFileID: Int = 0,
        remoteFileID: String = "",
        remoteUniqueID: String = "",
        name: String,
        displayName: String? = nil,
        folderID: UUID? = nil,
        size: Int64,
        mimeType: String,
        modifiedAt: Date,
        localURL: URL? = nil,
        sha256: String? = nil,
        isDuplicate: Bool = false
    ) {
        self.id = id
        self.chatID = chatID
        self.telegramMessageID = telegramMessageID ?? id
        self.telegramFileID = telegramFileID
        self.remoteFileID = remoteFileID
        self.remoteUniqueID = remoteUniqueID
        self.name = name
        self.displayName = displayName
        self.folderID = folderID
        self.size = size
        self.mimeType = mimeType
        self.modifiedAt = modifiedAt
        self.localURL = localURL
        self.sha256 = sha256
        self.isDuplicate = isDuplicate
    }

    /// Name shown in the UI: local display name if renamed locally, otherwise Telegram's original filename.
    public var effectiveName: String {
        if let displayName {
            let trimmed = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
        }
        return name
    }

    public var fileExtension: String {
        URL(fileURLWithPath: effectiveName).pathExtension.lowercased()
    }

    public var fileCategory: FileTypeCategory {
        FileTypeCategory.classify(mimeType: mimeType, fileExtension: fileExtension)
    }

    public var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
    }

    public var symbol: String {
        switch fileCategory {
        case .documents: return mimeType.contains("pdf") ? "doc.richtext" : "doc.text"
        case .images: return "photo"
        case .videos: return "video"
        case .audio: return "waveform"
        case .archives: return "doc.zipper"
        case .other: return "doc"
        }
    }
}

public enum FileTypeCategory: String, CaseIterable, Identifiable, Codable, Sendable {
    case documents = "Documents"
    case images = "Images"
    case videos = "Videos"
    case audio = "Audio"
    case archives = "Archives"
    case other = "Other"

    public var id: String { rawValue }

    public static func classify(mimeType: String, fileExtension: String) -> FileTypeCategory {
        let lowerMime = mimeType.lowercased()
        let ext = fileExtension.lowercased()

        if lowerMime.hasPrefix("image/") || ["png", "jpg", "jpeg", "gif", "webp", "heic", "tiff", "svg"].contains(ext) {
            return .images
        }
        if lowerMime.hasPrefix("video/") || ["mp4", "mov", "mkv", "avi", "webm", "m4v"].contains(ext) {
            return .videos
        }
        if lowerMime.hasPrefix("audio/") || ["mp3", "m4a", "wav", "flac", "aac", "ogg"].contains(ext) {
            return .audio
        }
        if lowerMime.contains("zip") || lowerMime.contains("compressed") || lowerMime.contains("tar") || lowerMime.contains("archive") || ["zip", "gz", "tar", "rar", "7z", "dmg"].contains(ext) {
            return .archives
        }
        if lowerMime.contains("pdf") || lowerMime.hasPrefix("text/") || lowerMime.contains("json") || lowerMime.contains("xml") || lowerMime.contains("word") || lowerMime.contains("spreadsheet") || lowerMime.contains("presentation") || ["pdf", "txt", "md", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "csv", "json", "swift", "py", "js"].contains(ext) {
            return .documents
        }
        return .other
    }
}

public struct VirtualFolder: Identifiable, Hashable, Codable, Sendable {
    public let id: UUID
    public let chatID: Int64
    public var parentID: UUID?
    public var name: String
    public let createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        chatID: Int64,
        parentID: UUID? = nil,
        name: String,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.chatID = chatID
        self.parentID = parentID
        self.name = name
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

public enum DriveSection: String, CaseIterable, Identifiable, Sendable {
    case dashboard = "Overview"
    case allFiles = "All Files"
    case recent = "Recent"
    case favorites = "Favorites"
    case largeFiles = "Large Files"
    case duplicates = "Duplicates"
    case transfers = "Transfer Center"
    case activity = "Activity"

    public var id: String { rawValue }

    public var icon: String {
        switch self {
        case .dashboard: "square.grid.2x2"
        case .allFiles: "folder.fill"
        case .recent: "clock"
        case .favorites: "star"
        case .largeFiles: "externaldrive.fill"
        case .duplicates: "doc.on.doc"
        case .transfers: "arrow.up.arrow.down.circle"
        case .activity: "list.bullet.rectangle"
        }
    }
}
