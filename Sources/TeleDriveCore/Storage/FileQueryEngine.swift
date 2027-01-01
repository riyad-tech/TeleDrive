import Foundation

public enum FileSortOption: String, CaseIterable, Identifiable, Sendable {
    case nameAscending = "Name (A–Z)"
    case nameDescending = "Name (Z–A)"
    case sizeDescending = "Size (Largest First)"
    case sizeAscending = "Size (Smallest First)"
    case dateNewest = "Date (Newest First)"
    case dateOldest = "Date (Oldest First)"
    case typeAscending = "File Type"

    public var id: String { rawValue }
}

public enum FileSearchScope: Equatable, Sendable {
    case currentFolder(chatID: Int64, folderID: UUID?)
    case currentDestination(chatID: Int64)
    case allDestinations
}

public enum FileQuickFilter: Equatable, Sendable {
    case none
    case recent(days: Int)
    case largeFiles(minBytes: Int64)
    case duplicates
}

public struct FileSearchQuery: Equatable, Sendable {
    public var text: String
    public var extensionFilter: String?
    public var typeFilter: FileTypeCategory?
    public var quickFilter: FileQuickFilter
    public var minSize: Int64?
    public var maxSize: Int64?
    public var modifiedAfter: Date?
    public var modifiedBefore: Date?
    public var sort: FileSortOption
    public var scope: FileSearchScope
    public var limit: Int?
    public var offset: Int

    public init(
        text: String = "",
        extensionFilter: String? = nil,
        typeFilter: FileTypeCategory? = nil,
        quickFilter: FileQuickFilter = .none,
        minSize: Int64? = nil,
        maxSize: Int64? = nil,
        modifiedAfter: Date? = nil,
        modifiedBefore: Date? = nil,
        sort: FileSortOption = .dateNewest,
        scope: FileSearchScope = .allDestinations,
        limit: Int? = nil,
        offset: Int = 0
    ) {
        self.text = text
        self.extensionFilter = extensionFilter
        self.typeFilter = typeFilter
        self.quickFilter = quickFilter
        self.minSize = minSize
        self.maxSize = maxSize
        self.modifiedAfter = modifiedAfter
        self.modifiedBefore = modifiedBefore
        self.sort = sort
        self.scope = scope
        self.limit = limit
        self.offset = max(0, offset)
    }
}

/// Fast SQLite-backed search, sorting, and filtering engine for TeleDrive files.
public struct FileQueryEngine: Sendable {
    private let database: StorageDatabase

    public init(database: StorageDatabase) {
        self.database = database
    }

    public func execute(_ query: FileSearchQuery, referenceDate: Date = Date()) throws -> [DriveFile] {
        var clauses: [String] = []
        var bindings: [SQLiteValue] = []

        switch query.scope {
        case .currentFolder(let chatID, let folderID):
            clauses.append("chat_id = ?")
            bindings.append(.integer(chatID))
            if let folderID {
                clauses.append("folder_id = ?")
                bindings.append(.text(folderID.uuidString))
            } else {
                clauses.append("folder_id IS NULL")
            }
        case .currentDestination(let chatID):
            clauses.append("chat_id = ?")
            bindings.append(.integer(chatID))
        case .allDestinations:
            break
        }

        let trimmedText = query.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedText.isEmpty {
            let pattern = "%\(trimmedText)%"
            clauses.append("(name LIKE ? COLLATE NOCASE OR COALESCE(display_name, '') LIKE ? COLLATE NOCASE OR mime_type LIKE ? COLLATE NOCASE)")
            bindings.append(.text(pattern))
            bindings.append(.text(pattern))
            bindings.append(.text(pattern))
        }

        if let minSize = query.minSize {
            clauses.append("size >= ?")
            bindings.append(.integer(minSize))
        }
        if let maxSize = query.maxSize {
            clauses.append("size <= ?")
            bindings.append(.integer(maxSize))
        }
        if let after = query.modifiedAfter {
            clauses.append("modified_at >= ?")
            bindings.append(.real(after.timeIntervalSince1970))
        }
        if let before = query.modifiedBefore {
            clauses.append("modified_at <= ?")
            bindings.append(.real(before.timeIntervalSince1970))
        }

        switch query.quickFilter {
        case .none:
            break
        case .recent(let days):
            let cutoff = referenceDate.addingTimeInterval(-Double(days) * 86_400)
            clauses.append("modified_at >= ?")
            bindings.append(.real(cutoff.timeIntervalSince1970))
        case .largeFiles(let minBytes):
            clauses.append("size >= ?")
            bindings.append(.integer(minBytes))
        case .duplicates:
            clauses.append("is_duplicate = 1")
        }

        let whereSQL = clauses.isEmpty ? "" : "WHERE " + clauses.joined(separator: " AND ")
        let orderSQL: String
        switch query.sort {
        case .nameAscending:
            orderSQL = "ORDER BY LOWER(COALESCE(NULLIF(display_name, ''), name)) ASC, telegram_message_id DESC"
        case .nameDescending:
            orderSQL = "ORDER BY LOWER(COALESCE(NULLIF(display_name, ''), name)) DESC, telegram_message_id DESC"
        case .sizeDescending:
            orderSQL = "ORDER BY size DESC, modified_at DESC"
        case .sizeAscending:
            orderSQL = "ORDER BY size ASC, modified_at DESC"
        case .dateNewest:
            orderSQL = "ORDER BY modified_at DESC, telegram_message_id DESC"
        case .dateOldest:
            orderSQL = "ORDER BY modified_at ASC, telegram_message_id ASC"
        case .typeAscending:
            orderSQL = "ORDER BY LOWER(mime_type) ASC, LOWER(COALESCE(NULLIF(display_name, ''), name)) ASC"
        }

        let paginationSQL: String
        if let limit = query.limit, limit > 0, query.extensionFilter == nil, query.typeFilter == nil {
            paginationSQL = " LIMIT ? OFFSET ?"
            bindings.append(.integer(Int64(limit)))
            bindings.append(.integer(Int64(query.offset)))
        } else {
            paginationSQL = ""
        }

        var results = try database.queryFiles(whereSQL: whereSQL, orderSQL: orderSQL + paginationSQL, bindings: bindings)

        // Apply extension & semantic type category filters cleanly in Swift.
        if let ext = query.extensionFilter?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !ext.isEmpty {
            let normalizedExt = ext.hasPrefix(".") ? String(ext.dropFirst()) : ext
            results = results.filter { $0.fileExtension == normalizedExt }
        }
        if let typeFilter = query.typeFilter {
            results = results.filter { $0.fileCategory == typeFilter }
        }

        if let limit = query.limit, limit > 0, (query.extensionFilter != nil || query.typeFilter != nil) {
            let start = min(query.offset, results.count)
            let end = min(start + limit, results.count)
            results = Array(results[start..<end])
        }

        return results
    }
}
