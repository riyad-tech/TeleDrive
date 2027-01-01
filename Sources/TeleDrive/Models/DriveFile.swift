import Foundation

struct DriveFile: Identifiable, Hashable {
    let id: Int64
    var name: String
    var size: Int64
    var mimeType: String
    var modifiedAt: Date
    var localURL: URL?
    var telegramMessageID: Int64?

    var formattedSize: String {
        ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
    }

    var symbol: String {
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

enum DriveSection: String, CaseIterable, Identifiable {
    case allFiles = "All Files"
    case recent = "Recent"
    case uploads = "Uploads"
    case downloads = "Downloads"
    case favorites = "Favorites"

    var id: String { rawValue }
    var icon: String {
        switch self {
        case .allFiles: "folder.fill"
        case .recent: "clock"
        case .uploads: "arrow.up.circle"
        case .downloads: "arrow.down.circle"
        case .favorites: "star"
        }
    }
}
