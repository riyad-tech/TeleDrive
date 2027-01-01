import Foundation

public enum AppTheme: String, CaseIterable, Identifiable, Codable, Sendable {
    case system = "System"
    case light = "Light"
    case dark = "Dark"

    public var id: String { rawValue }
}

/// Persists non-sensitive user preferences, favorites, pinned folders, and recently opened files locally.
public final class AppPreferencesStore: Sendable {
    public enum Keys {
        public static let theme = "teleDrive.theme"
        public static let viewMode = "teleDrive.viewMode"
        public static let sortOption = "teleDrive.sortOption"
        public static let favorites = "teleDrive.favorites"
        public static let pinnedFolders = "teleDrive.pinnedFolders"
        public static let recentlyOpened = "teleDrive.recentlyOpened"
        public static let notificationsEnabled = "teleDrive.notificationsEnabled"
        public static let showMenuBarExtra = "teleDrive.showMenuBarExtra"
        public static let trackRecentlyOpened = "teleDrive.trackRecentlyOpened"
    }

    private let suiteName: String?

    public init(suiteName: String? = nil) {
        self.suiteName = suiteName
    }

    private var defaults: UserDefaults {
        if let suiteName, let suite = UserDefaults(suiteName: suiteName) {
            return suite
        }
        return .standard
    }

    public static func fileKey(chatID: Int64, messageID: Int64) -> String {
        "\(chatID):\(messageID)"
    }

    public static func fileKey(for file: DriveFile) -> String {
        fileKey(chatID: file.chatID, messageID: file.telegramMessageID)
    }

    public var theme: AppTheme {
        get {
            guard let raw = defaults.string(forKey: Keys.theme),
                  let parsed = AppTheme(rawValue: raw) else {
                return .system
            }
            return parsed
        }
        set {
            defaults.set(newValue.rawValue, forKey: Keys.theme)
        }
    }

    public var viewModeRaw: String {
        get { defaults.string(forKey: Keys.viewMode) ?? "List" }
        set { defaults.set(newValue, forKey: Keys.viewMode) }
    }

    public var sortOptionRaw: String {
        get { defaults.string(forKey: Keys.sortOption) ?? FileSortOption.dateNewest.rawValue }
        set { defaults.set(newValue, forKey: Keys.sortOption) }
    }

    public var notificationsEnabled: Bool {
        get {
            if defaults.object(forKey: Keys.notificationsEnabled) == nil { return true }
            return defaults.bool(forKey: Keys.notificationsEnabled)
        }
        set { defaults.set(newValue, forKey: Keys.notificationsEnabled) }
    }

    public var showMenuBarExtra: Bool {
        get {
            if defaults.object(forKey: Keys.showMenuBarExtra) == nil { return true }
            return defaults.bool(forKey: Keys.showMenuBarExtra)
        }
        set { defaults.set(newValue, forKey: Keys.showMenuBarExtra) }
    }

    public var trackRecentlyOpened: Bool {
        get {
            if defaults.object(forKey: Keys.trackRecentlyOpened) == nil { return true }
            return defaults.bool(forKey: Keys.trackRecentlyOpened)
        }
        set {
            defaults.set(newValue, forKey: Keys.trackRecentlyOpened)
            if !newValue {
                defaults.removeObject(forKey: Keys.recentlyOpened)
            }
        }
    }

    public var favoriteFileKeys: Set<String> {
        get { Set(defaults.stringArray(forKey: Keys.favorites) ?? []) }
        set { defaults.set(Array(newValue).sorted(), forKey: Keys.favorites) }
    }

    public func toggleFavorite(for file: DriveFile) -> Bool {
        var current = favoriteFileKeys
        let key = Self.fileKey(for: file)
        let isNowFavorite: Bool
        if current.contains(key) {
            current.remove(key)
            isNowFavorite = false
        } else {
            current.insert(key)
            isNowFavorite = true
        }
        favoriteFileKeys = current
        return isNowFavorite
    }

    public func isFavorite(_ file: DriveFile) -> Bool {
        favoriteFileKeys.contains(Self.fileKey(for: file))
    }

    public var pinnedFolderIDs: Set<UUID> {
        get {
            let raw = defaults.stringArray(forKey: Keys.pinnedFolders) ?? []
            return Set(raw.compactMap(UUID.init(uuidString:)))
        }
        set {
            defaults.set(newValue.map(\.uuidString).sorted(), forKey: Keys.pinnedFolders)
        }
    }

    public func togglePinnedFolder(_ folderID: UUID) -> Bool {
        var current = pinnedFolderIDs
        let isPinned: Bool
        if current.contains(folderID) {
            current.remove(folderID)
            isPinned = false
        } else {
            current.insert(folderID)
            isPinned = true
        }
        pinnedFolderIDs = current
        return isPinned
    }

    public func isPinnedFolder(_ folderID: UUID) -> Bool {
        pinnedFolderIDs.contains(folderID)
    }

    public var recentlyOpenedFileKeys: [String] {
        get { defaults.stringArray(forKey: Keys.recentlyOpened) ?? [] }
        set { defaults.set(Array(newValue.prefix(25)), forKey: Keys.recentlyOpened) }
    }

    public func recordRecentlyOpened(_ file: DriveFile) {
        guard trackRecentlyOpened else { return }
        let key = Self.fileKey(for: file)
        var list = recentlyOpenedFileKeys.filter { $0 != key }
        list.insert(key, at: 0)
        recentlyOpenedFileKeys = list
    }

    public func clearQuickAccessData() {
        defaults.removeObject(forKey: Keys.favorites)
        defaults.removeObject(forKey: Keys.pinnedFolders)
        defaults.removeObject(forKey: Keys.recentlyOpened)
    }
}
