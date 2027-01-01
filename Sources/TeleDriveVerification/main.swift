import Foundation
import TDLibKit
import TeleDriveCore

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

struct TestFailure: Swift.Error, CustomStringConvertible {
    let description: String
}

func assertEqual<T: Equatable>(_ lhs: T, _ rhs: T, _ message: String = "", file: String = #fileID, line: Int = #line) throws {
    if lhs != rhs {
        throw TestFailure(description: "\(file):\(line) Expected \(lhs) == \(rhs) \(message)")
    }
}

func assertTrue(_ condition: Bool, _ message: String = "", file: String = #fileID, line: Int = #line) throws {
    if !condition {
        throw TestFailure(description: "\(file):\(line) Expected true \(message)")
    }
}

func assertThrows<E: Swift.Error & Equatable>(_ expected: E, _ block: () throws -> Void, file: String = #fileID, line: Int = #line) throws {
    do {
        try block()
        throw TestFailure(description: "\(file):\(line) Expected error \(expected) but succeeded")
    } catch let actual as E {
        if actual != expected {
            throw TestFailure(description: "\(file):\(line) Expected \(expected), got \(actual)")
        }
    }
}

@MainActor
func assertThrowsAsync<E: Swift.Error & Equatable>(_ expected: E, _ block: @MainActor () async throws -> Void, file: String = #fileID, line: Int = #line) async throws {
    do {
        try await block()
        throw TestFailure(description: "\(file):\(line) Expected error \(expected) but succeeded")
    } catch let actual as E {
        if actual != expected {
            throw TestFailure(description: "\(file):\(line) Expected \(expected), got \(actual)")
        }
    }
}

@main
struct TeleDriveVerificationRunner {
    static func main() async {
        var passed = 0
        var failed = 0

        func run(_ name: String, _ test: @MainActor () async throws -> Void) async {
            do {
                try await test()
                print("PASS: \(name)")
                passed += 1
            } catch {
                print("FAIL: \(name) -> \(error)")
                failed += 1
            }
        }

        // MARK: - CredentialsStore Tests

        await run("CredentialsStore: valid credentials save and load") {
            let suite = "com.riyad.TeleDrive.verify.\(UUID().uuidString)"
            defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
            let store = CredentialsStore(secretStore: InMemorySecretStore(), legacyDefaultsSuiteName: suite)
            let creds = try TelegramAPICredentials(apiID: 1234567, apiHash: "0123456789abcdef0123456789abcdef")
            try store.saveCredentials(creds)
            try assertEqual(try store.loadCredentials(), creds)
            try assertTrue(store.hasConfiguredAPIHash())
            try assertEqual(store.loadAPIIDString(), "1234567")
        }

        await run("CredentialsStore: invalid credentials rejected") {
            try assertThrows(TeleDriveError.invalidAPICredentials) {
                _ = try TelegramAPICredentials(apiID: 0, apiHash: "0123456789abcdef0123456789abcdef")
            }
            try assertThrows(TeleDriveError.invalidAPICredentials) {
                _ = try TelegramAPICredentials(apiID: -10, apiHash: "0123456789abcdef0123456789abcdef")
            }
            try assertThrows(TeleDriveError.invalidAPICredentials) {
                _ = try TelegramAPICredentials(apiID: 12345, apiHash: "short")
            }
        }

        await run("CredentialsStore: legacy UserDefaults API ID migration") {
            let suite = "com.riyad.TeleDrive.verify.\(UUID().uuidString)"
            defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
            let secretStore = InMemorySecretStore()
            let store = CredentialsStore(secretStore: secretStore, legacyDefaultsSuiteName: suite)
            let defaults = UserDefaults(suiteName: suite)!
            defaults.set("7654321", forKey: CredentialsStore.Keys.apiID)
            try secretStore.save("abcdef0123456789abcdef0123456789", forKey: CredentialsStore.Keys.apiHash)

            let loaded = try store.loadCredentials()
            try assertEqual(loaded?.apiID, 7654321)
            try assertEqual(loaded?.apiHash, "abcdef0123456789abcdef0123456789")
            try assertTrue(defaults.string(forKey: CredentialsStore.Keys.apiID) == nil)
            try assertEqual(try secretStore.readString(forKey: CredentialsStore.Keys.apiID), "7654321")
        }

        await run("CredentialsStore: 32-byte DB encryption key generation, persistence, and rotation") {
            let suite = "com.riyad.TeleDrive.verify.\(UUID().uuidString)"
            defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
            let store = CredentialsStore(secretStore: InMemorySecretStore(), legacyDefaultsSuiteName: suite)
            try assertTrue(!store.hasDatabaseEncryptionKey())
            let key1 = try store.getOrCreateDatabaseEncryptionKey()
            try assertEqual(key1.count, 32)
            try assertTrue(store.hasDatabaseEncryptionKey())
            let key2 = try store.getOrCreateDatabaseEncryptionKey()
            try assertEqual(key1, key2)
            try store.clearDatabaseEncryptionKey()
            try assertTrue(!store.hasDatabaseEncryptionKey())
            let key3 = try store.getOrCreateDatabaseEncryptionKey()
            try assertEqual(key3.count, 32)
            try assertTrue(key1 != key3)
        }

        await run("CredentialsStore: clearAll removes credentials and encryption key") {
            let suite = "com.riyad.TeleDrive.verify.\(UUID().uuidString)"
            defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
            let store = CredentialsStore(secretStore: InMemorySecretStore(), legacyDefaultsSuiteName: suite)
            try store.saveCredentials(try TelegramAPICredentials(apiID: 999999, apiHash: "fedcba9876543210fedcba9876543210"))
            _ = try store.getOrCreateDatabaseEncryptionKey()
            try store.clearAll()
            try assertTrue(try store.loadCredentials() == nil)
            try assertTrue(!store.hasDatabaseEncryptionKey())
            try assertTrue(!store.hasConfiguredAPIHash())
        }

        // MARK: - Auth Models & Error Mapping Tests

        await run("PhoneNumberValidator: normalizes valid E.164 numbers") {
            try assertEqual(try PhoneNumberValidator.normalize("+1 (415) 555-0100"), "+14155550100")
            try assertEqual(try PhoneNumberValidator.normalize("8801712345678"), "+8801712345678")
            try assertEqual(try PhoneNumberValidator.normalize("  +44 20 7946 0958  "), "+442079460958")
        }

        await run("PhoneNumberValidator: rejects invalid phone numbers") {
            try assertThrows(TeleDriveError.invalidPhoneNumber) { _ = try PhoneNumberValidator.normalize("123") }
            try assertThrows(TeleDriveError.invalidPhoneNumber) { _ = try PhoneNumberValidator.normalize("abc") }
            try assertThrows(TeleDriveError.invalidPhoneNumber) { _ = try PhoneNumberValidator.normalize("+1234567890123456789") }
        }

        await run("TeleDriveError: maps TDLib errors accurately") {
            try assertTrue(TeleDriveError.from(TDLibKit.Error(code: 400, message: "PHONE_NUMBER_INVALID")).localizedDescription.contains("country code"))
            try assertTrue(TeleDriveError.from(TDLibKit.Error(code: 400, message: "PHONE_CODE_INVALID")).localizedDescription.contains("incorrect"))
            try assertTrue(TeleDriveError.from(TDLibKit.Error(code: 400, message: "PHONE_CODE_EXPIRED")).localizedDescription.contains("expired"))
            try assertTrue(TeleDriveError.from(TDLibKit.Error(code: 400, message: "PASSWORD_HASH_INVALID")).localizedDescription.contains("Two-Step Verification"))
            try assertTrue(TeleDriveError.from(TDLibKit.Error(code: 429, message: "FLOOD_WAIT_42")).localizedDescription.contains("42 seconds"))
            try assertEqual(TeleDriveError.from(TDLibKit.Error(code: 401, message: "Wrong database encryption key")), .databaseEncryptionKeyMismatch)
            try assertTrue(!TeleDriveError.from(TDLibKit.Error(code: 406, message: "INTERNAL_SECRET")).localizedDescription.contains("INTERNAL_SECRET"))
        }

        await run("TelegramUserProfile: display name and handle fallbacks") {
            let full = TelegramUserProfile(id: 1, firstName: "Ada", lastName: "Lovelace", username: "ada", phoneNumber: "14155550100", isPremium: true)
            try assertEqual(full.displayName, "Ada Lovelace")
            try assertEqual(full.formattedHandle, "@ada")
            let usernameOnly = TelegramUserProfile(id: 2, firstName: "", lastName: "", username: "teleuser", phoneNumber: "14155550100", isPremium: false)
            try assertEqual(usernameOnly.displayName, "@teleuser")
            let phoneOnly = TelegramUserProfile(id: 3, firstName: "", lastName: "", username: nil, phoneNumber: "14155550100", isPremium: false)
            try assertEqual(phoneOnly.displayName, "+14155550100")
            try assertTrue(phoneOnly.formattedHandle == nil)
        }

        await run("TelegramConnectionState: maps all TDLib connection states") {
            try assertEqual(TelegramConnectionState(tdState: .connectionStateWaitingForNetwork), .waitingForNetwork)
            try assertEqual(TelegramConnectionState(tdState: .connectionStateConnectingToProxy), .connectingToProxy)
            try assertEqual(TelegramConnectionState(tdState: .connectionStateConnecting), .connecting)
            try assertEqual(TelegramConnectionState(tdState: .connectionStateUpdating), .updating)
            try assertEqual(TelegramConnectionState(tdState: .connectionStateReady), .ready)
        }

        // MARK: - TelegramService Lifecycle Tests

        await run("TelegramService: restoreSessionIfConfigured stays unconfigured without credentials") {
            let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("TDVerify-\(UUID().uuidString)", isDirectory: true)
            defer { try? FileManager.default.removeItem(at: tempDir) }
            let store = CredentialsStore(secretStore: InMemorySecretStore(), legacyDefaultsSuiteName: "com.riyad.TD.\(UUID().uuidString)")
            let service = TelegramService(credentialsStore: store, baseDirectoryURL: tempDir)
            defer { service.shutdown() }

            await service.restoreSessionIfConfigured()
            try assertEqual(service.authState, .unconfigured)
            try assertTrue(!service.isReady)
            try assertTrue(!service.hasSavedCredentials())
        }

        await run("TelegramService: rejects invalid API credentials and uninitialized auth submissions") {
            let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("TDVerify-\(UUID().uuidString)", isDirectory: true)
            defer { try? FileManager.default.removeItem(at: tempDir) }
            let store = CredentialsStore(secretStore: InMemorySecretStore(), legacyDefaultsSuiteName: "com.riyad.TD.\(UUID().uuidString)")
            let service = TelegramService(credentialsStore: store, baseDirectoryURL: tempDir)
            defer { service.shutdown() }

            try await assertThrowsAsync(TeleDriveError.invalidAPICredentials) {
                try await service.start(apiID: 0, apiHash: "")
            }
            try await assertThrowsAsync(TeleDriveError.notConnected) {
                try await service.submitPhoneNumber("+14155550100")
            }
            try await assertThrowsAsync(TeleDriveError.notConnected) {
                try await service.submitCode("12345")
            }
            try await assertThrowsAsync(TeleDriveError.notConnected) {
                try await service.submitPassword("secret")
            }
        }

        await run("TelegramService: resetAccount wipes local TDLib directory and Keychain secrets") {
            let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("TDVerify-\(UUID().uuidString)", isDirectory: true)
            defer { try? FileManager.default.removeItem(at: tempDir) }
            let store = CredentialsStore(secretStore: InMemorySecretStore(), legacyDefaultsSuiteName: "com.riyad.TD.\(UUID().uuidString)")
            let service = TelegramService(credentialsStore: store, baseDirectoryURL: tempDir)
            defer { service.shutdown() }

            try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
            try Data("encrypted-db".utf8).write(to: tempDir.appendingPathComponent("td.binlog"))
            try store.saveCredentials(try TelegramAPICredentials(apiID: 123456, apiHash: "0123456789abcdef0123456789abcdef"))
            _ = try store.getOrCreateDatabaseEncryptionKey()

            try await service.resetAccount(clearAPICredentials: true)
            try assertTrue(!FileManager.default.fileExists(atPath: tempDir.path))
            try assertTrue(!service.hasSavedCredentials())
            try assertTrue(!service.hasDatabaseEncryptionKey())
            try assertEqual(service.authState, .unconfigured)
        }

        print("\nResults: \(passed) passed, \(failed) failed")
        if failed > 0 {
            exit(1)
        }
    }
}
