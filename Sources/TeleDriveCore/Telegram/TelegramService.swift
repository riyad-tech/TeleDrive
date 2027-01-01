import Combine
import Foundation
import TDLibKit

/// Thread-safe box around `TDLibClient`, which internally synchronizes all calls via
/// its own `queryQueue`, `updateHandlerQueue`, and `ConcurrentDictionary`.
private final class SendableTDLibClient: @unchecked Sendable {
    let raw: TDLibClient
    init(_ raw: TDLibClient) {
        self.raw = raw
    }

    func sendDocumentMessage(chatID: Int64, filePath: String, caption: String?) async throws -> TelegramSentMessageHandle {
        let formattedCaption = caption.map { FormattedText(entities: [], text: $0) }
        let inputDoc = InputDocument(
            disableContentTypeDetection: true,
            document: .inputFileLocal(InputFileLocal(path: filePath)),
            thumbnail: nil
        )
        let content = InputMessageContent.inputMessageDocument(
            InputMessageDocument(caption: formattedCaption, document: inputDoc)
        )
        let tempMessage = try await raw.sendMessage(
            chatId: chatID,
            inputMessageContent: content,
            options: nil,
            replyMarkup: nil,
            replyTo: nil,
            topicId: nil
        )
        let fileID: Int
        if case .messageDocument(let docContent) = tempMessage.content {
            fileID = docContent.document.document.id
        } else {
            fileID = 0
        }
        return TelegramSentMessageHandle(
            temporaryMessageID: tempMessage.id,
            chatID: tempMessage.chatId,
            fileID: fileID
        )
    }
}

/// Thread-safe box around `TDLibClientManager`, which manages `td_receive` on a dedicated serial queue.
private final class SendableTDLibManager: @unchecked Sendable {
    let raw: TDLibClientManager
    init() {
        self.raw = TDLibClientManager()
    }

    /// Creates a `TDLibClient` with a strictly `nonisolated` update bridge so TDLib's background
    /// `updateHandlerQueue` never trips Swift 6 `@MainActor` runtime isolation assertions (`SIGTRAP`).
    nonisolated func makeClient(onUpdate: @escaping @Sendable (Data) -> Void) -> TDLibClient {
        raw.createClient { data, _ in
            onUpdate(data)
        }
    }
}

/// Owns the TDLib client lifecycle, encrypted local database setup, authentication state machine,
/// connection state tracking, and clean logout/reset semantics.
@MainActor
public final class TelegramService: ObservableObject, TelegramServicing, TelegramStorageTransport {
    public static let shared = TelegramService()

    @Published public private(set) var authState: TelegramAuthState = .unconfigured
    @Published public private(set) var connectionState: TelegramConnectionState = .disconnected

    private let storageEventSubject = PassthroughSubject<TelegramStorageEvent, Never>()

    public var authStatePublisher: AnyPublisher<TelegramAuthState, Never> {
        $authState.eraseToAnyPublisher()
    }

    public var connectionStatePublisher: AnyPublisher<TelegramConnectionState, Never> {
        $connectionState.eraseToAnyPublisher()
    }

    public var storageEventPublisher: AnyPublisher<TelegramStorageEvent, Never> {
        storageEventSubject.eraseToAnyPublisher()
    }

    public var isReady: Bool { authState.isReady }
    public var currentUser: TelegramUserProfile? { authState.userProfile }

    private let credentialsStore: CredentialsStore
    private let baseDirectoryURL: URL
    private let decoder: JSONDecoder
    private let startupTimeoutSeconds: TimeInterval

    private var manager: SendableTDLibManager?
    private var clientBox: SendableTDLibClient?
    private var activeCredentials: TelegramAPICredentials?
    private var cachedEncryptionKey: Data?
    private var isStarting = false
    private var startupTimeoutTask: Task<Void, Never>?
    private var pendingCloseContinuations: [CheckedContinuation<Void, Never>] = []

    public init(
        credentialsStore: CredentialsStore = CredentialsStore(),
        baseDirectoryURL: URL? = nil,
        startupTimeoutSeconds: TimeInterval = 15
    ) {
        self.credentialsStore = credentialsStore
        self.startupTimeoutSeconds = startupTimeoutSeconds
        if let baseDirectoryURL {
            self.baseDirectoryURL = baseDirectoryURL
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            self.baseDirectoryURL = appSupport.appendingPathComponent("TeleDrive/TDLib", isDirectory: true)
        }
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        self.decoder = decoder
    }

    public func hasSavedCredentials() -> Bool {
        (try? credentialsStore.loadCredentials()) != nil
    }

    public func savedAPIIDString() -> String {
        credentialsStore.loadAPIIDString()
    }

    public func hasDatabaseEncryptionKey() -> Bool {
        credentialsStore.hasDatabaseEncryptionKey()
    }

    /// Automatically resumes an existing encrypted TDLib session on app launch if credentials exist in Keychain.
    /// Runs Keychain I/O off the main thread so macOS Keychain prompts never freeze the UI.
    public func restoreSessionIfConfigured() async {
        guard !isStarting else { return }
        if clientBox != nil, authState != .closed {
            if case .failed = authState {
                // Allow retry when recovering from a previous failure.
            } else {
                return
            }
        }
        do {
            let store = self.credentialsStore
            let credentials = try await Task.detached(priority: .userInitiated) {
                try store.loadCredentials()
            }.value
            guard let credentials else {
                authState = .unconfigured
                return
            }
            try await start(credentials: credentials)
        } catch {
            authState = .failed(TeleDriveError.from(error).localizedDescription)
        }
    }

    /// Creates a strictly `nonisolated` `@Sendable` update callback suitable for TDLib's background
    /// dispatch queue. Exposed internally so regression tests can invoke it from background queues.
    public nonisolated static func makeBackgroundUpdateBridge(
        for service: TelegramService
    ) -> @Sendable (Data) -> Void {
        { [weak service] data in
            Task { @MainActor [weak service] in
                await service?.handleIncomingUpdate(data: data)
            }
        }
    }

    public func start(apiID: Int, apiHash: String) async throws {
        let credentials = try TelegramAPICredentials(apiID: apiID, apiHash: apiHash)
        try credentialsStore.saveCredentials(credentials)
        try await start(credentials: credentials)
    }

    private func start(credentials: TelegramAPICredentials) async throws {
        guard !isStarting else { return }
        isStarting = true
        defer { isStarting = false }

        let previousCredentials = activeCredentials
        activeCredentials = credentials

        // Reuse an already-running healthy client for the same credentials.
        if let existingBox = clientBox {
            let isFailedState: Bool
            if case .failed = authState { isFailedState = true } else { isFailedState = false }
            if authState != .closed && !isFailedState && previousCredentials == credentials {
                return
            }
            // Close stale or failed client cleanly before starting a replacement.
            _ = try? await existingBox.raw.close()
            await waitForClientClose()
            clientBox = nil
        }

        // Resolve the TDLib database encryption key off the main thread in a single Keychain read.
        // Never silently rotate a key if an encrypted `td.binlog` already exists on disk.
        let binlogExists = FileManager.default.fileExists(
            atPath: baseDirectoryURL.appendingPathComponent("td.binlog").path
        )
        let store = self.credentialsStore
        let resolvedKey: Data?
        if let cached = cachedEncryptionKey, cached.count == 32 {
            resolvedKey = cached
        } else {
            resolvedKey = try await Task.detached(priority: .userInitiated) {
                try store.resolveDatabaseEncryptionKey(allowCreationIfMissing: !binlogExists)
            }.value
        }

        guard let encryptionKey = resolvedKey else {
            let message = "Existing encrypted Telegram database found, but its Keychain encryption key is unavailable. Unlock macOS Keychain or reset the local session."
            authState = .failed(message)
            connectionState = .disconnected
            throw TeleDriveError.tdlibError(code: 401, message: message)
        }
        cachedEncryptionKey = encryptionKey

        // Ensure local storage directory exists with owner-only permissions (0700).
        do {
            try FileManager.default.createDirectory(
                at: baseDirectoryURL,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
            let filesDir = baseDirectoryURL.appendingPathComponent("files", isDirectory: true)
            try FileManager.default.createDirectory(
                at: filesDir,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )
        } catch {
            throw TeleDriveError.storageDirectoryFailed(error.localizedDescription)
        }

        authState = .initializing
        connectionState = .connecting
        armStartupTimeoutWatchdog()

        let managerBox = manager ?? SendableTDLibManager()
        manager = managerBox

        let updateBridge = Self.makeBackgroundUpdateBridge(for: self)
        let createdClient = managerBox.makeClient(onUpdate: updateBridge)
        let box = SendableTDLibClient(createdClient)
        clientBox = box

        // Keep TDLib's internal C++ stderr logging quiet (errors only).
        _ = try? await box.raw.setLogVerbosityLevel(newVerbosityLevel: 1)
    }

    private func armStartupTimeoutWatchdog() {
        startupTimeoutTask?.cancel()
        let timeoutSeconds = max(0.1, startupTimeoutSeconds)
        startupTimeoutTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(timeoutSeconds))
            guard !Task.isCancelled, let self else { return }
            switch self.authState {
            case .initializing, .waitTdlibParameters:
                self.connectionState = .disconnected
                self.authState = .failed("Telegram initialization timed out. Check your network connection or retry.")
                StructuredLogger.shared.log(.error, category: .auth, "TDLib startup watchdog timed out")
            default:
                break
            }
        }
    }

    private func cancelStartupTimeoutWatchdog() {
        startupTimeoutTask?.cancel()
        startupTimeoutTask = nil
    }

    public func submitPhoneNumber(_ phone: String) async throws {
        let normalized = try PhoneNumberValidator.normalize(phone)
        guard let box = clientBox else { throw TeleDriveError.notConnected }
        guard case .waitPhoneNumber = authState else {
            throw TeleDriveError.invalidAuthState(expected: "phone number", actual: authState.statusDescription)
        }
        do {
            _ = try await box.raw.setAuthenticationPhoneNumber(
                phoneNumber: normalized,
                settings: PhoneNumberAuthenticationSettings(
                    allowFlashCall: false,
                    allowMissedCall: false,
                    allowSmsRetrieverApi: false,
                    authenticationTokens: [],
                    firebaseAuthenticationSettings: nil,
                    hasUnknownPhoneNumber: false,
                    isCurrentPhoneNumber: false
                )
            )
        } catch {
            throw TeleDriveError.from(error)
        }
    }

    public func submitCode(_ code: String) async throws {
        let trimmed = code.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw TeleDriveError.invalidVerificationCode }
        guard let box = clientBox else { throw TeleDriveError.notConnected }
        guard case .waitCode = authState else {
            throw TeleDriveError.invalidAuthState(expected: "login code", actual: authState.statusDescription)
        }
        do {
            _ = try await box.raw.checkAuthenticationCode(code: trimmed)
        } catch {
            throw TeleDriveError.from(error)
        }
    }

    public func resendCode() async throws {
        guard let box = clientBox else { throw TeleDriveError.notConnected }
        guard case .waitCode = authState else {
            throw TeleDriveError.invalidAuthState(expected: "login code", actual: authState.statusDescription)
        }
        do {
            _ = try await box.raw.resendAuthenticationCode(reason: nil)
        } catch {
            throw TeleDriveError.from(error)
        }
    }

    public func submitPassword(_ password: String) async throws {
        guard !password.isEmpty else { throw TeleDriveError.emptyPassword }
        guard let box = clientBox else { throw TeleDriveError.notConnected }
        guard case .waitPassword = authState else {
            throw TeleDriveError.invalidAuthState(expected: "2FA password", actual: authState.statusDescription)
        }
        do {
            _ = try await box.raw.checkAuthenticationPassword(password: password)
        } catch {
            throw TeleDriveError.from(error)
        }
    }

    /// Signs out of Telegram cleanly, waits for TDLib to close, deletes local encrypted session data,
    /// and preserves API credentials so the user can sign into another account immediately.
    public func logOut() async throws {
        if let box = clientBox {
            authState = .loggingOut
            do {
                _ = try await box.raw.logOut()
                await waitForClientClose()
            } catch {
                // If TDLib isn't authorized yet, close cleanly instead.
                _ = try? await box.raw.close()
                await waitForClientClose()
            }
        }
        clientBox = nil
        connectionState = .disconnected
        try wipeLocalTDLibSession()
        authState = hasSavedCredentials() ? .closed : .unconfigured

        // Re-initialize fresh client if API credentials remain configured so the login flow is ready.
        if let credentials = try? credentialsStore.loadCredentials() {
            try await start(credentials: credentials)
        }
    }

    /// Completely resets local TDLib state, database files, and encryption key.
    /// When `clearAPICredentials` is true, also deletes API ID and API Hash from Keychain.
    public func resetAccount(clearAPICredentials: Bool) async throws {
        if let box = clientBox {
            authState = .closing
            if authState.isReady {
                _ = try? await box.raw.logOut()
            } else {
                _ = try? await box.raw.destroy()
            }
            await waitForClientClose()
        }
        clientBox = nil
        connectionState = .disconnected
        try wipeLocalTDLibSession()

        if clearAPICredentials {
            try credentialsStore.clearAll()
            activeCredentials = nil
            authState = .unconfigured
        } else {
            authState = .closed
            if let credentials = try? credentialsStore.loadCredentials() {
                try await start(credentials: credentials)
            }
        }
    }

    /// Graceful non-blocking shutdown hook for `NSApplication.willTerminateNotification`.
    public func shutdown() {
        cancelStartupTimeoutWatchdog()
        let activeManager = manager
        manager = nil
        clientBox = nil
        connectionState = .disconnected
        if let activeManager {
            DispatchQueue.global(qos: .utility).async {
                activeManager.raw.closeClients()
            }
        }
    }

    // MARK: - Update Handling

    private func handleIncomingUpdate(data: Data) async {
        guard let update = try? decoder.decode(Update.self, from: data) else { return }

        switch update {
        case .updateAuthorizationState(let authUpdate):
            await handleAuthorizationState(authUpdate.authorizationState)
        case .updateConnectionState(let connUpdate):
            let mapped = TelegramConnectionState(tdState: connUpdate.state)
            connectionState = mapped
            storageEventSubject.send(.connectionStateChanged(mapped))
        case .updateFile(let fileUpdate):
            storageEventSubject.send(.fileUpdated(TelegramFileSnapshot(tdFile: fileUpdate.file)))
        case .updateMessageSendSucceeded(let succeeded):
            if let parsed = TelegramMessageParser.parse(succeeded.message) {
                storageEventSubject.send(
                    .messageSendSucceeded(oldMessageID: succeeded.oldMessageId, message: parsed)
                )
            }
        case .updateMessageSendFailed(let failed):
            storageEventSubject.send(
                .messageSendFailed(
                    oldMessageID: failed.oldMessageId,
                    errorCode: failed.error.code,
                    errorMessage: failed.error.message
                )
            )
        case .updateDeleteMessages(let deleted):
            if !deleted.fromCache {
                storageEventSubject.send(
                    .messagesDeleted(
                        chatID: deleted.chatId,
                        messageIDs: deleted.messageIds,
                        isPermanent: deleted.isPermanent
                    )
                )
            }
        case .updateNewMessage(let newMessage):
            if let parsed = TelegramMessageParser.parse(newMessage.message) {
                storageEventSubject.send(.newMessage(parsed))
            }
        default:
            break
        }
    }

    private func handleAuthorizationState(_ state: AuthorizationState) async {
        switch state {
        case .authorizationStateWaitTdlibParameters:
            authState = .waitTdlibParameters
            await configureTdlibParameters()

        case .authorizationStateWaitPhoneNumber:
            cancelStartupTimeoutWatchdog()
            authState = .waitPhoneNumber

        case .authorizationStateWaitCode(let waitCode):
            cancelStartupTimeoutWatchdog()
            authState = .waitCode(CodeDeliveryInfo(tdInfo: waitCode.codeInfo))

        case .authorizationStateWaitEmailAddress:
            cancelStartupTimeoutWatchdog()
            authState = .waitEmailAddress

        case .authorizationStateWaitEmailCode(let waitEmailCode):
            cancelStartupTimeoutWatchdog()
            authState = .waitEmailCode(emailPattern: waitEmailCode.codeInfo.emailAddressPattern)

        case .authorizationStateWaitPassword(let waitPassword):
            cancelStartupTimeoutWatchdog()
            authState = .waitPassword(PasswordChallengeInfo(tdState: waitPassword))

        case .authorizationStateWaitRegistration:
            cancelStartupTimeoutWatchdog()
            authState = .waitRegistration

        case .authorizationStateReady:
            cancelStartupTimeoutWatchdog()
            await loadCurrentUserProfile()

        case .authorizationStateLoggingOut:
            cancelStartupTimeoutWatchdog()
            authState = .loggingOut

        case .authorizationStateClosing:
            cancelStartupTimeoutWatchdog()
            authState = .closing

        case .authorizationStateClosed:
            cancelStartupTimeoutWatchdog()
            clientBox = nil
            connectionState = .disconnected
            authState = .closed
            resumeCloseContinuations()

        case .authorizationStateWaitOtherDeviceConfirmation,
             .authorizationStateWaitPremiumPurchase:
            cancelStartupTimeoutWatchdog()
            // Fallback to phone number / standard flow notice if triggered unexpectedly.
            authState = .failed("Unsupported Telegram login challenge. Please sign in with a standard Telegram account.")
        }
    }

    private func configureTdlibParameters() async {
        guard let box = clientBox, let credentials = activeCredentials else {
            authState = .failed(TeleDriveError.missingAPIConfiguration.localizedDescription)
            return
        }

        do {
            let encryptionKey: Data
            if let cached = cachedEncryptionKey, cached.count == 32 {
                encryptionKey = cached
            } else {
                let binlogExists = FileManager.default.fileExists(
                    atPath: baseDirectoryURL.appendingPathComponent("td.binlog").path
                )
                let store = self.credentialsStore
                let loadedOpt = try await Task.detached(priority: .userInitiated) {
                    try store.resolveDatabaseEncryptionKey(allowCreationIfMissing: !binlogExists)
                }.value
                guard let loaded = loadedOpt else {
                    cancelStartupTimeoutWatchdog()
                    authState = .failed("Existing encrypted Telegram database found, but its Keychain encryption key is unavailable. Unlock macOS Keychain or reset the local session.")
                    return
                }
                cachedEncryptionKey = loaded
                encryptionKey = loaded
            }
            let filesDirectory = baseDirectoryURL.appendingPathComponent("files", isDirectory: true)
            let languageCode = Locale.current.language.languageCode?.identifier ?? "en"
            let appVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0.2.0"

            _ = try await box.raw.setTdlibParameters(
                apiHash: credentials.apiHash,
                apiId: credentials.apiID,
                applicationVersion: appVersion,
                databaseDirectory: baseDirectoryURL.path,
                databaseEncryptionKey: encryptionKey,
                deviceModel: Self.macDeviceModel(),
                filesDirectory: filesDirectory.path,
                systemLanguageCode: languageCode,
                systemVersion: ProcessInfo.processInfo.operatingSystemVersionString,
                useChatInfoDatabase: true,
                useFileDatabase: true,
                useMessageDatabase: true,
                useSecretChats: false,
                useTestDc: false
            )
        } catch {
            cancelStartupTimeoutWatchdog()
            let mapped = TeleDriveError.from(error)
            authState = .failed(mapped.localizedDescription)
        }
    }

    private func loadCurrentUserProfile() async {
        guard let box = clientBox else { return }
        do {
            let tdUser = try await box.raw.getMe()
            authState = .ready(TelegramUserProfile(tdUser: tdUser))
        } catch {
            // Still authorized even if profile fetch temporarily failed; show fallback profile.
            authState = .ready(
                TelegramUserProfile(
                    id: 0,
                    firstName: "Telegram",
                    lastName: "User",
                    username: nil,
                    phoneNumber: "",
                    isPremium: false
                )
            )
        }
    }

    private func waitForClientClose() async {
        guard clientBox != nil else { return }
        let timeoutTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(5))
            self?.resumeCloseContinuations()
        }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            guard self.clientBox != nil else {
                continuation.resume()
                return
            }
            self.pendingCloseContinuations.append(continuation)
        }
        timeoutTask.cancel()
    }

    private func resumeCloseContinuations() {
        let continuations = pendingCloseContinuations
        pendingCloseContinuations.removeAll()
        for continuation in continuations {
            continuation.resume()
        }
    }

    private func wipeLocalTDLibSession() throws {
        cachedEncryptionKey = nil
        if FileManager.default.fileExists(atPath: baseDirectoryURL.path) {
            try FileManager.default.removeItem(at: baseDirectoryURL)
        }
        try credentialsStore.clearDatabaseEncryptionKey()
    }

    private static func macDeviceModel() -> String {
        #if arch(arm64)
        return "Mac (Apple Silicon)"
        #elseif arch(x86_64)
        return "Mac (Intel)"
        #else
        return "Mac"
        #endif
    }

    // MARK: - Phase 2 Real TDLib Storage Transport

    public func resolveSavedMessagesChat() async throws -> StorageDestination {
        guard isReady, let box = clientBox else { throw TeleDriveError.notConnected }
        do {
            let userID: Int64
            if let current = currentUser, current.id > 0 {
                userID = current.id
            } else {
                let me = try await box.raw.getMe()
                userID = me.id
            }
            let chat = try await box.raw.createPrivateChat(force: false, userId: userID)
            return StorageDestination(
                chatID: chat.id,
                title: "Saved Messages",
                kind: .savedMessages,
                isDefault: true
            )
        } catch {
            throw TeleDriveError.from(error)
        }
    }

    public func getChatHistory(
        chatID: Int64,
        fromMessageID: Int64,
        limit: Int
    ) async throws -> (messages: [TelegramStorageMessage], oldestRawMessageID: Int64?, rawCount: Int) {
        guard isReady, let box = clientBox else { throw TeleDriveError.notConnected }
        do {
            let response = try await box.raw.getChatHistory(
                chatId: chatID,
                fromMessageId: fromMessageID,
                limit: limit,
                offset: 0,
                onlyLocal: false
            )
            let rawMessages = response.messages ?? []
            let oldestRawID = rawMessages.last?.id
            let parsed = rawMessages.compactMap(TelegramMessageParser.parse)
            return (messages: parsed, oldestRawMessageID: oldestRawID, rawCount: rawMessages.count)
        } catch {
            throw TeleDriveError.from(error)
        }
    }

    public func sendDocument(
        chatID: Int64,
        localFileURL: URL,
        caption: String? = nil
    ) async throws -> TelegramSentMessageHandle {
        guard isReady, let box = clientBox else { throw TeleDriveError.notConnected }
        do {
            return try await box.sendDocumentMessage(
                chatID: chatID,
                filePath: localFileURL.path,
                caption: caption
            )
        } catch {
            throw TeleDriveError.from(error)
        }
    }

    public func listPrivateChannels() async throws -> [StorageDestination] {
        guard isReady, let box = clientBox else { throw TeleDriveError.notConnected }
        do {
            let chats = try await box.raw.getChats(chatList: .chatListMain, limit: 100)
            var channels: [StorageDestination] = []
            for chatID in chats.chatIds {
                guard let chat = try? await box.raw.getChat(chatId: chatID) else { continue }
                if case .chatTypeSupergroup(let sgRef) = chat.type, sgRef.isChannel {
                    guard let supergroup = try? await box.raw.getSupergroup(supergroupId: sgRef.supergroupId) else {
                        continue
                    }
                    // Only allow private channels (no public username) to protect user privacy.
                    let hasPublicUsername = !(supergroup.usernames?.activeUsernames.isEmpty ?? true)
                    if supergroup.isChannel && !hasPublicUsername {
                        channels.append(
                            StorageDestination(
                                chatID: chat.id,
                                title: chat.title,
                                kind: .privateChannel,
                                isDefault: false
                            )
                        )
                    }
                }
            }
            return channels
        } catch {
            throw TeleDriveError.from(error)
        }
    }

    public func createPrivateStorageChannel(title: String, description: String) async throws -> StorageDestination {
        guard isReady, let box = clientBox else { throw TeleDriveError.notConnected }
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw TeleDriveError.invalidFolderName }
        do {
            let chat = try await box.raw.createNewSupergroupChat(
                description: description,
                forImport: false,
                isChannel: true,
                isForum: false,
                location: nil,
                messageAutoDeleteTime: 0,
                title: trimmed
            )
            return StorageDestination(
                chatID: chat.id,
                title: chat.title,
                kind: .privateChannel,
                isDefault: false
            )
        } catch {
            throw TeleDriveError.from(error)
        }
    }

    public func deleteRemoteMessages(chatID: Int64, messageIDs: [Int64]) async throws {
        guard isReady, let box = clientBox else { throw TeleDriveError.notConnected }
        guard !messageIDs.isEmpty else { return }
        do {
            _ = try await box.raw.deleteMessages(
                chatId: chatID,
                messageIds: messageIDs,
                revoke: true
            )
        } catch {
            throw TeleDriveError.from(error)
        }
    }

    public func cancelMessageSend(chatID: Int64, temporaryMessageID: Int64) async throws {
        guard let box = clientBox else { throw TeleDriveError.notConnected }
        do {
            _ = try await box.raw.deleteMessages(
                chatId: chatID,
                messageIds: [temporaryMessageID],
                revoke: true
            )
        } catch {
            throw TeleDriveError.from(error)
        }
    }

    public func downloadFile(fileID: Int, priority: Int = 16) async throws -> TelegramFileSnapshot {
        guard isReady, let box = clientBox else { throw TeleDriveError.notConnected }
        do {
            let file = try await box.raw.downloadFile(
                fileId: fileID,
                limit: 0,
                offset: 0,
                priority: priority,
                synchronous: false
            )
            return TelegramFileSnapshot(tdFile: file)
        } catch {
            throw TeleDriveError.from(error)
        }
    }

    public func cancelDownloadFile(fileID: Int) async throws {
        guard let box = clientBox else { throw TeleDriveError.notConnected }
        do {
            _ = try await box.raw.cancelDownloadFile(fileId: fileID, onlyIfPending: false)
        } catch {
            throw TeleDriveError.from(error)
        }
    }

    public func getFile(fileID: Int) async throws -> TelegramFileSnapshot {
        guard isReady, let box = clientBox else { throw TeleDriveError.notConnected }
        do {
            let file = try await box.raw.getFile(fileId: fileID)
            return TelegramFileSnapshot(tdFile: file)
        } catch {
            throw TeleDriveError.from(error)
        }
    }

    // Legacy protocol stubs retained for backward compatibility with TelegramServicing.
    public func upload(fileURL: URL) async throws {
        let dest = try await resolveSavedMessagesChat()
        _ = try await sendDocument(chatID: dest.chatID, localFileURL: fileURL, caption: nil)
    }

    public func fetchStorageFiles() async throws -> [DriveFile] {
        let dest = try await resolveSavedMessagesChat()
        let page = try await getChatHistory(chatID: dest.chatID, fromMessageID: 0, limit: 100)
        return page.messages.map { $0.toDriveFile() }
    }

    public func download(file: DriveFile) async throws {
        guard file.telegramFileID > 0 else {
            throw TeleDriveError.remoteFileUnavailable(file.name)
        }
        _ = try await downloadFile(fileID: file.telegramFileID, priority: 16)
    }
}
