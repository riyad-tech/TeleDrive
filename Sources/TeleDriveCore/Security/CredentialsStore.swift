import Foundation
import Security

/// Validated Telegram API application credentials from https://my.telegram.org.
public struct TelegramAPICredentials: Equatable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    public let apiID: Int
    public let apiHash: String

    public var description: String {
        "TelegramAPICredentials(apiID: \(apiID), apiHash: [REDACTED])"
    }

    public var debugDescription: String {
        description
    }

    public init(apiID: Int, apiHash: String) throws {
        let trimmedHash = apiHash.trimmingCharacters(in: .whitespacesAndNewlines)
        guard apiID > 0, !trimmedHash.isEmpty, trimmedHash.count >= 16 else {
            throw TeleDriveError.invalidAPICredentials
        }
        self.apiID = apiID
        self.apiHash = trimmedHash
    }
}

/// Manages Telegram API credentials and the TDLib database encryption key securely in Keychain.
/// Never logs or exposes raw secrets outside authorized TDLib calls.
public final class CredentialsStore: Sendable {
    public enum Keys {
        public static let apiID = "telegram.apiID"
        public static let apiHash = "telegram.apiHash"
        public static let databaseEncryptionKey = "telegram.dbEncryptionKey"
    }

    private let secretStore: any SecretStoring
    private let legacyDefaultsSuiteName: String?

    public init(
        secretStore: any SecretStoring = KeychainStore.shared,
        legacyDefaultsSuiteName: String? = nil
    ) {
        self.secretStore = secretStore
        self.legacyDefaultsSuiteName = legacyDefaultsSuiteName
    }

    private var defaults: UserDefaults {
        if let legacyDefaultsSuiteName, let suite = UserDefaults(suiteName: legacyDefaultsSuiteName) {
            return suite
        }
        return .standard
    }

    public func saveCredentials(_ credentials: TelegramAPICredentials) throws {
        try secretStore.save(String(credentials.apiID), forKey: Keys.apiID)
        try secretStore.save(credentials.apiHash, forKey: Keys.apiHash)
        // Clean up legacy plaintext UserDefaults API ID once migrated to Keychain.
        defaults.removeObject(forKey: Keys.apiID)
    }

    public func loadCredentials() throws -> TelegramAPICredentials? {
        guard let hash = try secretStore.readString(forKey: Keys.apiHash), !hash.isEmpty else {
            return nil
        }

        if let storedID = try secretStore.readString(forKey: Keys.apiID),
           let parsedID = Int(storedID), parsedID > 0 {
            return try? TelegramAPICredentials(apiID: parsedID, apiHash: hash)
        }

        // One-time migration from v0.1.0 UserDefaults storage of apiID.
        if let legacyIDString = defaults.string(forKey: Keys.apiID),
           let legacyID = Int(legacyIDString), legacyID > 0,
           let migrated = try? TelegramAPICredentials(apiID: legacyID, apiHash: hash) {
            try? saveCredentials(migrated)
            return migrated
        }

        return nil
    }

    public func hasConfiguredAPIHash() -> Bool {
        (try? secretStore.readString(forKey: Keys.apiHash))?.isEmpty == false
    }

    public func loadAPIIDString() -> String {
        if let stored = try? secretStore.readString(forKey: Keys.apiID), !stored.isEmpty {
            return stored
        }
        return defaults.string(forKey: Keys.apiID) ?? ""
    }

    /// Returns the existing 32-byte encryption key from Keychain, or generates one ONLY when
    /// `allowCreationIfMissing` is true. Prevents silently rotating a key for an existing encrypted DB.
    public func resolveDatabaseEncryptionKey(allowCreationIfMissing: Bool) throws -> Data? {
        if let existing = try secretStore.readData(forKey: Keys.databaseEncryptionKey),
           existing.count == 32 {
            return existing
        }
        guard allowCreationIfMissing else { return nil }
        return try generateAndSaveDatabaseEncryptionKey()
    }

    /// Returns the 32-byte encryption key for TDLib's local SQLite database,
    /// generating and persisting a new cryptographically secure key if none exists.
    public func getOrCreateDatabaseEncryptionKey() throws -> Data {
        if let existing = try secretStore.readData(forKey: Keys.databaseEncryptionKey),
           existing.count == 32 {
            return existing
        }
        return try generateAndSaveDatabaseEncryptionKey()
    }

    private func generateAndSaveDatabaseEncryptionKey() throws -> Data {
        var bytes = [UInt8](repeating: 0, count: 32)
        let status = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        guard status == errSecSuccess else {
            throw KeychainError.randomGenerationFailed(status)
        }
        let keyData = Data(bytes)
        try secretStore.save(keyData, forKey: Keys.databaseEncryptionKey)
        return keyData
    }

    public func hasDatabaseEncryptionKey() -> Bool {
        (try? secretStore.readData(forKey: Keys.databaseEncryptionKey))?.count == 32
    }

    public func clearDatabaseEncryptionKey() throws {
        try secretStore.delete(forKey: Keys.databaseEncryptionKey)
    }

    public func clearAPICredentials() throws {
        try secretStore.delete(forKey: Keys.apiID)
        try secretStore.delete(forKey: Keys.apiHash)
        defaults.removeObject(forKey: Keys.apiID)
    }

    public func clearAll() throws {
        try clearDatabaseEncryptionKey()
        try clearAPICredentials()
    }
}
