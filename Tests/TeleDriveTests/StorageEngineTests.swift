import Combine
import Foundation
import Testing
@testable import TeleDriveCore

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

@Suite("Phase 2 Storage Engine Tests")
@MainActor
struct StorageEngineTests {
    @Test("SQLite migrations apply cleanly and persist files with duplicate detection")
    func sqliteMigrationsAndDuplicates() throws {
        let db = try StorageDatabase(path: ":memory:")
        #expect(try db.schemaVersion() == 2)

        let f1 = DriveFile(id: 10, chatID: 42, telegramMessageID: 10, telegramFileID: 1, remoteFileID: "r1", remoteUniqueID: "uniq-a", name: "report.pdf", size: 2048, mimeType: "application/pdf", modifiedAt: Date())
        let f2 = DriveFile(id: 11, chatID: 42, telegramMessageID: 11, telegramFileID: 2, remoteFileID: "r2", remoteUniqueID: "uniq-a", name: "report-copy.pdf", size: 2048, mimeType: "application/pdf", modifiedAt: Date())
        try db.upsertFiles([f1, f2])

        let fetched = try db.fetchFiles(chatID: 42)
        #expect(fetched.count == 2)
        #expect(fetched.allSatisfy(\.isDuplicate))
    }

    @Test("UploadEngine transitions queued -> inProgress -> completed only after Telegram confirms")
    func uploadEngineLifecycle() async throws {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("TDUpload-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let sampleFile = tempDir.appendingPathComponent("notes.txt")
        let payload = Data("Hello TeleDrive Phase 2".utf8)
        try payload.write(to: sampleFile)

        let db = try StorageDatabase(path: ":memory:")
        let transport = TestStorageTransport()
        let engine = UploadEngine(transport: transport, database: db, stagingDirectoryURL: tempDir.appendingPathComponent("Staging"))

        let created = try engine.enqueue(urls: [sampleFile], chatID: 42)
        #expect(created.count == 1)
        try await Task.sleep(for: .milliseconds(50))

        // Still in progress until Telegram confirms updateMessageSendSucceeded!
        let inFlight = try #require(engine.tasks.first)
        #expect(inFlight.status == .inProgress)
        let tempMsgID = try #require(inFlight.telegramTemporaryMessageID)
        let fileID = try #require(inFlight.telegramFileID)

        // Emit progress update.
        transport.eventSubject.send(.fileUpdated(TelegramFileSnapshot(
            fileID: fileID, size: Int64(payload.count), expectedSize: Int64(payload.count),
            localPath: "", isDownloadingActive: false, isDownloadingCompleted: false, downloadedSize: 0,
            remoteID: "", remoteUniqueID: "", isUploadingActive: true, isUploadingCompleted: false, uploadedSize: 10
        )))
        try await Task.sleep(for: .milliseconds(30))
        #expect(engine.tasks.first?.bytesUploaded == 10)

        // Confirm send succeeded.
        transport.eventSubject.send(.messageSendSucceeded(
            oldMessageID: tempMsgID,
            message: TelegramStorageMessage(
                messageID: 9001, chatID: 42, date: Date(), fileName: "notes.txt", mimeType: "text/plain",
                file: TelegramFileSnapshot(
                    fileID: fileID, size: Int64(payload.count), expectedSize: Int64(payload.count),
                    localPath: "", isDownloadingActive: false, isDownloadingCompleted: false, downloadedSize: 0,
                    remoteID: "rem-9001", remoteUniqueID: "uniq-9001", isUploadingActive: false, isUploadingCompleted: true, uploadedSize: Int64(payload.count)
                )
            )
        ))
        try await Task.sleep(for: .milliseconds(30))
        #expect(engine.tasks.first?.status == .completed)
        #expect(engine.tasks.first?.telegramMessageID == 9001)
    }
}
