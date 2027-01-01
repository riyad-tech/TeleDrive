import Foundation
import Testing
@testable import TeleDriveCore

@Suite("TelegramService Lifecycle Tests")
@MainActor
struct TelegramServiceLifecycleTests {
    private func makeHarness() -> (TelegramService, CredentialsStore, URL) {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("TeleDriveTests-\(UUID().uuidString)", isDirectory: true)
        let secretStore = InMemorySecretStore()
        let credentialsStore = CredentialsStore(
            secretStore: secretStore,
            legacyDefaultsSuiteName: "com.riyad.TeleDrive.svc.\(UUID().uuidString)"
        )
        let service = TelegramService(credentialsStore: credentialsStore, baseDirectoryURL: tempDir)
        return (service, credentialsStore, tempDir)
    }

    @Test("restoreSessionIfConfigured stays unconfigured when no credentials saved")
    func restoreSessionStaysUnconfigured() async {
        let (service, _, tempDir) = makeHarness()
        defer {
            service.shutdown()
            try? FileManager.default.removeItem(at: tempDir)
        }

        await service.restoreSessionIfConfigured()
        #expect(service.authState == .unconfigured)
        #expect(!service.isReady)
        #expect(!service.hasSavedCredentials())
    }

    @Test("start rejects invalid credentials without starting client")
    func startRejectsInvalidCredentials() async {
        let (service, _, tempDir) = makeHarness()
        defer {
            service.shutdown()
            try? FileManager.default.removeItem(at: tempDir)
        }

        await #expect(throws: TeleDriveError.invalidAPICredentials) {
            try await service.start(apiID: 0, apiHash: "")
        }
        #expect(service.authState == .unconfigured)
    }

    @Test("Auth submissions require an active TDLib client")
    func authSubmissionsRequireActiveClient() async {
        let (service, _, tempDir) = makeHarness()
        defer {
            service.shutdown()
            try? FileManager.default.removeItem(at: tempDir)
        }

        await #expect(throws: TeleDriveError.notConnected) {
            try await service.submitPhoneNumber("+14155550100")
        }
        await #expect(throws: TeleDriveError.notConnected) {
            try await service.submitCode("12345")
        }
        await #expect(throws: TeleDriveError.notConnected) {
            try await service.submitPassword("secret")
        }
    }

    @Test("resetAccount wipes local TDLib directory and Keychain secrets")
    func resetAccountClearsLocalDataAndSecrets() async throws {
        let (service, credentialsStore, tempDir) = makeHarness()
        defer {
            service.shutdown()
            try? FileManager.default.removeItem(at: tempDir)
        }

        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let dummyDB = tempDir.appendingPathComponent("td.binlog")
        try Data("encrypted-db".utf8).write(to: dummyDB)
        let creds = try TelegramAPICredentials(apiID: 123456, apiHash: "0123456789abcdef0123456789abcdef")
        try credentialsStore.saveCredentials(creds)
        _ = try credentialsStore.getOrCreateDatabaseEncryptionKey()

        try await service.resetAccount(clearAPICredentials: true)

        #expect(!FileManager.default.fileExists(atPath: tempDir.path))
        #expect(!service.hasSavedCredentials())
        #expect(!service.hasDatabaseEncryptionKey())
        #expect(service.authState == .unconfigured)
    }
}
