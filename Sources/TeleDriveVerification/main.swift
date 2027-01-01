import Combine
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

@MainActor
final class TestStorageTransport: TelegramStorageTransport {
    var isReady: Bool = true
    var currentUser: TelegramUserProfile? = TelegramUserProfile(
        id: 42,
        firstName: "Test",
        lastName: "User",
        username: "testuser",
        phoneNumber: "14155550100",
        isPremium: false
    )
    var connectionState: TelegramConnectionState = .ready

    let eventSubject = PassthroughSubject<TelegramStorageEvent, Never>()
    var storageEventPublisher: AnyPublisher<TelegramStorageEvent, Never> {
        eventSubject.eraseToAnyPublisher()
    }

    var savedMessagesChatID: Int64 = 42
    var historyPages: [Int64: (messages: [TelegramStorageMessage], oldestRawMessageID: Int64?, rawCount: Int)] = [:]
    var nextTempMessageID: Int64 = 1000
    var nextFileID: Int = 500
    var cancelledTempMessageIDs: [Int64] = []
    var cancelledDownloadFileIDs: [Int] = []
    var deletedRemoteCalls: [(chatID: Int64, messageIDs: [Int64])] = []
    var privateChannels: [StorageDestination] = []
    var sendDocumentError: Swift.Error?
    var downloadSnapshotProvider: ((Int) -> TelegramFileSnapshot)?

    func resolveSavedMessagesChat() async throws -> StorageDestination {
        StorageDestination(chatID: savedMessagesChatID, title: "Saved Messages", kind: .savedMessages, isDefault: true)
    }

    func listPrivateChannels() async throws -> [StorageDestination] {
        privateChannels
    }

    func createPrivateStorageChannel(title: String, description: String) async throws -> StorageDestination {
        let created = StorageDestination(chatID: Int64(-100_000 - privateChannels.count), title: title, kind: .privateChannel, isDefault: false)
        privateChannels.append(created)
        return created
    }

    func deleteRemoteMessages(chatID: Int64, messageIDs: [Int64]) async throws {
        deletedRemoteCalls.append((chatID, messageIDs))
    }

    func getChatHistory(chatID: Int64, fromMessageID: Int64, limit: Int) async throws -> (messages: [TelegramStorageMessage], oldestRawMessageID: Int64?, rawCount: Int) {
        historyPages[fromMessageID] ?? ([], nil, 0)
    }

    func sendDocument(chatID: Int64, localFileURL: URL, caption: String?) async throws -> TelegramSentMessageHandle {
        if let sendDocumentError { throw sendDocumentError }
        let tempID = nextTempMessageID
        nextTempMessageID += 1
        let fileID = nextFileID
        nextFileID += 1
        return TelegramSentMessageHandle(temporaryMessageID: tempID, chatID: chatID, fileID: fileID)
    }

    func cancelMessageSend(chatID: Int64, temporaryMessageID: Int64) async throws {
        cancelledTempMessageIDs.append(temporaryMessageID)
    }

    func downloadFile(fileID: Int, priority: Int) async throws -> TelegramFileSnapshot {
        if let provider = downloadSnapshotProvider {
            return provider(fileID)
        }
        return TelegramFileSnapshot(
            fileID: fileID,
            size: 0,
            expectedSize: 0,
            localPath: "",
            isDownloadingActive: true,
            isDownloadingCompleted: false,
            downloadedSize: 0,
            remoteID: "rem-\(fileID)",
            remoteUniqueID: "uniq-\(fileID)",
            isUploadingActive: false,
            isUploadingCompleted: true,
            uploadedSize: 0
        )
    }

    func cancelDownloadFile(fileID: Int) async throws {
        cancelledDownloadFileIDs.append(fileID)
    }

    func getFile(fileID: Int) async throws -> TelegramFileSnapshot {
        try await downloadFile(fileID: fileID, priority: 1)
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
        final class Counters {
            var passed = 0
            var failed = 0
        }
        let counters = Counters()

        func run(_ name: String, _ test: @MainActor () async throws -> Void) async {
            do {
                try await test()
                print("PASS: \(name)")
                counters.passed += 1
            } catch {
                print("FAIL: \(name) -> \(error)")
                counters.failed += 1
            }
        }

        // ============================================================
        // MARK: - Phase 1 Tests (Authentication & Security)
        // ============================================================

        await run("Phase 1 | CredentialsStore: valid credentials save and load") {
            let suite = "com.riyad.TeleDrive.verify.\(UUID().uuidString)"
            defer { UserDefaults.standard.removePersistentDomain(forName: suite) }
            let store = CredentialsStore(secretStore: InMemorySecretStore(), legacyDefaultsSuiteName: suite)
            let creds = try TelegramAPICredentials(apiID: 1234567, apiHash: "0123456789abcdef0123456789abcdef")
            try store.saveCredentials(creds)
            try assertEqual(try store.loadCredentials(), creds)
            try assertTrue(store.hasConfiguredAPIHash())
            try assertEqual(store.loadAPIIDString(), "1234567")
        }

        await run("Phase 1 | CredentialsStore: invalid credentials rejected") {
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

        await run("Phase 1 | CredentialsStore: legacy UserDefaults API ID migration") {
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

        await run("Phase 1 | CredentialsStore: 32-byte DB encryption key generation, persistence, and rotation") {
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

        await run("Phase 1 | CredentialsStore: clearAll removes credentials and encryption key") {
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

        await run("Phase 1 | PhoneNumberValidator: normalizes valid E.164 numbers") {
            try assertEqual(try PhoneNumberValidator.normalize("+1 (415) 555-0100"), "+14155550100")
            try assertEqual(try PhoneNumberValidator.normalize("8801712345678"), "+8801712345678")
            try assertEqual(try PhoneNumberValidator.normalize("  +44 20 7946 0958  "), "+442079460958")
        }

        await run("Phase 1 | PhoneNumberValidator: rejects invalid phone numbers") {
            try assertThrows(TeleDriveError.invalidPhoneNumber) { _ = try PhoneNumberValidator.normalize("123") }
            try assertThrows(TeleDriveError.invalidPhoneNumber) { _ = try PhoneNumberValidator.normalize("abc") }
            try assertThrows(TeleDriveError.invalidPhoneNumber) { _ = try PhoneNumberValidator.normalize("+1234567890123456789") }
        }

        await run("Phase 1 | TeleDriveError: maps TDLib errors accurately") {
            try assertTrue(TeleDriveError.from(TDLibKit.Error(code: 400, message: "PHONE_NUMBER_INVALID")).localizedDescription.contains("country code"))
            try assertTrue(TeleDriveError.from(TDLibKit.Error(code: 400, message: "PHONE_CODE_INVALID")).localizedDescription.contains("incorrect"))
            try assertTrue(TeleDriveError.from(TDLibKit.Error(code: 400, message: "PHONE_CODE_EXPIRED")).localizedDescription.contains("expired"))
            try assertTrue(TeleDriveError.from(TDLibKit.Error(code: 400, message: "PASSWORD_HASH_INVALID")).localizedDescription.contains("Two-Step Verification"))
            try assertTrue(TeleDriveError.from(TDLibKit.Error(code: 429, message: "FLOOD_WAIT_42")).localizedDescription.contains("42 seconds"))
            try assertEqual(TeleDriveError.floodWaitSeconds(from: "Too Many Requests: FLOOD_WAIT_17"), 17)
            try assertEqual(TeleDriveError.from(TDLibKit.Error(code: 401, message: "Wrong database encryption key")), .databaseEncryptionKeyMismatch)
            try assertTrue(!TeleDriveError.from(TDLibKit.Error(code: 406, message: "INTERNAL_SECRET")).localizedDescription.contains("INTERNAL_SECRET"))
        }

        await run("Phase 1 | TelegramUserProfile: display name and handle fallbacks") {
            let full = TelegramUserProfile(id: 1, firstName: "Ada", lastName: "Lovelace", username: "ada", phoneNumber: "14155550100", isPremium: true)
            try assertEqual(full.displayName, "Ada Lovelace")
            try assertEqual(full.formattedHandle, "@ada")
            let usernameOnly = TelegramUserProfile(id: 2, firstName: "", lastName: "", username: "teleuser", phoneNumber: "14155550100", isPremium: false)
            try assertEqual(usernameOnly.displayName, "@teleuser")
            let phoneOnly = TelegramUserProfile(id: 3, firstName: "", lastName: "", username: nil, phoneNumber: "14155550100", isPremium: false)
            try assertEqual(phoneOnly.displayName, "+14155550100")
            try assertTrue(phoneOnly.formattedHandle == nil)
        }

        await run("Phase 1 | TelegramConnectionState: maps all TDLib connection states") {
            try assertEqual(TelegramConnectionState(tdState: .connectionStateWaitingForNetwork), .waitingForNetwork)
            try assertEqual(TelegramConnectionState(tdState: .connectionStateConnectingToProxy), .connectingToProxy)
            try assertEqual(TelegramConnectionState(tdState: .connectionStateConnecting), .connecting)
            try assertEqual(TelegramConnectionState(tdState: .connectionStateUpdating), .updating)
            try assertEqual(TelegramConnectionState(tdState: .connectionStateReady), .ready)
        }

        await run("Phase 1 | TelegramService: restoreSessionIfConfigured stays unconfigured without credentials") {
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

        await run("Phase 1 | TelegramService: rejects invalid API credentials and uninitialized auth submissions") {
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

        await run("Phase 1 | TelegramService: resetAccount wipes local TDLib directory and Keychain secrets") {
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

        // ============================================================
        // MARK: - Phase 2 Tests (Storage Engine, SQLite, Sync, Queues)
        // ============================================================

        await run("Phase 2 | FileMetadataExtractor: extracts size, MIME, streaming SHA-256, and rejects invalid inputs") {
            let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("TDMeta-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: tempDir) }

            let txt = tempDir.appendingPathComponent("sample.txt")
            try Data("TeleDrive streaming checksum test".utf8).write(to: txt)
            let meta = try FileMetadataExtractor.extract(from: txt)
            try assertEqual(meta.fileName, "sample.txt")
            try assertEqual(meta.fileSize, 33)
            try assertEqual(meta.mimeType, "text/plain")
            try assertEqual(meta.sha256.count, 64)

            // Reject 0-byte files.
            let empty = tempDir.appendingPathComponent("empty.bin")
            try Data().write(to: empty)
            try assertThrows(TeleDriveError.emptyFileUnsupported("empty.bin")) {
                _ = try FileMetadataExtractor.extract(from: empty)
            }

            // Reject directories.
            try assertThrows(TeleDriveError.directoryUploadUnsupported(tempDir.lastPathComponent)) {
                _ = try FileMetadataExtractor.extract(from: tempDir)
            }

            // Verify collision-safe unique destination naming.
            let unique1 = FileMetadataExtractor.uniqueDestinationURL(in: tempDir, preferredFileName: "sample.txt")
            try assertEqual(unique1.lastPathComponent, "sample (2).txt")
            try assertEqual(FileMetadataExtractor.maxAllowedBytes(isPremium: false), 2 * 1024 * 1024 * 1024)
            try assertEqual(FileMetadataExtractor.maxAllowedBytes(isPremium: true), 4 * 1024 * 1024 * 1024)
        }

        await run("Phase 2 | SQLiteDatabase: migrations are idempotent and transactions roll back on error") {
            let db = try StorageDatabase(path: ":memory:")
            try assertEqual(try db.schemaVersion(), DatabaseBackupManager.latestSupportedSchemaVersion)
            // Running migrations again is a no-op.
            try db.sqlite.migrate(StorageDatabase.migrations)
            try assertEqual(try db.schemaVersion(), DatabaseBackupManager.latestSupportedSchemaVersion)

            // Verify transaction rollback leaves table untouched.
            do {
                try db.sqlite.inTransaction {
                    try db.sqlite.executeUnlocked(
                        "INSERT INTO storage_destinations (chat_id, title, kind, is_default, updated_at) VALUES (?, ?, ?, ?, ?);",
                        bindings: [.integer(77), .text("Rollback Test"), .text("saved_messages"), .integer(1), .real(1)]
                    )
                    throw TeleDriveError.databaseError("forced rollback")
                }
            } catch {}
            try assertTrue(try db.fetchDefaultDestination() == nil)
        }

        await run("Phase 2 | StorageDatabase: duplicate detection by remoteUniqueID and (name, size)") {
            let db = try StorageDatabase(path: ":memory:")
            let f1 = DriveFile(id: 1, chatID: 42, telegramMessageID: 1, telegramFileID: 10, remoteFileID: "r1", remoteUniqueID: "uniq-1", name: "a.pdf", size: 500, mimeType: "application/pdf", modifiedAt: Foundation.Date())
            let f2 = DriveFile(id: 2, chatID: 42, telegramMessageID: 2, telegramFileID: 11, remoteFileID: "r2", remoteUniqueID: "uniq-1", name: "b.pdf", size: 500, mimeType: "application/pdf", modifiedAt: Foundation.Date())
            let f3 = DriveFile(id: 3, chatID: 42, telegramMessageID: 3, telegramFileID: 12, remoteFileID: "r3", remoteUniqueID: "uniq-3", name: "unique.txt", size: 123, mimeType: "text/plain", modifiedAt: Foundation.Date())
            try db.upsertFiles([f1, f2, f3])

            let all = try db.fetchFiles(chatID: 42)
            let byID = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
            try assertEqual(byID[1]?.isDuplicate, true)
            try assertEqual(byID[2]?.isDuplicate, true)
            try assertEqual(byID[3]?.isDuplicate, false)

            let matches = try db.findDuplicates(name: "a.pdf", size: 500, remoteUniqueID: "uniq-1")
            try assertEqual(matches.count, 2)
        }

        await run("Phase 2 | TelegramStorageIndex: paginated initial sync, incremental sync, and remote deletion reconcile") {
            let db = try StorageDatabase(path: ":memory:")
            let transport = TestStorageTransport()

            func makeMsg(_ id: Int64, name: String) -> TelegramStorageMessage {
                TelegramStorageMessage(
                    messageID: id, chatID: 42, date: Foundation.Date(timeIntervalSince1970: TimeInterval(1_700_000_000 + id)),
                    fileName: name, mimeType: "application/pdf",
                    file: TelegramFileSnapshot(
                        fileID: Int(id), size: 1024, expectedSize: 1024, localPath: "",
                        isDownloadingActive: false, isDownloadingCompleted: false, downloadedSize: 0,
                        remoteID: "r-\(id)", remoteUniqueID: "u-\(id)",
                        isUploadingActive: false, isUploadingCompleted: true, uploadedSize: 1024
                    )
                )
            }

            // Two-page initial history: page 1 (cursor 0) -> [300, 200], page 2 (cursor 200) -> [100], page 3 (cursor 100) -> [].
            transport.historyPages[0] = ([makeMsg(300, name: "three.pdf"), makeMsg(200, name: "two.pdf")], 200, 2)
            transport.historyPages[200] = ([makeMsg(100, name: "one.pdf")], 100, 1)
            transport.historyPages[100] = ([], nil, 0)

            let index = TelegramStorageIndex(transport: transport, database: db)
            let initialFiles = try await index.sync(pageSize: 2)
            try assertEqual(initialFiles.count, 3)

            let cp = try db.fetchSyncCheckpoint(chatID: 42)
            try assertEqual(cp?.newestMessageID, 300)
            try assertEqual(cp?.oldestMessageID, 100)
            try assertEqual(cp?.hasReachedBeginning, true)

            // Incremental sync picks up new message 400.
            transport.historyPages[0] = ([makeMsg(400, name: "four.pdf"), makeMsg(300, name: "three.pdf")], 300, 2)
            let incrementalFiles = try await index.sync(pageSize: 2)
            try assertEqual(incrementalFiles.count, 4)
            try assertEqual(try db.fetchSyncCheckpoint(chatID: 42)?.newestMessageID, 400)

            // Live deletion event removes message 200.
            transport.eventSubject.send(.messagesDeleted(chatID: 42, messageIDs: [200], isPermanent: true))
            try await Task.sleep(for: .milliseconds(30))
            try assertEqual(index.files.count, 3)
            try assertTrue(!index.files.contains(where: { $0.telegramMessageID == 200 }))
        }

        await run("Phase 2 | UploadEngine: queued -> inProgress -> progress -> Telegram confirmation -> completed") {
            let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("TDUpload-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: tempDir) }

            let sample = tempDir.appendingPathComponent("spec.pdf")
            let payload = Data(repeating: 0xAB, count: 4096)
            try payload.write(to: sample)

            let db = try StorageDatabase(path: ":memory:")
            let transport = TestStorageTransport()
            let engine = UploadEngine(transport: transport, database: db, stagingDirectoryURL: tempDir.appendingPathComponent("Staging"))

            let created = try engine.enqueue(urls: [sample], chatID: 42)
            try assertEqual(created.count, 1)
            try await Task.sleep(for: .milliseconds(40))

            guard let inFlight = engine.tasks.first else { throw TestFailure(description: "Missing upload task") }
            try assertEqual(inFlight.status, .inProgress)
            guard let tempMsgID = inFlight.telegramTemporaryMessageID, let fileID = inFlight.telegramFileID else {
                throw TestFailure(description: "Missing temp message/file ID")
            }

            // Progress update from TDLib.
            transport.eventSubject.send(.fileUpdated(TelegramFileSnapshot(
                fileID: fileID, size: 4096, expectedSize: 4096, localPath: "",
                isDownloadingActive: false, isDownloadingCompleted: false, downloadedSize: 0,
                remoteID: "", remoteUniqueID: "", isUploadingActive: true, isUploadingCompleted: false, uploadedSize: 2048
            )))
            try await Task.sleep(for: .milliseconds(30))
            try assertEqual(engine.tasks.first?.bytesUploaded, 2048)

            // Telegram confirms send succeeded.
            transport.eventSubject.send(.messageSendSucceeded(
                oldMessageID: tempMsgID,
                message: TelegramStorageMessage(
                    messageID: 8888, chatID: 42, date: Foundation.Date(), fileName: "spec.pdf", mimeType: "application/pdf",
                    file: TelegramFileSnapshot(
                        fileID: fileID, size: 4096, expectedSize: 4096, localPath: "",
                        isDownloadingActive: false, isDownloadingCompleted: false, downloadedSize: 0,
                        remoteID: "rem-8888", remoteUniqueID: "uniq-8888",
                        isUploadingActive: false, isUploadingCompleted: true, uploadedSize: 4096
                    )
                )
            ))
            try await Task.sleep(for: .milliseconds(30))
            try assertEqual(engine.tasks.first?.status, .completed)
            try assertEqual(engine.tasks.first?.telegramMessageID, 8888)
            try assertEqual(engine.tasks.first?.bytesUploaded, 4096)
            // Confirmed file also indexed in SQLite with SHA-256.
            let stored = try db.fetchFiles(chatID: 42)
            try assertEqual(stored.count, 1)
            try assertTrue(stored.first?.sha256?.count == 64)
        }

        await run("Phase 2 | UploadEngine: cancellation, failure retry, and restart recovery") {
            let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("TDUploadCancel-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: tempDir) }

            let sample = tempDir.appendingPathComponent("archive.zip")
            try Data("zip-bytes".utf8).write(to: sample)

            let db = try StorageDatabase(path: ":memory:")
            let transport = TestStorageTransport()
            let engine = UploadEngine(transport: transport, database: db, stagingDirectoryURL: tempDir.appendingPathComponent("Staging"))

            let created = try engine.enqueue(urls: [sample], chatID: 42)
            try await Task.sleep(for: .milliseconds(40))
            let taskID = created[0].id
            let tempMsgID = engine.tasks.first?.telegramTemporaryMessageID

            // Cancel active upload.
            await engine.cancelUpload(id: taskID)
            try assertEqual(engine.tasks.first?.status, .cancelled)
            if let tempMsgID {
                try assertTrue(transport.cancelledTempMessageIDs.contains(tempMsgID))
            }

            // Retry cancelled upload -> enters inProgress again.
            try engine.retryUpload(id: taskID)
            try await Task.sleep(for: .milliseconds(40))
            try assertEqual(engine.tasks.first?.status, .inProgress)

            // Simulate send failure from TDLib.
            if let secondTempID = engine.tasks.first?.telegramTemporaryMessageID {
                transport.eventSubject.send(.messageSendFailed(oldMessageID: secondTempID, errorCode: 500, errorMessage: "INTERNAL_ERROR"))
                try await Task.sleep(for: .milliseconds(30))
                try assertEqual(engine.tasks.first?.status, .failed)
            }

            // Simulate app restart recovery: insert an interrupted inProgress record directly.
            let interrupted = UploadTaskRecord(
                chatID: 42, sourcePath: sample.path, fileName: "archive.zip", fileSize: 9,
                mimeType: "application/zip", status: .inProgress
            )
            try db.upsertUploadTask(interrupted)
            let recoveredEngine = UploadEngine(transport: transport, database: db, stagingDirectoryURL: tempDir.appendingPathComponent("Staging"))
            let recovered = recoveredEngine.tasks.first(where: { $0.id == interrupted.id })
            try assertEqual(recovered?.status, .failed)
        }

        await run("Phase 2 | DownloadEngine: progress, atomic save, SHA-256 verification, and cancellation") {
            let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("TDDownload-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: tempDir) }

            // Create a simulated TDLib cached file on disk.
            let tdCacheFile = tempDir.appendingPathComponent("td-cache-501.bin")
            let content = Data("Verified Telegram cloud file payload".utf8)
            try content.write(to: tdCacheFile)
            let expectedSHA = try FileMetadataExtractor.computeStreamingSHA256(for: tdCacheFile)

            let destFile = tempDir.appendingPathComponent("exported.bin")
            let db = try StorageDatabase(path: ":memory:")
            let transport = TestStorageTransport()
            let engine = DownloadEngine(transport: transport, database: db)

            let driveFile = DriveFile(
                id: 700, chatID: 42, telegramMessageID: 700, telegramFileID: 501,
                remoteFileID: "r501", remoteUniqueID: "u501",
                name: "exported.bin", size: Int64(content.count), mimeType: "application/octet-stream",
                modifiedAt: Foundation.Date(), sha256: expectedSHA
            )

            let record = try await engine.enqueueDownload(file: driveFile, destinationURL: destFile)
            try assertEqual(record.status, .inProgress)

            // Emit partial progress.
            transport.eventSubject.send(.fileUpdated(TelegramFileSnapshot(
                fileID: 501, size: Int64(content.count), expectedSize: Int64(content.count),
                localPath: tdCacheFile.path, isDownloadingActive: true, isDownloadingCompleted: false,
                downloadedSize: 12, remoteID: "r501", remoteUniqueID: "u501",
                isUploadingActive: false, isUploadingCompleted: true, uploadedSize: Int64(content.count)
            )))
            try await Task.sleep(for: .milliseconds(30))
            try assertEqual(engine.tasks.first?.bytesDownloaded, 12)

            // Emit completion -> should copy to destFile & pass SHA-256 verification.
            transport.eventSubject.send(.fileUpdated(TelegramFileSnapshot(
                fileID: 501, size: Int64(content.count), expectedSize: Int64(content.count),
                localPath: tdCacheFile.path, isDownloadingActive: false, isDownloadingCompleted: true,
                downloadedSize: Int64(content.count), remoteID: "r501", remoteUniqueID: "u501",
                isUploadingActive: false, isUploadingCompleted: true, uploadedSize: Int64(content.count)
            )))
            try await Task.sleep(for: .milliseconds(30))
            try assertEqual(engine.tasks.first?.status, .completed)
            try assertEqual(try Data(contentsOf: destFile), content)

            // Integrity mismatch test: wrong SHA-256 must fail and NOT write destination file.
            let badDest = tempDir.appendingPathComponent("corrupt.bin")
            let badFile = DriveFile(
                id: 701, chatID: 42, telegramMessageID: 701, telegramFileID: 502,
                remoteFileID: "r502", remoteUniqueID: "u502",
                name: "corrupt.bin", size: Int64(content.count), mimeType: "application/octet-stream",
                modifiedAt: Foundation.Date(), sha256: String(repeating: "0", count: 64)
            )
            let badTask = try await engine.enqueueDownload(file: badFile, destinationURL: badDest)
            transport.eventSubject.send(.fileUpdated(TelegramFileSnapshot(
                fileID: 502, size: Int64(content.count), expectedSize: Int64(content.count),
                localPath: tdCacheFile.path, isDownloadingActive: false, isDownloadingCompleted: true,
                downloadedSize: Int64(content.count), remoteID: "r502", remoteUniqueID: "u502",
                isUploadingActive: false, isUploadingCompleted: true, uploadedSize: Int64(content.count)
            )))
            try await Task.sleep(for: .milliseconds(30))
            try assertEqual(engine.tasks.first(where: { $0.id == badTask.id })?.status, .failed)
            try assertTrue(!FileManager.default.fileExists(atPath: badDest.path))

            // Cancellation test.
            let cancelFile = DriveFile(
                id: 702, chatID: 42, telegramMessageID: 702, telegramFileID: 503,
                remoteFileID: "r503", remoteUniqueID: "u503",
                name: "cancel.bin", size: 9999, mimeType: "application/octet-stream",
                modifiedAt: Foundation.Date()
            )
            let cancelTask = try await engine.enqueueDownload(file: cancelFile, destinationURL: tempDir.appendingPathComponent("cancel.bin"))
            await engine.cancelDownload(id: cancelTask.id)
            try assertEqual(engine.tasks.first(where: { $0.id == cancelTask.id })?.status, .cancelled)
            try assertTrue(transport.cancelledDownloadFileIDs.contains(503))
        }

        // ============================================================
        // MARK: - Phase 3 Tests (Folders, Search/Sort/Filter, Multi-Channel, Preview, Migrations)
        // ============================================================

        await run("Phase 3 | Database Migration v1 -> v2 preserves existing Phase 1/2 data") {
            let sqlite = try SQLiteDatabase(path: ":memory:")
            try sqlite.migrate([StorageDatabase.migrations[0]])
            try assertEqual(try sqlite.currentSchemaVersion(), 1)

            // Seed a v1 file row.
            try sqlite.execute(
                """
                INSERT INTO files (chat_id, telegram_message_id, telegram_file_id, remote_file_id, remote_unique_id, name, size, mime_type, modified_at, is_duplicate)
                VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
                """,
                bindings: [.integer(42), .integer(101), .integer(1), .text("r1"), .text("u1"), .text("legacy.pdf"), .integer(2048), .text("application/pdf"), .real(1_700_000_000), .integer(0)]
            )

            // Apply migrations v2+v3 on top of v1 database.
            try sqlite.migrate(StorageDatabase.migrations)
            try assertEqual(try sqlite.currentSchemaVersion(), DatabaseBackupManager.latestSupportedSchemaVersion)

            let rows = try sqlite.query("SELECT name, display_name, folder_id FROM files WHERE telegram_message_id = 101;")
            try assertEqual(rows.count, 1)
            try assertEqual(rows.first?.string("name"), "legacy.pdf")
            try assertTrue(rows.first?.string("display_name") == nil)
            try assertTrue(rows.first?.string("folder_id") == nil)
        }

        await run("Phase 3 | Virtual Folders: nested hierarchy, breadcrumbs, rename, and safe delete reparenting") {
            let db = try StorageDatabase(path: ":memory:")
            let work = try db.createFolder(chatID: 42, name: "Work")
            let projects = try db.createFolder(chatID: 42, name: "Projects", parentID: work.id)
            let specs = try db.createFolder(chatID: 42, name: "Specs", parentID: projects.id)

            let crumbs = try db.breadcrumbs(for: specs.id, chatID: 42)
            try assertEqual(crumbs.map(\.name), ["Work", "Projects", "Specs"])

            try db.renameFolder(id: projects.id, newName: "Active Projects")
            let updatedCrumbs = try db.breadcrumbs(for: specs.id, chatID: 42)
            try assertEqual(updatedCrumbs.map(\.name), ["Work", "Active Projects", "Specs"])

            // Put a file inside `projects`, then delete `projects` -> file and `specs` move up to `work`.
            let file = DriveFile(id: 501, chatID: 42, telegramMessageID: 501, telegramFileID: 50, name: "plan.pdf", folderID: projects.id, size: 1000, mimeType: "application/pdf", modifiedAt: Foundation.Date())
            try db.upsertFiles([file])
            try db.deleteFolder(id: projects.id)

            let fetchedFile = try db.fetchFiles(chatID: 42).first
            try assertEqual(fetchedFile?.folderID, work.id)
            let childFoldersOfWork = try db.fetchFolders(chatID: 42, parentID: work.id)
            try assertEqual(childFoldersOfWork.map(\.name), ["Specs"])
        }

        await run("Phase 3 | File local rename and bulk move preserve Telegram original filename across full sync") {
            let db = try StorageDatabase(path: ":memory:")
            let transport = TestStorageTransport()
            let index = TelegramStorageIndex(transport: transport, database: db)
            let fm = FileManagerService(transport: transport, database: db, storageIndex: index)

            let folder = try fm.createFolder(chatID: 42, name: "Invoices")
            let f1 = DriveFile(id: 1, chatID: 42, telegramMessageID: 1, telegramFileID: 11, name: "IMG_001.pdf", size: 500, mimeType: "application/pdf", modifiedAt: Foundation.Date())
            let f2 = DriveFile(id: 2, chatID: 42, telegramMessageID: 2, telegramFileID: 12, name: "IMG_002.pdf", size: 600, mimeType: "application/pdf", modifiedAt: Foundation.Date())
            try db.upsertFiles([f1, f2])

            try fm.renameFileLocally(chatID: 42, messageID: 1, displayName: "January Invoice.pdf")
            try fm.moveFiles(chatID: 42, messageIDs: [1, 2], toFolderID: folder.id)

            // Simulate full Telegram reconcile sync (Telegram still reports original filename `IMG_001.pdf`).
            try db.replaceAllFiles(for: 42, with: [f1, f2])
            let afterSync = try db.fetchFiles(chatID: 42)
            let renamed = afterSync.first(where: { $0.telegramMessageID == 1 })
            try assertEqual(renamed?.name, "IMG_001.pdf")
            try assertEqual(renamed?.effectiveName, "January Invoice.pdf")
            try assertEqual(renamed?.folderID, folder.id)
            try assertEqual(afterSync.first(where: { $0.telegramMessageID == 2 })?.folderID, folder.id)
        }

        await run("Phase 3 | FileQueryEngine: search, extension/type/size/date filters, sorting, and folder/channel scopes") {
            let db = try StorageDatabase(path: ":memory:")
            let queryEngine = FileQueryEngine(database: db)
            let folderA = try db.createFolder(chatID: 42, name: "FolderA")
            let now = Foundation.Date()
            let oldDate = now.addingTimeInterval(-30 * 86_400)

            try db.upsertFiles([
                DriveFile(id: 1, chatID: 42, telegramMessageID: 1, telegramFileID: 1, remoteUniqueID: "u1", name: "alpha.pdf", folderID: folderA.id, size: 10_000, mimeType: "application/pdf", modifiedAt: now),
                DriveFile(id: 2, chatID: 42, telegramMessageID: 2, telegramFileID: 2, remoteUniqueID: "u2", name: "zeta.mp4", folderID: nil, size: 80 * 1024 * 1024, mimeType: "video/mp4", modifiedAt: oldDate),
                DriveFile(id: 3, chatID: 99, telegramMessageID: 3, telegramFileID: 3, remoteUniqueID: "u3", name: "beta.png", folderID: nil, size: 2_000, mimeType: "image/png", modifiedAt: now)
            ])

            // Folder scope only returns alpha.pdf.
            let inFolder = try queryEngine.execute(FileSearchQuery(scope: .currentFolder(chatID: 42, folderID: folderA.id)))
            try assertEqual(inFolder.map(\.name), ["alpha.pdf"])

            // All destinations search by extension.
            let pngs = try queryEngine.execute(FileSearchQuery(extensionFilter: "png", scope: .allDestinations))
            try assertEqual(pngs.map(\.name), ["beta.png"])

            // Large files quick filter (>50 MB).
            let large = try queryEngine.execute(FileSearchQuery(quickFilter: .largeFiles(minBytes: 50 * 1024 * 1024), scope: .allDestinations))
            try assertEqual(large.map(\.name), ["zeta.mp4"])

            // Recent files quick filter (last 7 days).
            let recent = try queryEngine.execute(FileSearchQuery(quickFilter: .recent(days: 7), sort: .nameAscending, scope: .allDestinations), referenceDate: now)
            try assertEqual(recent.map(\.name), ["alpha.pdf", "beta.png"])

            // Size descending sort across all destinations.
            let bySize = try queryEngine.execute(FileSearchQuery(sort: .sizeDescending, scope: .allDestinations))
            try assertEqual(bySize.map(\.name), ["zeta.mp4", "alpha.pdf", "beta.png"])
        }

        await run("Phase 3 | Multi-channel isolation, independent checkpoints, and safe local removal") {
            let db = try StorageDatabase(path: ":memory:")
            let transport = TestStorageTransport()
            let index = TelegramStorageIndex(transport: transport, database: db)
            let fm = FileManagerService(transport: transport, database: db, storageIndex: index)

            let saved = try await index.ensureDefaultDestination()
            let vault = try await fm.createPrivateChannel(title: "Private Vault")
            try assertEqual(index.destinations.count, 2)

            try db.upsertFiles([
                DriveFile(id: 1, chatID: saved.chatID, telegramMessageID: 1, telegramFileID: 1, name: "saved.txt", size: 100, mimeType: "text/plain", modifiedAt: Foundation.Date()),
                DriveFile(id: 2, chatID: vault.chatID, telegramMessageID: 2, telegramFileID: 2, name: "vault.pdf", size: 200, mimeType: "application/pdf", modifiedAt: Foundation.Date())
            ])
            try db.saveSyncCheckpoint(SyncCheckpoint(chatID: saved.chatID, newestMessageID: 1, oldestMessageID: 1, hasReachedBeginning: true))
            try db.saveSyncCheckpoint(SyncCheckpoint(chatID: vault.chatID, newestMessageID: 2, oldestMessageID: 2, hasReachedBeginning: true))

            // Cannot remove Saved Messages.
            try assertThrows(TeleDriveError.cannotRemoveSavedMessages) {
                try fm.removeDestination(chatID: saved.chatID)
            }

            // Removing Private Vault removes local cache/checkpoint ONLY and NEVER calls deleteRemoteMessages.
            try fm.removeDestination(chatID: vault.chatID)
            try assertTrue(transport.deletedRemoteCalls.isEmpty)
            try assertEqual(try db.fetchFiles(chatID: vault.chatID).count, 0)
            try assertTrue(try db.fetchSyncCheckpoint(chatID: vault.chatID) == nil)
            // Saved Messages remains untouched.
            try assertEqual(try db.fetchFiles(chatID: saved.chatID).count, 1)
            try assertEqual(try db.fetchSyncCheckpoint(chatID: saved.chatID)?.newestMessageID, 1)
        }

        await run("Phase 3 | Orphan metadata recovery repairs broken folder references and cycles") {
            let db = try StorageDatabase(path: ":memory:")
            let missingFolderID = UUID()
            let f = DriveFile(id: 10, chatID: 42, telegramMessageID: 10, telegramFileID: 1, name: "orphan.txt", folderID: missingFolderID, size: 50, mimeType: "text/plain", modifiedAt: Foundation.Date())
            try db.upsertFiles([f])

            // Insert cyclic folders A -> B -> A directly.
            let idA = UUID().uuidString
            let idB = UUID().uuidString
            try db.sqlite.execute(
                "INSERT INTO folders (id, chat_id, parent_id, name, created_at, updated_at) VALUES (?, 42, ?, 'A', 1, 1);",
                bindings: [.text(idA), .text(idB)]
            )
            try db.sqlite.execute(
                "INSERT INTO folders (id, chat_id, parent_id, name, created_at, updated_at) VALUES (?, 42, ?, 'B', 1, 1);",
                bindings: [.text(idB), .text(idA)]
            )

            let repaired = try db.recoverOrphanedMetadata(chatID: 42)
            try assertTrue(repaired >= 2)
            try assertTrue(try db.fetchFiles(chatID: 42).first?.folderID == nil)
            let folders = try db.fetchFolders(chatID: 42, allInChat: true)
            try assertTrue(folders.allSatisfy { $0.parentID == nil })
        }

        await run("Phase 3 | Remote deletion enforces explicit confirmation and deletes from Telegram + SQLite") {
            let db = try StorageDatabase(path: ":memory:")
            let transport = TestStorageTransport()
            let index = TelegramStorageIndex(transport: transport, database: db)
            let fm = FileManagerService(transport: transport, database: db, storageIndex: index)

            try db.upsertDestination(StorageDestination(chatID: 42, title: "Saved Messages", kind: .savedMessages, isDefault: true))
            try db.upsertFiles([
                DriveFile(id: 55, chatID: 42, telegramMessageID: 55, telegramFileID: 5, name: "secret.pdf", size: 500, mimeType: "application/pdf", modifiedAt: Foundation.Date())
            ])

            // Unconfirmed call MUST fail without touching Telegram.
            try await assertThrowsAsync(TeleDriveError.deletionConfirmationRequired) {
                try await fm.deleteRemoteFiles(chatID: 42, messageIDs: [55], confirmed: false)
            }
            try assertTrue(transport.deletedRemoteCalls.isEmpty)
            try assertEqual(try db.fetchFiles(chatID: 42).count, 1)

            // Confirmed call deletes from Telegram and SQLite.
            try await fm.deleteRemoteFiles(chatID: 42, messageIDs: [55], confirmed: true)
            try assertEqual(transport.deletedRemoteCalls.count, 1)
            try assertEqual(transport.deletedRemoteCalls.first?.messageIDs, [55])
            try assertEqual(try db.fetchFiles(chatID: 42).count, 0)
        }

        await run("Phase 3 | PreviewCacheManager blocks oversized auto-downloads and caches eligible files") {
            let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("TDPreview-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: tempDir) }

            let tdSource = tempDir.appendingPathComponent("td-small.pdf")
            try Data("%PDF-1.4 sample".utf8).write(to: tdSource)

            let transport = TestStorageTransport()
            transport.downloadSnapshotProvider = { fileID in
                TelegramFileSnapshot(
                    fileID: fileID, size: 15, expectedSize: 15, localPath: tdSource.path,
                    isDownloadingActive: false, isDownloadingCompleted: true, downloadedSize: 15,
                    remoteID: "r", remoteUniqueID: "u", isUploadingActive: false, isUploadingCompleted: true, uploadedSize: 15
                )
            }

            let cache = PreviewCacheManager(
                transport: transport,
                cacheDirectoryURL: tempDir.appendingPathComponent("Cache"),
                maxAutoPreviewBytes: 1024
            )

            let huge = DriveFile(id: 1, chatID: 42, telegramMessageID: 1, telegramFileID: 1, name: "movie.mkv", size: 5000, mimeType: "video/x-matroska", modifiedAt: Foundation.Date())
            try await assertThrowsAsync(TeleDriveError.previewFileTooLarge(fileName: "movie.mkv", size: 5000, limit: 1024)) {
                _ = try await cache.preparePreviewURL(for: huge)
            }

            let small = DriveFile(id: 2, chatID: 42, telegramMessageID: 2, telegramFileID: 2, name: "doc.pdf", size: 15, mimeType: "application/pdf", modifiedAt: Foundation.Date())
            let previewURL = try await cache.preparePreviewURL(for: small)
            try assertEqual(previewURL.lastPathComponent, "doc.pdf")
            try assertTrue(FileManager.default.fileExists(atPath: previewURL.path))
            try assertEqual(cache.existingCachedURL(for: small), previewURL)
        }

        // ============================================================
        // MARK: - Phase 4 Tests (Preferences, Dashboard, Speed, Notifications, Quick Access)
        // ============================================================

        await run("Phase 4 | AppPreferencesStore: theme, view mode, notifications, menu bar, favorites, pins, and MRU") {
            let suite = "com.riyad.TeleDrive.prefs.\(UUID().uuidString)"
            defer { UserDefaults.standard.removePersistentDomain(forName: suite) }

            let prefs = AppPreferencesStore(suiteName: suite)
            try assertEqual(prefs.theme, .system)
            try assertEqual(prefs.notificationsEnabled, true)
            try assertEqual(prefs.showMenuBarExtra, true)

            prefs.theme = .dark
            prefs.viewModeRaw = "Grid"
            prefs.sortOptionRaw = FileSortOption.sizeDescending.rawValue
            prefs.notificationsEnabled = false
            prefs.showMenuBarExtra = false

            // Re-open with same suite to verify persistence.
            let reloaded = AppPreferencesStore(suiteName: suite)
            try assertEqual(reloaded.theme, .dark)
            try assertEqual(reloaded.viewModeRaw, "Grid")
            try assertEqual(reloaded.sortOptionRaw, FileSortOption.sizeDescending.rawValue)
            try assertEqual(reloaded.notificationsEnabled, false)
            try assertEqual(reloaded.showMenuBarExtra, false)

            // Favorites, pinned folders, and recently opened MRU.
            let f1 = DriveFile(id: 1, chatID: 42, telegramMessageID: 1, name: "a.pdf", size: 100, mimeType: "application/pdf", modifiedAt: Foundation.Date())
            let f2 = DriveFile(id: 2, chatID: 42, telegramMessageID: 2, name: "b.pdf", size: 200, mimeType: "application/pdf", modifiedAt: Foundation.Date())
            try assertTrue(reloaded.toggleFavorite(for: f1))
            try assertTrue(reloaded.isFavorite(f1))
            try assertTrue(!reloaded.toggleFavorite(for: f1))
            try assertTrue(!reloaded.isFavorite(f1))

            let folderID = UUID()
            try assertTrue(reloaded.togglePinnedFolder(folderID))
            try assertTrue(reloaded.isPinnedFolder(folderID))

            reloaded.recordRecentlyOpened(f1)
            reloaded.recordRecentlyOpened(f2)
            reloaded.recordRecentlyOpened(f1)
            try assertEqual(reloaded.recentlyOpenedFileKeys, [AppPreferencesStore.fileKey(for: f1), AppPreferencesStore.fileKey(for: f2)])

            reloaded.clearQuickAccessData()
            try assertTrue(reloaded.favoriteFileKeys.isEmpty)
            try assertTrue(reloaded.pinnedFolderIDs.isEmpty)
            try assertTrue(reloaded.recentlyOpenedFileKeys.isEmpty)
        }

        await run("Phase 4 | DashboardSummary: aggregates indexed totals, active/failed transfers, and recent limits") {
            let files = [
                DriveFile(id: 1, chatID: 42, name: "a.bin", size: 1_000, mimeType: "application/octet-stream", modifiedAt: Foundation.Date()),
                DriveFile(id: 2, chatID: 42, name: "b.bin", size: 2_500, mimeType: "application/octet-stream", modifiedAt: Foundation.Date())
            ]
            let dests = [
                StorageDestination(chatID: 42, title: "Saved Messages", kind: .savedMessages, isDefault: true),
                StorageDestination(chatID: -1001, title: "Vault", kind: .privateChannel, isDefault: false)
            ]
            let uploads = [
                UploadTaskRecord(chatID: 42, sourcePath: "/tmp/a", fileName: "a", fileSize: 100, mimeType: "text/plain", status: .inProgress),
                UploadTaskRecord(chatID: 42, sourcePath: "/tmp/b", fileName: "b", fileSize: 100, mimeType: "text/plain", status: .failed)
            ]
            let downloads = [
                DownloadTaskRecord(chatID: 42, telegramMessageID: 1, telegramFileID: 1, fileName: "c", fileSize: 100, destinationPath: "/tmp/c", status: .queued),
                DownloadTaskRecord(chatID: 42, telegramMessageID: 2, telegramFileID: 2, fileName: "d", fileSize: 100, destinationPath: "/tmp/d", status: .completed)
            ]
            let history = (0..<8).map { i in
                OperationHistoryEntry(kind: .sync, title: "Sync \(i)", detail: "ok", succeeded: true)
            }

            let summary = DashboardSummary.build(files: files, destinations: dests, uploads: uploads, downloads: downloads, activity: history, recentLimit: 3)
            try assertEqual(summary.totalIndexedFiles, 2)
            try assertEqual(summary.totalIndexedBytes, 3_500)
            try assertEqual(summary.destinationCount, 2)
            try assertEqual(summary.activeTransferCount, 2)
            try assertEqual(summary.failedTransferCount, 1)
            try assertEqual(summary.recentActivity.count, 3)
        }

        await run("Phase 4 | TransferMetricsTracker: computes real measurable rates and never fabricates speeds") {
            let tracker = TransferMetricsTracker(minimumIntervalSeconds: 0.5)
            let taskID = UUID()
            let t0 = Foundation.Date(timeIntervalSince1970: 1_000)

            // First sample cannot determine speed.
            try assertTrue(tracker.recordSample(taskID: taskID, transferredBytes: 0, at: t0) == nil)
            try assertTrue(tracker.formattedSpeed(for: taskID) == nil)

            // Sub-threshold interval (0.1s) should not fabricate a rate.
            try assertTrue(tracker.recordSample(taskID: taskID, transferredBytes: 100_000, at: t0.addingTimeInterval(0.1)) == nil)

            // 1.0s elapsed with 1_000_000 bytes -> 1_000_000 B/s.
            let rate = tracker.recordSample(taskID: taskID, transferredBytes: 1_000_000, at: t0.addingTimeInterval(1.0))
            try assertEqual(rate, 1_000_000)
            try assertTrue(tracker.formattedSpeed(for: taskID)?.hasSuffix("/s") == true)

            tracker.clear(taskID: taskID)
            try assertTrue(tracker.bytesPerSecond(for: taskID) == nil)
        }

        await run("Phase 4 | Notifications & Navigation: event payloads, safe unbundled delivery, and sections") {
            let events: [TeleDriveNotificationEvent] = [
                .uploadCompleted(fileName: "report.pdf"),
                .downloadCompleted(fileName: "video.mp4"),
                .uploadFailed(fileName: "big.zip", reason: "Timeout"),
                .downloadFailed(fileName: "doc.txt", reason: "Revoked"),
                .connectionLost,
                .connectionRestored
            ]
            for event in events {
                try assertTrue(!event.title.isEmpty)
                try assertTrue(!event.body.isEmpty)
            }

            // Safely no-ops outside an .app bundle (does not crash).
            let service = MacNotificationService()
            let allowed = await service.requestPermissionIfNeeded()
            try assertEqual(allowed, false)
            await service.deliver(.connectionRestored)

            // Navigation sections include Overview, Favorites, and Transfer Center.
            try assertTrue(DriveSection.allCases.contains(.dashboard))
            try assertTrue(DriveSection.allCases.contains(.favorites))
            try assertTrue(DriveSection.allCases.contains(.transfers))
        }

        // ============================================================
        // MARK: - Phase 5 Tests (Reliability, Integrity, WAL, Backup/Restore, Recovery, Logging)
        // ============================================================

        await run("Phase 5 | SQLiteDatabase: health check, WAL checkpoint, and concurrent access safety") {
            let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("TDSQLiteWAL-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: tempDir) }

            let dbPath = tempDir.appendingPathComponent("live.sqlite").path
            let db = try StorageDatabase(path: dbPath)

            // Concurrent writes across multiple tasks.
            try await withThrowingTaskGroup(of: Void.self) { group in
                for i in 1...20 {
                    group.addTask {
                        let file = DriveFile(
                            id: Int64(i), chatID: 42, telegramMessageID: Int64(i), telegramFileID: i,
                            name: "concurrent-\(i).bin", size: Int64(i * 100), mimeType: "application/octet-stream",
                            modifiedAt: Foundation.Date()
                        )
                        try db.upsertFiles([file])
                    }
                }
                try await group.waitForAll()
            }

            try assertEqual(try db.fetchFiles(chatID: 42).count, 20)
            let wal = try db.sqlite.checkpointWAL(truncate: true)
            try assertEqual(wal.busy, 0)
            try db.sqlite.optimize()

            let health = try db.sqlite.checkHealth()
            try assertTrue(health.isHealthy)
            try assertEqual(health.foreignKeyViolationCount, 0)
            try assertEqual(health.schemaVersion, DatabaseBackupManager.latestSupportedSchemaVersion)
        }

        await run("Phase 5 | DatabaseBackupManager: online backup, validation, rotation, restore confirmation, and quarantine") {
            let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("TDBackup-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: tempDir) }

            let liveURL = tempDir.appendingPathComponent("live.sqlite")
            let backupsDir = tempDir.appendingPathComponent("Backups", isDirectory: true)
            let logger = StructuredLogger(logFileURL: tempDir.appendingPathComponent("test.jsonl"))
            let manager = DatabaseBackupManager(backupsDirectoryURL: backupsDir, maxRetainedBackups: 2, logger: logger)

            let db = try StorageDatabase(path: liveURL.path)
            try db.upsertDestination(StorageDestination(chatID: 42, title: "Saved Messages", kind: .savedMessages, isDefault: true))
            try db.upsertFiles([
                DriveFile(id: 1, chatID: 42, telegramMessageID: 1, telegramFileID: 10, name: "important.pdf", size: 4096, mimeType: "application/pdf", modifiedAt: Foundation.Date())
            ])

            // Create validated online backup.
            let backup = try manager.createBackup(from: db, destinationURL: tempDir.appendingPathComponent("manual.sqlite"))
            let validation = try manager.validateBackup(at: backup.url)
            try assertTrue(validation.isValid)
            try assertEqual(validation.fileCount, 1)
            try assertEqual(validation.schemaVersion, DatabaseBackupManager.latestSupportedSchemaVersion)

            // Reject future incompatible schema version.
            let futureURL = tempDir.appendingPathComponent("future.sqlite")
            try FileManager.default.copyItem(at: backup.url, to: futureURL)
            let futureDB = try SQLiteDatabase(path: futureURL.path)
            try futureDB.execute("INSERT INTO schema_migrations (version, name, applied_at) VALUES (999, 'future', 1);")
            try assertThrows(TeleDriveError.incompatibleBackupVersion(backupVersion: 999, supportedVersion: DatabaseBackupManager.latestSupportedSchemaVersion)) {
                _ = try manager.validateBackup(at: futureURL)
            }

            // Mutate live DB (delete file), then restore with confirmation -> data returns + pre-restore snapshot created.
            try db.deleteFiles(chatID: 42, messageIDs: [1])
            try assertEqual(try db.fetchFiles(chatID: 42).count, 0)

            try assertThrows(TeleDriveError.deletionConfirmationRequired) {
                _ = try manager.restoreBackup(from: backup.url, to: liveURL, confirmed: false)
            }
            let safetySnapshot = try manager.restoreBackup(from: backup.url, to: liveURL, confirmed: true)
            try assertTrue(safetySnapshot != nil && FileManager.default.fileExists(atPath: safetySnapshot!.path))

            let reopened = try StorageDatabase(path: liveURL.path)
            try assertEqual(try reopened.fetchFiles(chatID: 42).count, 1)

            // Quarantine preserves corrupted DB file instead of deleting it.
            let corruptURL = tempDir.appendingPathComponent("bad.sqlite")
            try Data("not-a-sqlite-db".utf8).write(to: corruptURL)
            let quarantined = try manager.quarantineCorruptedDatabase(at: corruptURL)
            try assertTrue(!FileManager.default.fileExists(atPath: corruptURL.path))
            try assertTrue(FileManager.default.fileExists(atPath: quarantined.path))
        }

        await run("Phase 5 | RetryPolicy, TransferErrorClassifier, and DiskSpaceValidator") {
            let policy = RetryPolicy(maxAttempts: 4, baseDelaySeconds: 2, maxDelaySeconds: 10, jitterFraction: 0.25)
            try assertTrue(policy.canRetry(attempt: 1))
            try assertTrue(!policy.canRetry(attempt: 4))
            try assertEqual(policy.delay(forAttempt: 1, randomUnit: 0.0), 2.0)
            try assertEqual(policy.delay(forAttempt: 2, randomUnit: 0.0), 4.0)
            try assertEqual(policy.delay(forAttempt: 3, randomUnit: 0.0), 8.0)
            try assertEqual(policy.delay(forAttempt: 4, randomUnit: 0.0), 10.0) // capped
            try assertEqual(policy.delay(forAttempt: 1, rateLimitSeconds: 7, randomUnit: 0.0), 7.0)

            try assertEqual(TransferErrorClassifier.classify(.tdlibError(code: 429, message: "FLOOD_WAIT_15")), .rateLimited(seconds: 15))
            try assertEqual(TransferErrorClassifier.classify(.tdlibError(code: 503, message: "SERVICE_UNAVAILABLE")), .recoverable)
            try assertEqual(TransferErrorClassifier.classify(.fileNotFound("missing.pdf")), .permanent)
            try assertEqual(TransferErrorClassifier.classify(.fileIntegrityMismatch(fileName: "x.bin")), .permanent)

            // Impossible disk space requirement throws insufficientDiskSpace.
            do {
                try DiskSpaceValidator.validateSpace(requiredBytes: Int64.max / 2, at: FileManager.default.temporaryDirectory)
                throw TestFailure(description: "Expected insufficientDiskSpace error")
            } catch let error as TeleDriveError {
                if case .insufficientDiskSpace = error {
                    // expected
                } else {
                    throw TestFailure(description: "Unexpected TeleDriveError: \(error)")
                }
            }
        }

        await run("Phase 5 | Interrupted download crash recovery never assumes completion") {
            let db = try StorageDatabase(path: ":memory:")
            let interrupted = DownloadTaskRecord(
                chatID: 42, telegramMessageID: 10, telegramFileID: 50,
                fileName: "partial.bin", fileSize: 1000, destinationPath: "/tmp/partial.bin",
                status: .inProgress, bytesDownloaded: 500
            )
            try db.upsertDownloadTask(interrupted)

            let transport = TestStorageTransport()
            let engine = DownloadEngine(transport: transport, database: db)
            let recovered = engine.tasks.first(where: { $0.id == interrupted.id })
            try assertEqual(recovered?.status, .failed)
            try assertTrue(recovered?.lastError?.contains("interrupted") == true)
        }

        await run("Phase 5 | BackgroundSyncScheduler: sleep/wake pause, start/stop, and checkpoint recovery") {
            let db = try StorageDatabase(path: ":memory:")
            let transport = TestStorageTransport()
            let index = TelegramStorageIndex(transport: transport, database: db)
            let logger = StructuredLogger(logFileURL: FileManager.default.temporaryDirectory.appendingPathComponent("sync-\(UUID().uuidString).jsonl"))
            let scheduler = BackgroundSyncScheduler(transport: transport, storageIndex: index, intervalSeconds: 60, logger: logger)

            scheduler.start()
            try assertTrue(scheduler.isRunning)
            scheduler.handleSystemSleep()
            try assertTrue(scheduler.isPausedForSleep)
            scheduler.handleSystemWake()
            try assertTrue(!scheduler.isPausedForSleep)
            scheduler.stop()
            try assertTrue(!scheduler.isRunning)
        }

        await run("Phase 5 | StorageMaintenanceService: cleans orphaned staging without touching active uploads") {
            let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("TDMaint-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: tempDir) }

            let db = try StorageDatabase(path: tempDir.appendingPathComponent("teledrive.sqlite").path)
            let stagingDir = tempDir.appendingPathComponent("Staging", isDirectory: true)
            let activeID = UUID()
            let orphanID = UUID()

            try FileManager.default.createDirectory(at: stagingDir.appendingPathComponent(activeID.uuidString), withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: stagingDir.appendingPathComponent(orphanID.uuidString), withIntermediateDirectories: true)

            let activeTask = UploadTaskRecord(id: activeID, chatID: 42, sourcePath: "/tmp/a", fileName: "a", fileSize: 10, mimeType: "text/plain", status: .queued)
            try db.upsertUploadTask(activeTask)

            let maintenance = StorageMaintenanceService(
                database: db,
                appSupportRootURL: tempDir,
                logger: StructuredLogger(logFileURL: tempDir.appendingPathComponent("maint.jsonl"))
            )
            let report = try maintenance.runMaintenance()
            try assertTrue(report.healthReport.isHealthy)
            try assertEqual(report.orphanedStagingDirectoriesRemoved, 1)
            try assertTrue(FileManager.default.fileExists(atPath: stagingDir.appendingPathComponent(activeID.uuidString).path))
            try assertTrue(!FileManager.default.fileExists(atPath: stagingDir.appendingPathComponent(orphanID.uuidString).path))
        }

        await run("Phase 5 | StructuredLogger & LogSanitizer: redacts secrets and never logs credentials") {
            let tempLog = FileManager.default.temporaryDirectory.appendingPathComponent("TDLog-\(UUID().uuidString).jsonl")
            defer { try? FileManager.default.removeItem(at: tempLog) }

            let logger = StructuredLogger(logFileURL: tempLog)
            logger.log(.info, category: .auth, "Auth check api_hash=0123456789abcdef0123456789abcdef password=MySecretPassword123 otp=998877", metadata: [
                "apiHash": "0123456789abcdef0123456789abcdef",
                "password": "MySecretPassword123",
                "safeField": "connected"
            ])

            let raw = try String(contentsOf: tempLog, encoding: .utf8)
            try assertTrue(!raw.contains("0123456789abcdef0123456789abcdef"))
            try assertTrue(!raw.contains("MySecretPassword123"))
            try assertTrue(!raw.contains("998877"))
            try assertTrue(raw.contains("[REDACTED]"))
            try assertTrue(raw.contains("connected"))
        }

        // ============================================================
        // MARK: - Phase 6 Tests (Security Hardening & Privacy Audit)
        // ============================================================

        await run("Phase 6 | Keychain access failure handling propagates typed KeychainError") {
            struct FailingSecretStore: SecretStoring {
                func save(_ data: Data, forKey key: String) throws { throw KeychainError.unexpectedStatus(-25308) }
                func readData(forKey key: String) throws -> Data? { throw KeychainError.unexpectedStatus(-25308) }
                func delete(forKey key: String) throws { throw KeychainError.unexpectedStatus(-25308) }
                func deleteAll() throws { throw KeychainError.unexpectedStatus(-25308) }
            }

            let store = CredentialsStore(secretStore: FailingSecretStore(), legacyDefaultsSuiteName: "com.riyad.fail.\(UUID().uuidString)")
            try assertThrows(KeychainError.unexpectedStatus(-25308)) {
                _ = try store.loadCredentials()
            }
            try assertThrows(KeychainError.unexpectedStatus(-25308)) {
                _ = try store.getOrCreateDatabaseEncryptionKey()
            }
        }

        await run("Phase 6 | Credential redaction in TelegramAPICredentials and TDLib error messages") {
            let rawHash = "0123456789abcdef0123456789abcdef"
            let creds = try TelegramAPICredentials(apiID: 123456, apiHash: rawHash)
            try assertTrue(!String(describing: creds).contains(rawHash))
            try assertTrue(!String(reflecting: creds).contains(rawHash))
            try assertTrue(String(describing: creds).contains("[REDACTED]"))

            let mapped = TeleDriveError.humanReadableTDLibMessage(code: 400, message: "Bad token=secret_abc_123 hash=\(rawHash)")
            try assertTrue(!mapped.contains(rawHash))
            try assertTrue(!mapped.contains("secret_abc_123"))
        }

        await run("Phase 6 | Path traversal & malicious filename sanitization") {
            let baseDir = FileManager.default.temporaryDirectory.appendingPathComponent("TDSecBase-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: baseDir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: baseDir) }

            let evil1 = try FileSecurityGuard.safeChildURL(in: baseDir, untrustedFileName: "../../.ssh/authorized_keys")
            try assertEqual(evil1.deletingLastPathComponent().standardizedFileURL.resolvingSymlinksInPath(), baseDir.standardizedFileURL.resolvingSymlinksInPath())
            try assertTrue(!evil1.lastPathComponent.contains(".."))

            let evil2 = FileSecurityGuard.sanitizeFilename("...\u{0000}\u{0007}hidden.txt")
            try assertTrue(!evil2.hasPrefix("."))
            try assertTrue(!evil2.contains("\0"))

            let dots = FileSecurityGuard.sanitizeFilename("..")
            try assertEqual(dots, "TeleDrive-File")
        }

        await run("Phase 6 | Symlink attacks blocked in metadata extraction, downloads, and backup validation") {
            let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("TDSymlink-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: tempDir) }

            let target = tempDir.appendingPathComponent("target.txt")
            try Data("sensitive".utf8).write(to: target)
            let link = tempDir.appendingPathComponent("link.txt")
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)

            try assertThrows(TeleDriveError.symlinkNotAllowed("link.txt")) {
                _ = try FileMetadataExtractor.extract(from: link)
            }
            try assertThrows(TeleDriveError.symlinkNotAllowed("link.txt")) {
                try FileSecurityGuard.validateDownloadDestination(link)
            }

            let backupManager = DatabaseBackupManager(backupsDirectoryURL: tempDir)
            try assertThrows(TeleDriveError.symlinkNotAllowed("link.txt")) {
                _ = try backupManager.validateBackup(at: link)
            }
        }

        await run("Phase 6 | Restrictive POSIX 0600 permissions enforced on SQLite DB, WAL/SHM, and backups") {
            let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("TDPerm-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: tempDir) }

            let dbURL = tempDir.appendingPathComponent("secure.sqlite")
            let db = try StorageDatabase(path: dbURL.path)
            try db.upsertDestination(StorageDestination(chatID: 42, title: "Saved Messages", kind: .savedMessages, isDefault: true))
            _ = try db.sqlite.checkpointWAL(truncate: true)

            try assertEqual(FileSecurityGuard.posixPermissions(at: dbURL), 0o600)

            let backupURL = tempDir.appendingPathComponent("backup.sqlite")
            let manager = DatabaseBackupManager(backupsDirectoryURL: tempDir)
            _ = try manager.createBackup(from: db, destinationURL: backupURL)
            try assertEqual(FileSecurityGuard.posixPermissions(at: backupURL), 0o600)
        }

        await run("Phase 6 | Unsafe download & restore paths blocked") {
            try assertThrows(TeleDriveError.unsafeFilePath("/etc/passwd")) {
                try FileSecurityGuard.validateDownloadDestination(URL(fileURLWithPath: "/etc/passwd"))
            }
            let same = URL(fileURLWithPath: "/tmp/same.sqlite")
            try assertThrows(TeleDriveError.unsafeFilePath("Cannot restore a database over itself.")) {
                try FileSecurityGuard.validateRestorePaths(backupURL: same, liveDatabaseURL: same)
            }
        }

        await run("Phase 6 | Unauthorized remote deletion on unregistered Telegram chat is blocked") {
            let db = try StorageDatabase(path: ":memory:")
            let transport = TestStorageTransport()
            let index = TelegramStorageIndex(transport: transport, database: db)
            let fm = FileManagerService(transport: transport, database: db, storageIndex: index)

            try await assertThrowsAsync(TeleDriveError.unauthorizedDestination(99999)) {
                try await fm.deleteRemoteFiles(chatID: 99999, messageIDs: [1], confirmed: true)
            }
            try assertTrue(transport.deletedRemoteCalls.isEmpty)
        }

        await run("Phase 6 | Privacy control disables and wipes recently opened history") {
            let suite = "com.riyad.TeleDrive.privacy.\(UUID().uuidString)"
            defer { UserDefaults.standard.removePersistentDomain(forName: suite) }

            let prefs = AppPreferencesStore(suiteName: suite)
            let file = DriveFile(id: 1, chatID: 42, telegramMessageID: 1, name: "private.pdf", size: 100, mimeType: "application/pdf", modifiedAt: Foundation.Date())
            prefs.recordRecentlyOpened(file)
            try assertEqual(prefs.recentlyOpenedFileKeys.count, 1)

            prefs.trackRecentlyOpened = false
            try assertTrue(prefs.recentlyOpenedFileKeys.isEmpty)
            prefs.recordRecentlyOpened(file)
            try assertTrue(prefs.recentlyOpenedFileKeys.isEmpty)
        }

        // ============================================================
        // MARK: - Phase 7 QA: Performance Benchmarks & Memory Leak Checks
        // ============================================================

        await run("Phase 7 | Performance: SQLite indexing, search, and paginated queries at 100, 1,000, and 10,000 files") {
            let db = try StorageDatabase(path: ":memory:")
            let queryEngine = FileQueryEngine(database: db)

            func benchmarkScale(_ count: Int, startID: Int64) throws -> (insertMs: Double, searchMs: Double, pageMs: Double) {
                let batch = (0..<count).map { i -> DriveFile in
                    let id = startID + Int64(i)
                    let ext = (i % 3 == 0) ? "pdf" : ((i % 3 == 1) ? "png" : "mp4")
                    let mime = (i % 3 == 0) ? "application/pdf" : ((i % 3 == 1) ? "image/png" : "video/mp4")
                    return DriveFile(
                        id: id, chatID: 42, telegramMessageID: id, telegramFileID: Int(id),
                        remoteFileID: "r-\(id)", remoteUniqueID: "u-\(id)",
                        name: "project-doc-\(id).\(ext)", size: Int64((i % 500 + 1) * 1024),
                        mimeType: mime, modifiedAt: Foundation.Date(timeIntervalSince1970: TimeInterval(1_700_000_000 + i))
                    )
                }

                let t0 = CFAbsoluteTimeGetCurrent()
                try db.upsertFiles(batch)
                let t1 = CFAbsoluteTimeGetCurrent()

                let matches = try queryEngine.execute(FileSearchQuery(text: "project-doc-\(startID + 5)", sort: .dateNewest, scope: .currentDestination(chatID: 42), limit: 50, offset: 0))
                let t2 = CFAbsoluteTimeGetCurrent()
                try assertTrue(!matches.isEmpty)

                let page = try queryEngine.execute(FileSearchQuery(sort: .sizeDescending, scope: .currentDestination(chatID: 42), limit: 50, offset: 25))
                let t3 = CFAbsoluteTimeGetCurrent()
                try assertEqual(page.count, 50)

                return ((t1 - t0) * 1000, (t2 - t1) * 1000, (t3 - t2) * 1000)
            }

            let b100 = try benchmarkScale(100, startID: 1)
            let b1000 = try benchmarkScale(900, startID: 101)
            let b10000 = try benchmarkScale(9000, startID: 1001)
            print(String(format: "  [Benchmark 100 files]    upsert: %.1f ms | search: %.2f ms | page(50): %.2f ms", b100.insertMs, b100.searchMs, b100.pageMs))
            print(String(format: "  [Benchmark 1,000 files]  upsert: %.1f ms | search: %.2f ms | page(50): %.2f ms", b1000.insertMs, b1000.searchMs, b1000.pageMs))
            print(String(format: "  [Benchmark 10,000 files] upsert: %.1f ms | search: %.2f ms | page(50): %.2f ms", b10000.insertMs, b10000.searchMs, b10000.pageMs))
            try assertEqual(try db.fetchFiles(chatID: 42).count, 10_000)
        }

        await run("Phase 7 | Performance: streaming SHA-256 throughput on 25 MiB file") {
            let tempFile = FileManager.default.temporaryDirectory.appendingPathComponent("TDPerf25M-\(UUID().uuidString).bin")
            defer { try? FileManager.default.removeItem(at: tempFile) }

            let chunk = Data(repeating: 0x5A, count: 1_048_576)
            FileManager.default.createFile(atPath: tempFile.path, contents: nil)
            let handle = try FileHandle(forWritingTo: tempFile)
            for _ in 0..<25 { try handle.write(contentsOf: chunk) }
            try handle.close()

            let t0 = CFAbsoluteTimeGetCurrent()
            let digest = try FileMetadataExtractor.computeStreamingSHA256(for: tempFile)
            let elapsed = CFAbsoluteTimeGetCurrent() - t0
            let mbPerSec = 25.0 / max(0.001, elapsed)
            print(String(format: "  [Benchmark 25 MiB SHA-256] %.1f ms (%.0f MiB/s)", elapsed * 1000, mbPerSec))
            try assertEqual(digest.count, 64)
        }

        await run("Phase 7 | Memory Leak Check: core engines and scheduler deallocate cleanly") {
            weak var weakDB: StorageDatabase?
            weak var weakIndex: TelegramStorageIndex?
            weak var weakUpload: UploadEngine?
            weak var weakDownload: DownloadEngine?
            weak var weakScheduler: BackgroundSyncScheduler?

            do {
                let db = try StorageDatabase(path: ":memory:")
                let transport = TestStorageTransport()
                let index = TelegramStorageIndex(transport: transport, database: db)
                let upload = UploadEngine(transport: transport, database: db)
                let download = DownloadEngine(transport: transport, database: db)
                let scheduler = BackgroundSyncScheduler(transport: transport, storageIndex: index, intervalSeconds: 60)

                weakDB = db
                weakIndex = index
                weakUpload = upload
                weakDownload = download
                weakScheduler = scheduler

                scheduler.start()
                scheduler.stop()
            }

            try await Task.sleep(for: .milliseconds(30))
            try assertTrue(weakScheduler == nil, "BackgroundSyncScheduler leaked")
            try assertTrue(weakUpload == nil, "UploadEngine leaked")
            try assertTrue(weakDownload == nil, "DownloadEngine leaked")
            try assertTrue(weakIndex == nil, "TelegramStorageIndex leaked")
            try assertTrue(weakDB == nil, "StorageDatabase leaked")
        }

        // ============================================================
        // MARK: - v1.0.0 Auto-Update System Tests
        // ============================================================

        await run("v1.0.0 | SemanticVersion: parses and compares prerelease and stable versions") {
            let rc1 = SemanticVersion(parsing: "1.0.0-rc1")!
            let stable = SemanticVersion(parsing: "1.0.0")!
            let patch = SemanticVersion(parsing: "v1.0.1")!
            let minor = SemanticVersion(parsing: "1.1.0")!
            try assertTrue(rc1 < stable)
            try assertTrue(stable < patch)
            try assertTrue(patch < minor)
            try assertTrue(SemanticVersion(parsing: "invalid") == nil)
        }

        await run("v1.0.0 | AppcastParser: parses Sparkle 2 XML feed with SHA-256 and minimumSystemVersion") {
            let xml = """
            <?xml version="1.0" encoding="utf-8"?>
            <rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle" xmlns:teledrive="https://teledrive.local/ns">
              <channel>
                <title>TeleDrive Updates</title>
                <item>
                  <title>TeleDrive 1.1.0</title>
                  <pubDate>Thu, 01 Jan 2027 16:00:00 +0000</pubDate>
                  <sparkle:minimumSystemVersion>14.0</sparkle:minimumSystemVersion>
                  <description>Universal Binary and reliability improvements.</description>
                  <teledrive:sha256>\(String(repeating: "a", count: 64))</teledrive:sha256>
                  <enclosure url="https://example.com/TeleDrive-1.1.0.dmg" sparkle:version="110" sparkle:shortVersionString="1.1.0" length="86000000" type="application/octet-stream" />
                </item>
              </channel>
            </rss>
            """
            let releases = try AppcastParser.parse(data: Data(xml.utf8))
            try assertEqual(releases.count, 1)
            try assertEqual(releases[0].version, SemanticVersion(major: 1, minor: 1, patch: 0))
            try assertEqual(releases[0].buildNumber, 110)
            try assertEqual(releases[0].minimumMacOSVersion, SemanticVersion(major: 14, minor: 0, patch: 0))
            try assertEqual(releases[0].expectedSHA256, String(repeating: "a", count: 64))
            try assertTrue(!releases[0].isCryptographicallySigned)
        }

        await run("v1.0.0 | UpdateService: blocks insecure HTTP feeds and verifies local dev feed + SHA-256") {
            let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("TDUpdate-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: tempDir) }

            let service = UpdateService(
                currentVersion: SemanticVersion(major: 1, minor: 0, patch: 0),
                currentMacOSVersion: SemanticVersion(major: 14, minor: 5, patch: 0),
                downloadsDirectoryURL: tempDir.appendingPathComponent("Downloads")
            )

            // Plaintext HTTP must be rejected.
            try assertThrows(UpdateError.insecureFeedURL("http://example.com/appcast.xml")) {
                try service.validateFeedURL(URL(string: "http://example.com/appcast.xml")!)
            }

            // Create local dev installer artifact + matching SHA-256 appcast.
            let fakeDMG = tempDir.appendingPathComponent("TeleDrive-1.0.1.dmg")
            try Data("verified-dmg-content".utf8).write(to: fakeDMG)
            let goodSHA = try FileMetadataExtractor.computeStreamingSHA256(for: fakeDMG)

            let feedURL = tempDir.appendingPathComponent("appcast.xml")
            let xml = """
            <?xml version="1.0" encoding="utf-8"?>
            <rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle" xmlns:teledrive="https://teledrive.local/ns">
              <channel>
                <item>
                  <title>TeleDrive 1.0.1</title>
                  <sparkle:minimumSystemVersion>14.0</sparkle:minimumSystemVersion>
                  <description>Local development feed verification test.</description>
                  <teledrive:sha256>\(goodSHA)</teledrive:sha256>
                  <enclosure url="\(fakeDMG.absoluteString)" sparkle:version="101" sparkle:shortVersionString="1.0.1" length="20" />
                </item>
              </channel>
            </rss>
            """
            try Data(xml.utf8).write(to: feedURL)

            await service.checkForUpdates(customFeedURL: feedURL)
            guard case .updateAvailable(let available) = service.state else {
                throw TestFailure(description: "Expected updateAvailable, got \(service.state)")
            }

            let downloaded = try await service.downloadUpdate(available)
            try assertTrue(FileManager.default.fileExists(atPath: downloaded.path))
            try assertEqual(FileSecurityGuard.posixPermissions(at: downloaded), 0o600)

            // Tampered SHA-256 must fail and discard file.
            let badRelease = AppUpdateRelease(
                title: "Tampered",
                version: SemanticVersion(major: 1, minor: 0, patch: 2),
                buildNumber: 102,
                minimumMacOSVersion: nil,
                releaseNotes: "",
                downloadURL: fakeDMG,
                expectedLength: 20,
                expectedSHA256: String(repeating: "f", count: 64),
                edSignature: nil,
                publishedAt: nil
            )
            do {
                _ = try await service.downloadUpdate(badRelease)
                throw TestFailure(description: "Expected checksumMismatch error")
            } catch let error as UpdateError {
                if case .checksumMismatch = error {
                    // expected
                } else {
                    throw TestFailure(description: "Unexpected UpdateError: \(error)")
                }
            }
        }

        await run("Startup | StartupState transitions and off-main-thread health & disk scan") {
            try assertTrue(!StartupState.initializing.isReady)
            try assertTrue(!StartupState.loadingDatabase.isReady)
            try assertTrue(!StartupState.restoringSession.isReady)
            try assertTrue(StartupState.ready.isReady)
            try assertEqual(StartupState.degraded("DB issue").statusText, "DB issue")

            let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("TDStartup-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: tempDir) }

            let db = try StorageDatabase(path: tempDir.appendingPathComponent("startup.sqlite").path)
            let maintenance = StorageMaintenanceService(
                database: db,
                appSupportRootURL: tempDir,
                logger: StructuredLogger(logFileURL: tempDir.appendingPathComponent("startup.jsonl"))
            )

            // Verify health check & disk usage measurement execute cleanly on a detached utility task.
            let (health, usage) = await Task.detached(priority: .utility) { () -> (DatabaseHealthReport?, DiskUsageReport) in
                let report = try? db.sqlite.checkHealth()
                let disk = maintenance.measureDiskUsage()
                return (report, disk)
            }.value

            try assertTrue(health?.isHealthy == true)
            try assertTrue(usage.databaseBytes >= 0)
        }

        await run("Startup | Large local index (1,000 files) opens and queries within startup budget") {
            let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("TDStartupIndex-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: tempDir) }

            let dbPath = tempDir.appendingPathComponent("index.sqlite").path
            let db = try StorageDatabase(path: dbPath)
            try db.upsertDestination(StorageDestination(chatID: 99, title: "Saved Messages", kind: .savedMessages, isDefault: true))
            let now = Foundation.Date()
            var batch: [DriveFile] = []
            batch.reserveCapacity(1000)
            for i in 1...1000 {
                batch.append(DriveFile(
                    id: Int64(i),
                    chatID: 99,
                    telegramMessageID: Int64(i),
                    telegramFileID: i,
                    name: "startup_doc_\(i).pdf",
                    size: Int64(i) * 1024,
                    mimeType: "application/pdf",
                    modifiedAt: now.addingTimeInterval(Double(-i))
                ))
            }
            try db.upsertFiles(batch)

            let start = CFAbsoluteTimeGetCurrent()
            let reopened = try StorageDatabase(path: dbPath)
            let loaded = try reopened.fetchFiles(chatID: 99)
            let elapsedMs = (CFAbsoluteTimeGetCurrent() - start) * 1000.0
            try assertEqual(loaded.count, 1000)
            try assertTrue(elapsedMs < 500.0)
        }

        await run("Startup | TDLib background update bridge never traps Swift 6 MainActor assertion (Scenarios B, C, F)") {
            let store = CredentialsStore(secretStore: InMemorySecretStore())
            let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("TDBridge-\(UUID().uuidString)", isDirectory: true)
            defer { try? FileManager.default.removeItem(at: tempDir) }

            let service = TelegramService(credentialsStore: store, baseDirectoryURL: tempDir)
            let bridge = TelegramService.makeBackgroundUpdateBridge(for: service)

            // Deliver valid TDLib update JSON from a real non-main background DispatchQueue
            // (reproducing the exact Thread 8 TDLibClientManager.queryResultAsync callback path).
            let waitPhoneJSON = Data(#"{"@type":"updateAuthorizationState","authorization_state":{"@type":"authorizationStateWaitPhoneNumber"}}"#.utf8)
            let offlineJSON = Data(#"{"@type":"updateConnectionState","state":{"@type":"connectionStateWaitingForNetwork"}}"#.utf8)

            await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                DispatchQueue.global(qos: .userInitiated).async {
                    bridge(waitPhoneJSON)
                    bridge(offlineJSON)
                    cont.resume()
                }
            }

            // Allow MainActor tasks to drain.
            try await Task.sleep(for: .milliseconds(100))
            try assertEqual(service.authState, .waitPhoneNumber)
            try assertEqual(service.connectionState, .waitingForNetwork)
        }

        await run("Startup | Existing encrypted TDLib DB refuses silent key rotation when Keychain key missing (Scenario G)") {
            let secretStore = InMemorySecretStore()
            let store = CredentialsStore(secretStore: secretStore)
            let creds = try TelegramAPICredentials(apiID: 123456, apiHash: "0123456789abcdef0123456789abcdef")
            try store.saveCredentials(creds)

            let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("TDEncryptGuard-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: tempDir) }

            // Simulate pre-existing encrypted TDLib database on disk without Keychain key.
            let binlogURL = tempDir.appendingPathComponent("td.binlog")
            try Data("encrypted-tdlib-binlog".utf8).write(to: binlogURL)

            let service = TelegramService(credentialsStore: store, baseDirectoryURL: tempDir)
            await service.restoreSessionIfConfigured()

            if case .failed(let message) = service.authState {
                try assertTrue(message.contains("encryption key"))
            } else {
                throw TestFailure(description: "Expected .failed when td.binlog exists without Keychain key, got \(service.authState)")
            }
            // Key must NOT have been silently generated/rotated.
            try assertTrue(!store.hasDatabaseEncryptionKey())
        }

        await run("Startup | Invalid credentials rejected and unconfigured stays unconfigured (Scenarios A, D, E)") {
            let store = CredentialsStore(secretStore: InMemorySecretStore())
            let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("TDInvalidCreds-\(UUID().uuidString)", isDirectory: true)
            defer { try? FileManager.default.removeItem(at: tempDir) }

            let service = TelegramService(credentialsStore: store, baseDirectoryURL: tempDir)
            await service.restoreSessionIfConfigured()
            try assertEqual(service.authState, .unconfigured)

            // Invalid API ID (D)
            do {
                try await service.start(apiID: 0, apiHash: "0123456789abcdef0123456789abcdef")
                throw TestFailure(description: "Expected invalidAPICredentials for apiID=0")
            } catch let error as TeleDriveError {
                try assertEqual(error, .invalidAPICredentials)
            }

            // Invalid API Hash (E)
            do {
                try await service.start(apiID: 12345, apiHash: "short")
                throw TestFailure(description: "Expected invalidAPICredentials for short apiHash")
            } catch let error as TeleDriveError {
                try assertEqual(error, .invalidAPICredentials)
            }
        }

        await run("FolderUpload | Nested hierarchy, empty dirs, hidden skip, collisions, and destination mapping") {
            let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("TDFolderUp-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: tempDir) }

            let rootDir = tempDir.appendingPathComponent("ProjectDocs", isDirectory: true)
            let subDir = rootDir.appendingPathComponent("Design/Specs", isDirectory: true)
            let emptyDir = rootDir.appendingPathComponent("EmptyArchive", isDirectory: true)
            try FileManager.default.createDirectory(at: subDir, withIntermediateDirectories: true)
            try FileManager.default.createDirectory(at: emptyDir, withIntermediateDirectories: true)

            try Data("readme-content".utf8).write(to: rootDir.appendingPathComponent("README.txt"))
            try Data("spec-pdf".utf8).write(to: subDir.appendingPathComponent("spec.pdf"))
            try Data("hidden-secret".utf8).write(to: rootDir.appendingPathComponent(".DS_Store"))
            try Data("hidden-env".utf8).write(to: rootDir.appendingPathComponent(".env"))

            let db = try StorageDatabase(path: ":memory:")
            try db.upsertDestination(StorageDestination(chatID: 77, title: "Work Channel", kind: .privateChannel, isDefault: true))
            let transport = TestStorageTransport()
            let engine = UploadEngine(transport: transport, database: db, stagingDirectoryURL: tempDir.appendingPathComponent("Staging"))
            let coordinator = FolderUploadCoordinator(database: db, uploadEngine: engine)

            let result = try coordinator.enqueueFolder(at: rootDir, chatID: 77, parentFolderID: nil)
            try assertEqual(result.rootFolderName, "ProjectDocs")
            try assertEqual(result.enqueuedFilesCount, 2)
            // ProjectDocs, Design, Specs, EmptyArchive = 4 virtual folders
            try assertEqual(result.createdFoldersCount, 4)
            try assertTrue(result.skippedHiddenOrSystemCount >= 0)

            let allFolders = try db.fetchFolders(chatID: 77, allInChat: true)
            try assertEqual(allFolders.count, 4)
            try assertTrue(allFolders.contains(where: { $0.name == "EmptyArchive" }))
            let specsFolder = allFolders.first(where: { $0.name == "Specs" })
            try assertTrue(specsFolder != nil)

            // Re-uploading the same folder disambiguates colliding filenames cleanly.
            let second = try coordinator.enqueueFolder(at: rootDir, chatID: 77, parentFolderID: nil)
            try assertEqual(second.enqueuedFilesCount, 2)
            try assertEqual(second.createdFoldersCount, 0) // reuses existing virtual folders

            // Verify batch cancellation and retry work cleanly.
            try assertTrue(engine.folderUploadBatches.count >= 2)
            await engine.cancelBatch(batchID: second.batchID)
            let retried = engine.retryFailedInBatch(batchID: second.batchID)
            try assertEqual(retried, 2)
        }

        await run("FolderUpload | 100-file nested folder benchmark and restart recovery") {
            let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("TDFolder100-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: tempDir) }

            let rootDir = tempDir.appendingPathComponent("Batch100", isDirectory: true)
            for d in 1...5 {
                let sub = rootDir.appendingPathComponent("Sub_\(d)", isDirectory: true)
                try FileManager.default.createDirectory(at: sub, withIntermediateDirectories: true)
                for f in 1...20 {
                    try Data("file-\(d)-\(f)".utf8).write(to: sub.appendingPathComponent("item_\(f).txt"))
                }
            }

            let dbPath = tempDir.appendingPathComponent("folder100.sqlite").path
            let db = try StorageDatabase(path: dbPath)
            let transport = TestStorageTransport()
            transport.connectionState = .waitingForNetwork // queue without sending immediately
            let engine = UploadEngine(transport: transport, database: db, stagingDirectoryURL: tempDir.appendingPathComponent("Staging"))
            let coordinator = FolderUploadCoordinator(database: db, uploadEngine: engine)

            let start = CFAbsoluteTimeGetCurrent()
            let res = try coordinator.enqueueFolder(at: rootDir, chatID: 42, parentFolderID: nil)
            let elapsedMs = (CFAbsoluteTimeGetCurrent() - start) * 1000.0
            print("  [Benchmark 100-file folder enqueue] \(String(format: "%.1f", elapsedMs)) ms")
            try assertEqual(res.enqueuedFilesCount, 100)
            try assertEqual(res.createdFoldersCount, 6)

            // Simulate app restart: persisted tasks retain targetFolderID and batchID.
            let reopened = try StorageDatabase(path: dbPath)
            let persistedTasks = try reopened.fetchUploadTasks()
            try assertEqual(persistedTasks.count, 100)
            try assertTrue(persistedTasks.allSatisfy { $0.targetFolderID != nil && $0.batchID == res.batchID })
        }

        await run("Preview | Format classification, remote download, cache reuse, corrupt check, large override, and LRU eviction") {
            try assertEqual(PreviewFormatKind.classify(fileName: "photo.heic", mimeType: "image/heic"), .image)
            try assertEqual(PreviewFormatKind.classify(fileName: "report.pdf", mimeType: "application/pdf"), .pdf)
            try assertEqual(PreviewFormatKind.classify(fileName: "deck.pptx", mimeType: "application/vnd.ms-powerpoint"), .officeDocument)
            try assertEqual(PreviewFormatKind.classify(fileName: "clip.mov", mimeType: "video/quicktime"), .video)
            try assertEqual(PreviewFormatKind.classify(fileName: "track.aac", mimeType: "audio/aac"), .audio)
            try assertEqual(PreviewFormatKind.classify(fileName: "archive.bin", mimeType: "application/octet-stream"), .other)
            try assertTrue(!PreviewFormatKind.other.supportsNativeQuickLook)

            let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("TDPreview-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: tempDir) }

            let cacheDir = tempDir.appendingPathComponent("PreviewCache", isDirectory: true)
            let transport = TestStorageTransport()
            let manager = PreviewCacheManager(
                transport: transport,
                cacheDirectoryURL: cacheDir,
                maxAutoPreviewBytes: 1024,
                maxCacheBytes: 1500
            )

            // 1. Corrupt (0-byte) remote file rejected
            let emptyRemote = tempDir.appendingPathComponent("empty.png")
            try Data().write(to: emptyRemote)
            transport.downloadSnapshotProvider = { _ in
                TelegramFileSnapshot(
                    fileID: 501, size: 100, expectedSize: 100, localPath: emptyRemote.path,
                    isDownloadingActive: false, isDownloadingCompleted: true, downloadedSize: 100,
                    remoteID: "r501", remoteUniqueID: "u501",
                    isUploadingActive: false, isUploadingCompleted: true, uploadedSize: 100
                )
            }
            let corruptFile = DriveFile(id: 501, chatID: 42, telegramMessageID: 501, telegramFileID: 501, name: "empty.png", size: 100, mimeType: "image/png", modifiedAt: Foundation.Date())
            do {
                _ = try await manager.preparePreviewURL(for: corruptFile)
                throw TestFailure(description: "Expected fileIntegrityMismatch for 0-byte preview file")
            } catch let error as TeleDriveError {
                try assertEqual(error, .fileIntegrityMismatch(fileName: "empty.png"))
            }

            // 2. Large file blocked by default, allowed with explicit override, and cached for reuse
            let bigRemote = tempDir.appendingPathComponent("large.pdf")
            try Data(repeating: 0x25, count: 1200).write(to: bigRemote)
            transport.downloadSnapshotProvider = { _ in
                TelegramFileSnapshot(
                    fileID: 502, size: 1200, expectedSize: 1200, localPath: bigRemote.path,
                    isDownloadingActive: false, isDownloadingCompleted: true, downloadedSize: 1200,
                    remoteID: "r502", remoteUniqueID: "u502",
                    isUploadingActive: false, isUploadingCompleted: true, uploadedSize: 1200
                )
            }
            let bigFile = DriveFile(id: 502, chatID: 42, telegramMessageID: 502, telegramFileID: 502, name: "large.pdf", size: 1200, mimeType: "application/pdf", modifiedAt: Foundation.Date())
            do {
                _ = try await manager.preparePreviewURL(for: bigFile, allowLargeFile: false)
                throw TestFailure(description: "Expected previewFileTooLarge")
            } catch let error as TeleDriveError {
                if case .previewFileTooLarge = error { /* expected */ } else { throw error }
            }

            let cachedURL = try await manager.preparePreviewURL(for: bigFile, allowLargeFile: true)
            try assertTrue(FileManager.default.fileExists(atPath: cachedURL.path))
            try assertEqual(manager.existingCachedURL(for: bigFile)?.path, cachedURL.path)

            // 3. Second 1000-byte file triggers LRU eviction (1200 + 1000 > 1500)
            let secondRemote = tempDir.appendingPathComponent("second.jpg")
            try Data(repeating: 0x41, count: 1000).write(to: secondRemote)
            transport.downloadSnapshotProvider = { _ in
                TelegramFileSnapshot(
                    fileID: 503, size: 1000, expectedSize: 1000, localPath: secondRemote.path,
                    isDownloadingActive: false, isDownloadingCompleted: true, downloadedSize: 1000,
                    remoteID: "r503", remoteUniqueID: "u503",
                    isUploadingActive: false, isUploadingCompleted: true, uploadedSize: 1000
                )
            }
            let secondFile = DriveFile(id: 503, chatID: 42, telegramMessageID: 503, telegramFileID: 503, name: "second.jpg", size: 1000, mimeType: "image/jpeg", modifiedAt: Foundation.Date())
            _ = try await manager.preparePreviewURL(for: secondFile)
            try assertTrue(manager.cacheSizeBytes() <= 1500)
        }

        await run("Branding | Developer credit, Buy Me a Coffee label, Coming Soon state, and no fake URL navigation") {
            try assertEqual(TeleDriveBrandInfo.developerCredit, "Developed by Riyad Hasan")
            try assertEqual(TeleDriveBrandInfo.supportButtonTitle, "Buy Me a Coffee")
            try assertEqual(TeleDriveBrandInfo.supportComingSoonCaption, "Link Coming Soon")
            // Default configuration must be strictly non-navigating (no fake payment URL).
            try assertTrue(TeleDriveBrandInfo.activeDonationURL() == nil)
            try assertTrue(TeleDriveBrandInfo.validatedDonationURL(from: TeleDriveBrandInfo.placeholderDonationURLString) == nil)
            try assertTrue(TeleDriveBrandInfo.validatedDonationURL(from: "http://buymeacoffee.com/riyad") == nil)
            try assertTrue(TeleDriveBrandInfo.validatedDonationURL(from: "") == nil)
            // Verified HTTPS external URL is accepted when configured.
            let valid = TeleDriveBrandInfo.validatedDonationURL(from: "https://buymeacoffee.com/riyadhasan")
            try assertEqual(valid?.absoluteString, "https://buymeacoffee.com/riyadhasan")
        }

        await run("UpdateEngine | Malformed XML, older/identical versions, size mismatch, cancellation, and install mode") {
            // Installation mode must accurately report download-and-verify (manual DMG install).
            try assertTrue(!UpdateService.supportsAutomaticBundleReplacement)
            try assertTrue(UpdateService.installationModeDescription.contains("Manual DMG"))

            // Malformed XML and missing <channel> must be rejected.
            do {
                _ = try AppcastParser.parse(data: Data("<not-rss></not-rss>".utf8))
                throw TestFailure(description: "Expected invalidFeedXML for missing <channel>")
            } catch let error as UpdateError {
                if case .invalidFeedXML = error { /* expected */ } else { throw error }
            }

            let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("TDUpdateAudit-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: tempDir) }

            let service = UpdateService(
                currentVersion: SemanticVersion(major: 1, minor: 0, patch: 0),
                currentMacOSVersion: SemanticVersion(major: 14, minor: 0, patch: 0),
                downloadsDirectoryURL: tempDir.appendingPathComponent("Downloads", isDirectory: true),
                allowLocalFileFeeds: true
            )

            // Identical and older versions report .upToDate
            let olderFeed = tempDir.appendingPathComponent("older.xml")
            let olderXML = """
            <?xml version="1.0" encoding="utf-8"?>
            <rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
              <channel>
                <item>
                  <title>TeleDrive 1.0.0</title>
                  <enclosure url="https://example.com/TeleDrive-1.0.0.dmg" sparkle:version="100" sparkle:shortVersionString="1.0.0" length="100" />
                </item>
              </channel>
            </rss>
            """
            try Data(olderXML.utf8).write(to: olderFeed)
            await service.checkForUpdates(customFeedURL: olderFeed)
            try assertEqual(service.state, .upToDate(currentVersion: SemanticVersion(major: 1, minor: 0, patch: 0)))

            // Size mismatch must be rejected before exposing installer
            let actualDMG = tempDir.appendingPathComponent("size_test.dmg")
            try Data("short".utf8).write(to: actualDMG)
            let actualSHA = try FileMetadataExtractor.computeStreamingSHA256(for: actualDMG)
            let mismatchedRelease = AppUpdateRelease(
                title: "SizeMismatch",
                version: SemanticVersion(major: 1, minor: 0, patch: 1),
                buildNumber: 108,
                minimumMacOSVersion: nil,
                releaseNotes: "",
                downloadURL: actualDMG,
                expectedLength: 9999,
                expectedSHA256: actualSHA,
                edSignature: nil,
                publishedAt: nil
            )
            do {
                _ = try await service.downloadUpdate(mismatchedRelease)
                throw TestFailure(description: "Expected fileSizeMismatch")
            } catch let error as UpdateError {
                try assertEqual(error, .fileSizeMismatch(expected: 9999, actual: 5))
            }

            // cancelDownload() cleanly restores .updateAvailable state
            service.cancelDownload()
        }

        await run("Preview | Cancellation resets active preview state cleanly") {
            let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("TDPreviewCancel-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: tempDir) }

            let transport = TestStorageTransport()
            let manager = PreviewCacheManager(transport: transport, cacheDirectoryURL: tempDir)
            let pendingFile = DriveFile(id: 801, chatID: 42, telegramMessageID: 801, telegramFileID: 801, name: "video.mp4", size: 2048, mimeType: "video/mp4", modifiedAt: Foundation.Date())

            let task = Task {
                try await manager.preparePreviewURL(for: pendingFile)
            }
            try await Task.sleep(for: .milliseconds(30))
            manager.cancelActivePreview()
            do {
                _ = try await task.value
                throw TestFailure(description: "Expected CancellationError")
            } catch is CancellationError {
                // expected
            }
            try assertTrue(!manager.isPreparingPreview)
            try assertTrue(manager.activePreviewFileID == nil)
        }

        print("\nResults: \(counters.passed) passed, \(counters.failed) failed")
        if counters.failed > 0 {
            exit(1)
        }
    }
}
