import Foundation
import TDLibKit

/// Owns the single TDLib manager/client for the lifetime of the app.
/// TDLib handles MTProto networking, authorization, local database and file cache.
@MainActor
final class TelegramService: ObservableObject {
    static let shared = TelegramService()

    @Published private(set) var authorizationState = "authorizationStateWaitTdlibParameters"
    @Published private(set) var isReady = false
    @Published private(set) var currentUserName = ""

    private let manager = TDLibClientManager()
    private var client: TDLibClient?
    private var pendingPhoneNumber: String?
    private var pendingCode: String?
    private var pendingPassword: String?

    private init() {}

    func start(apiID: Int, apiHash: String) async throws {
        guard apiID > 0, !apiHash.isEmpty else {
            throw TeleDriveError.missingAPIConfiguration
        }
        guard client == nil else { return }

        let created = manager.createClient { [weak self] data, client in
            guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
            Task { @MainActor [weak self] in
                await self?.handle(update: object, client: client, apiID: apiID, apiHash: apiHash)
            }
        }
        client = created
    }

    private func handle(update: [String: Any], client: TDLibClient, apiID: Int, apiHash: String) async {
        guard let type = update["@type"] as? String else { return }
        if type == "updateAuthorizationState",
           let state = update["authorization_state"] as? [String: Any],
           let stateType = state["@type"] as? String {
            authorizationState = stateType
            do {
                switch stateType {
                case "authorizationStateWaitTdlibParameters":
                    let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                        .appendingPathComponent("TeleDrive/TDLib", isDirectory: true)
                    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                    let parameters = SetTdlibParameters(
                        useTestDc: false,
                        databaseDirectory: directory.path,
                        filesDirectory: directory.appendingPathComponent("files").path,
                        useFileDatabase: true,
                        useChatInfoDatabase: true,
                        useMessageDatabase: true,
                        useSecretChats: false,
                        apiId: Int32(apiID),
                        apiHash: apiHash,
                        systemLanguageCode: Locale.current.language.languageCode?.identifier ?? "en",
                        deviceModel: "Mac",
                        systemVersion: ProcessInfo.processInfo.operatingSystemVersionString,
                        applicationVersion: "0.1.0",
                        enableStorageOptimizer: false,
                        ignoreFileNames: false
                    )
                    try client.send(query: DTO(parameters))
                case "authorizationStateReady":
                    isReady = true
                case "authorizationStateWaitPhoneNumber":
                    if let number = pendingPhoneNumber {
                        try client.send(query: DTO(SetAuthenticationPhoneNumber(phoneNumber: number, settings: nil)))
                        pendingPhoneNumber = nil
                    }
                case "authorizationStateWaitCode":
                    if let code = pendingCode {
                        try client.send(query: DTO(CheckAuthenticationCode(code: code)))
                        pendingCode = nil
                    }
                case "authorizationStateWaitPassword":
                    if let password = pendingPassword {
                        try client.send(query: DTO(CheckAuthenticationPassword(password: password)))
                        pendingPassword = nil
                    }
                default:
                    break
                }
            } catch {
                authorizationState = "error: \(error.localizedDescription)"
            }
        }
    }

    func submitPhoneNumber(_ phone: String) async throws {
        pendingPhoneNumber = phone
        if let client, authorizationState == "authorizationStateWaitPhoneNumber" {
            try client.send(query: DTO(SetAuthenticationPhoneNumber(phoneNumber: phone, settings: nil)))
            pendingPhoneNumber = nil
        }
    }

    func submitCode(_ code: String) async throws {
        pendingCode = code
        if let client, authorizationState == "authorizationStateWaitCode" {
            try client.send(query: DTO(CheckAuthenticationCode(code: code)))
            pendingCode = nil
        }
    }

    func submitPassword(_ password: String) async throws {
        pendingPassword = password
        if let client, authorizationState == "authorizationStateWaitPassword" {
            try client.send(query: DTO(CheckAuthenticationPassword(password: password)))
            pendingPassword = nil
        }
    }

    /// Storage target: the user's Saved Messages chat. A later setting can switch this
    /// to a dedicated private channel without changing the UI or local index format.
    func upload(fileURL: URL) async throws {
        guard isReady else { throw TeleDriveError.notConnected }
        // TODO(transfer): sendMessage with inputMessageDocument(InputFileLocal(path: fileURL.path))
        // and record the returned message ID in the local index. See README for the exact
        // TDLib media-send sequence and the remaining integration milestone.
        throw TeleDriveError.transferLayerNotConfigured
    }

    func fetchStorageFiles() async throws -> [DriveFile] {
        guard isReady else { throw TeleDriveError.notConnected }
        // TODO(index): read Saved Messages history with getChatHistory, extract document
        // metadata and persist Telegram message IDs + file IDs in SQLite.
        return []
    }

    func download(file: DriveFile) async throws {
        guard isReady else { throw TeleDriveError.notConnected }
        // TODO(transfer): downloadFile(fileId:priority:offset:limit:synchronous:).
        throw TeleDriveError.transferLayerNotConfigured
    }
}

enum TeleDriveError: LocalizedError {
    case missingAPIConfiguration
    case notConnected
    case transferLayerNotConfigured

    var errorDescription: String? {
        switch self {
        case .missingAPIConfiguration: "Add your Telegram API ID and API hash in Settings first."
        case .notConnected: "Telegram is not connected yet."
        case .transferLayerNotConfigured: "Telegram file transfer is not enabled in this development build yet."
        }
    }
}
