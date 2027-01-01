import Foundation
import Testing
@testable import TeleDriveCore

final class InMemorySecretStore: SecretStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [String: Data] = [:]

    func save(_ data: Data, forKey key: String) throws {
        lock.lock()
        defer { lock.unlock() }
        storage[key] = data
    }

    func readData(forKey key: String) throws -> Data? {
        lock.lock()
        defer { lock.unlock() }
        return storage[key]
    }

    func delete(forKey key: String) throws {
        lock.lock()
        defer { lock.unlock() }
        storage.removeValue(forKey: key)
    }

    func deleteAll() throws {
        lock.lock()
        defer { lock.unlock() }
        storage.removeAll()
    }
}

@Suite("CredentialsStore Tests")
struct CredentialsStoreTests {
    private func makeStore() -> (CredentialsStore, InMemorySecretStore, String) {
        let suiteName = "com.riyad.TeleDrive.tests.\(UUID().uuidString)"
        let secretStore = InMemorySecretStore()
        let store = CredentialsStore(secretStore: secretStore, legacyDefaultsSuiteName: suiteName)
        return (store, secretStore, suiteName)
    }

    @Test("Valid credentials save and load")
    func validCredentialsSaveAndLoad() throws {
        let (store, _, suiteName) = makeStore()
        defer { UserDefaults.standard.removePersistentDomain(forName: suiteName) }

        let creds = try TelegramAPICredentials(apiID: 1234567, apiHash: "0123456789abcdef0123456789abcdef")
        try store.saveCredentials(creds)

        let loaded = try store.loadCredentials()
        #expect(loaded == creds)
        #expect(store.hasConfiguredAPIHash())
        #expect(store.loadAPIIDString() == "1234567")
    }

    @Test("Invalid credentials are rejected")
    func invalidCredentialsRejected() {
        #expect(throws: TeleDriveError.invalidAPICredentials) {
            _ = try TelegramAPICredentials(apiID: 0, apiHash: "0123456789abcdef0123456789abcdef")
        }
        #expect(throws: TeleDriveError.invalidAPICredentials) {
            _ = try TelegramAPICredentials(apiID: -10, apiHash: "0123456789abcdef0123456789abcdef")
        }
        #expect(throws: TeleDriveError.invalidAPICredentials) {
            _ = try TelegramAPICredentials(apiID: 12345, apiHash: "short")
        }
    }

    @Test("Legacy UserDefaults API ID migrates into Keychain")
    func legacyUserDefaultsMigration() throws {
        let (store, secretStore, suiteName) = makeStore()
        defer { UserDefaults.standard.removePersistentDomain(forName: suiteName) }

        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defaults.set("7654321", forKey: CredentialsStore.Keys.apiID)
        try secretStore.save("abcdef0123456789abcdef0123456789", forKey: CredentialsStore.Keys.apiHash)

        let loaded = try store.loadCredentials()
        #expect(loaded?.apiID == 7654321)
        #expect(loaded?.apiHash == "abcdef0123456789abcdef0123456789")
        #expect(defaults.string(forKey: CredentialsStore.Keys.apiID) == nil)
        #expect(try secretStore.readString(forKey: CredentialsStore.Keys.apiID) == "7654321")
    }

    @Test("Database encryption key generates 32 bytes, persists, and rotates on clear")
    func databaseEncryptionKeyLifecycle() throws {
        let (store, _, suiteName) = makeStore()
        defer { UserDefaults.standard.removePersistentDomain(forName: suiteName) }

        #expect(!store.hasDatabaseEncryptionKey())
        let firstKey = try store.getOrCreateDatabaseEncryptionKey()
        #expect(firstKey.count == 32)
        #expect(store.hasDatabaseEncryptionKey())

        let secondKey = try store.getOrCreateDatabaseEncryptionKey()
        #expect(firstKey == secondKey)

        try store.clearDatabaseEncryptionKey()
        #expect(!store.hasDatabaseEncryptionKey())

        let rotatedKey = try store.getOrCreateDatabaseEncryptionKey()
        #expect(rotatedKey.count == 32)
        #expect(firstKey != rotatedKey)
    }

    @Test("clearAll removes both API credentials and DB encryption key")
    func clearAllRemovesEverything() throws {
        let (store, _, suiteName) = makeStore()
        defer { UserDefaults.standard.removePersistentDomain(forName: suiteName) }

        let creds = try TelegramAPICredentials(apiID: 999999, apiHash: "fedcba9876543210fedcba9876543210")
        try store.saveCredentials(creds)
        _ = try store.getOrCreateDatabaseEncryptionKey()

        try store.clearAll()

        #expect(try store.loadCredentials() == nil)
        #expect(!store.hasDatabaseEncryptionKey())
        #expect(!store.hasConfiguredAPIHash())
    }
}
