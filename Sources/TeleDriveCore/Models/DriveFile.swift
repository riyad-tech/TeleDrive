import Foundation

public struct DriveFile: Identifiable, Hashable, Sendable {
    /// Stable local identifier (matches `telegramMessageID` for Telegram-backed files).
    public let id: Int64
    public var chatID: Int64
    public var telegramMessageID: Int64
    public var telegramFileID: Int
    public var remoteFileID: String
    public var remoteUniqueID: String
    public var name: String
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
        self.size = size
        self.mimeType = mimeType
        self.modifiedAt = modifiedAt
        self.localURL = localURL
        self.sha256 = sha256
        self.isDuplicate = isDuplicate
    }

    public var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
    }

    public var symbol: String {
        switch mimeType {
        case let value where value.contains("pdf"): return "doc.richtext"
        case let value where value.contains("image"): return "photo"
        case let value where value.contains("video"): return "video"
        case let value where value.contains("zip") || value.contains("compressed") || value.contains("archive"): return "doc.zipper"
        case let value where value.contains("audio"): return "waveform"
        case let value where value.contains("text") || value.contains("json") || value.contains("xml"): return "doc.text"
        default: return "doc"
        }
    }
}

public enum DriveSection: String, CaseIterable, Identifiable, Sendable {
    case allFiles = "All Files"
    case recent = "Recent"
    case uploads = "Uploads"
    case downloads = "Downloads"
    case activity = "Activity"

    public var id: String { rawValue }

    public var icon: String {
        switch self {
        case .allFiles: "folder.fill"
        case .recent: "clock"
        case .uploads: "arrow.up.circle"
        case .downloads: "arrow.down.circle"
        case .activity: "list.bullet.rectangle"
        }
    }
}
