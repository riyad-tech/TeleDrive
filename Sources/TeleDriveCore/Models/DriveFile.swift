import Foundation

public struct DriveFile: Identifiable, Hashable, Sendable {
    public let id: Int64
    public var name: String
    public var size: Int64
    public var mimeType: String
    public var modifiedAt: Date
    public var localURL: URL?
    public var telegramMessageID: Int64?

    public init(
        id: Int64,
        name: String,
        size: Int64,
        mimeType: String,
        modifiedAt: Date,
        localURL: URL? = nil,
        telegramMessageID: Int64? = nil
    ) {
        self.id = id
        self.name = name
        self.size = size
        self.mimeType = mimeType
        self.modifiedAt = modifiedAt
        self.localURL = localURL
        self.telegramMessageID = telegramMessageID
    }

    public var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
    }

    public var symbol: String {
        switch mimeType {
        case let value where value.contains("pdf"): return "doc.richtext"
        case let value where value.contains("image"): return "photo"
        case let value where value.contains("video"): return "video"
        case let value where value.contains("zip") || value.contains("compressed"): return "doc.zipper"
        case let value where value.contains("audio"): return "waveform"
        default: return "doc"
        }
    }
}

public enum DriveSection: String, CaseIterable, Identifiable, Sendable {
    case allFiles = "All Files"
    case recent = "Recent"
    case uploads = "Uploads"
    case downloads = "Downloads"
    case favorites = "Favorites"

    public var id: String { rawValue }

    public var icon: String {
        switch self {
        case .allFiles: "folder.fill"
        case .recent: "clock"
        case .uploads: "arrow.up.circle"
        case .downloads: "arrow.down.circle"
        case .favorites: "star"
        }
    }
}
