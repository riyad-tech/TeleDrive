import Combine
import Foundation

@MainActor
public protocol TelegramServicing: AnyObject {
    var authState: TelegramAuthState { get }
    var connectionState: TelegramConnectionState { get }
    var authStatePublisher: AnyPublisher<TelegramAuthState, Never> { get }
    var connectionStatePublisher: AnyPublisher<TelegramConnectionState, Never> { get }

    func hasSavedCredentials() -> Bool
    func savedAPIIDString() -> String
    func hasDatabaseEncryptionKey() -> Bool

    func restoreSessionIfConfigured() async
    func start(apiID: Int, apiHash: String) async throws
    func submitPhoneNumber(_ phone: String) async throws
    func submitCode(_ code: String) async throws
    func resendCode() async throws
    func submitPassword(_ password: String) async throws
    func logOut() async throws
    func resetAccount(clearAPICredentials: Bool) async throws
    func shutdown()

    // Phase 2+ storage operations
    func upload(fileURL: URL) async throws
    func fetchStorageFiles() async throws -> [DriveFile]
    func download(file: DriveFile) async throws
}
