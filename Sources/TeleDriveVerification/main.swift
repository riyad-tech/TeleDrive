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
    var sendDocumentError: Swift.Error?
    var downloadSnapshotProvider: ((Int) -> TelegramFileSnapshot)?

    func resolveSavedMessagesChat() async throws -> StorageDestination {
        StorageDestination(chatID: savedMessagesChatID, title: "Saved Messages", kind: .savedMessages, isDefault: true)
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
            try assertEqual(try db.schemaVersion(), 1)
            // Running migrations again is a no-op.
            try db.sqlite.migrate(StorageDatabase.migrations)
            try assertEqual(try db.schemaVersion(), 1)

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

        print("\nResults: \(passed) passed, \(failed) failed")
        if failed > 0 {
            exit(1)
        }
    }
}
