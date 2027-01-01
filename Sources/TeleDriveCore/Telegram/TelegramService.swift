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
}

/// Thread-safe box around `TDLibClientManager`, which manages `td_receive` on a dedicated serial queue.
private final class SendableTDLibManager: @unchecked Sendable {
    let raw: TDLibClientManager
    init() {
        self.raw = TDLibClientManager()
    }
}

/// Owns the TDLib client lifecycle, encrypted local database setup, authentication state machine,
/// connection state tracking, and clean logout/reset semantics.
@MainActor
public final class TelegramService: ObservableObject, TelegramServicing {
    public static let shared = TelegramService()

    @Published public private(set) var authState: TelegramAuthState = .unconfigured
    @Published public private(set) var connectionState: TelegramConnectionState = .disconnected

    public var authStatePublisher: AnyPublisher<TelegramAuthState, Never> {
        $authState.eraseToAnyPublisher()
    }

    public var connectionStatePublisher: AnyPublisher<TelegramConnectionState, Never> {
        $connectionState.eraseToAnyPublisher()
    }

    public var isReady: Bool { authState.isReady }
    public var currentUser: TelegramUserProfile? { authState.userProfile }

    private let credentialsStore: CredentialsStore
    private let baseDirectoryURL: URL
    private let decoder: JSONDecoder

    private var manager: SendableTDLibManager?
    private var clientBox: SendableTDLibClient?
    private var activeCredentials: TelegramAPICredentials?
    private var pendingCloseContinuations: [CheckedContinuation<Void, Never>] = []

    public init(
        credentialsStore: CredentialsStore = CredentialsStore(),
        baseDirectoryURL: URL? = nil
    ) {
        self.credentialsStore = credentialsStore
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
    public func restoreSessionIfConfigured() async {
        guard clientBox == nil else { return }
        do {
            guard let credentials = try credentialsStore.loadCredentials() else {
                authState = .unconfigured
                return
            }
            try await start(credentials: credentials)
        } catch {
            authState = .failed(TeleDriveError.from(error).localizedDescription)
        }
    }

    public func start(apiID: Int, apiHash: String) async throws {
        let credentials = try TelegramAPICredentials(apiID: apiID, apiHash: apiHash)
        try credentialsStore.saveCredentials(credentials)
        try await start(credentials: credentials)
    }

    private func start(credentials: TelegramAPICredentials) async throws {
        activeCredentials = credentials

        // If a client is already running with the same credentials and not closed, reuse it.
        if clientBox != nil, authState != .closed {
            return
        }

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

        let managerBox = manager ?? SendableTDLibManager()
        manager = managerBox

        let createdClient = managerBox.raw.createClient { [weak self] data, _ in
            Task { @MainActor [weak self] in
                await self?.handleIncomingUpdate(data: data)
            }
        }
        let box = SendableTDLibClient(createdClient)
        clientBox = box

        // Keep TDLib's internal C++ stderr logging quiet (errors only).
        _ = try? await box.raw.setLogVerbosityLevel(newVerbosityLevel: 1)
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

    /// Graceful synchronous shutdown hook for `NSApplication.willTerminateNotification`.
    public func shutdown() {
        manager?.raw.closeClients()
        clientBox = nil
        connectionState = .disconnected
    }

    // MARK: - Update Handling

    private func handleIncomingUpdate(data: Data) async {
        guard let update = try? decoder.decode(Update.self, from: data) else { return }

        switch update {
        case .updateAuthorizationState(let authUpdate):
            await handleAuthorizationState(authUpdate.authorizationState)
        case .updateConnectionState(let connUpdate):
            connectionState = TelegramConnectionState(tdState: connUpdate.state)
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
            authState = .waitPhoneNumber

        case .authorizationStateWaitCode(let waitCode):
            authState = .waitCode(CodeDeliveryInfo(tdInfo: waitCode.codeInfo))

        case .authorizationStateWaitEmailAddress:
            authState = .waitEmailAddress

        case .authorizationStateWaitEmailCode(let waitEmailCode):
            authState = .waitEmailCode(emailPattern: waitEmailCode.codeInfo.emailAddressPattern)

        case .authorizationStateWaitPassword(let waitPassword):
            authState = .waitPassword(PasswordChallengeInfo(tdState: waitPassword))

        case .authorizationStateWaitRegistration:
            authState = .waitRegistration

        case .authorizationStateReady:
            await loadCurrentUserProfile()

        case .authorizationStateLoggingOut:
            authState = .loggingOut

        case .authorizationStateClosing:
            authState = .closing

        case .authorizationStateClosed:
            clientBox = nil
            connectionState = .disconnected
            authState = .closed
            resumeCloseContinuations()

        case .authorizationStateWaitOtherDeviceConfirmation,
             .authorizationStateWaitPremiumPurchase:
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
            let encryptionKey = try credentialsStore.getOrCreateDatabaseEncryptionKey()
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

    // MARK: - Phase 2+ Storage Operations (Implemented in Phase 2)

    public func upload(fileURL: URL) async throws {
        guard isReady else { throw TeleDriveError.notConnected }
        throw TeleDriveError.transferLayerNotConfigured
    }

    public func fetchStorageFiles() async throws -> [DriveFile] {
        guard isReady else { throw TeleDriveError.notConnected }
        return []
    }

    public func download(file: DriveFile) async throws {
        guard isReady else { throw TeleDriveError.notConnected }
        throw TeleDriveError.transferLayerNotConfigured
    }
}
