import Combine
import SwiftUI
import TeleDriveCore
import UniformTypeIdentifiers

@MainActor
public final class AppModel: ObservableObject {
    @Published public var selectedSection: DriveSection = .allFiles
    @Published public var searchText = ""
    @Published public var files: [DriveFile] = []
    @Published public private(set) var authState: TelegramAuthState = .unconfigured
    @Published public private(set) var connectionState: TelegramConnectionState = .disconnected
    @Published public private(set) var isConnected = false
    @Published public private(set) var currentUser: TelegramUserProfile?
    @Published public private(set) var accountName = "Not connected"
    @Published public var statusMessage = "Connect your Telegram account to get started."
    @Published public var isShowingLogin = false
    @Published public var isShowingImporter = false
    @Published public var isUploading = false
    @Published public var uploadProgress = 0.0
    @Published public var themeChoice = "System"

    public let telegram: any TelegramServicing
    private var cancellables = Set<AnyCancellable>()

    public init(telegram: any TelegramServicing = TelegramService.shared) {
        self.telegram = telegram
        self.themeChoice = UserDefaults.standard.string(forKey: "teleDrive.theme") ?? "System"
        self.authState = telegram.authState
        self.connectionState = telegram.connectionState
        bindTelegramService()
        applyAuthState(telegram.authState)
    }

    private func bindTelegramService() {
        telegram.authStatePublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] state in
                self?.applyAuthState(state)
            }
            .store(in: &cancellables)

        telegram.connectionStatePublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] state in
                self?.connectionState = state
            }
            .store(in: &cancellables)
    }

    private func applyAuthState(_ state: TelegramAuthState) {
        authState = state
        switch state {
        case .ready(let profile):
            isConnected = true
            currentUser = profile
            accountName = profile.displayName
            statusMessage = "Connected as \(profile.displayName)."
        case .unconfigured:
            isConnected = false
            currentUser = nil
            accountName = "Not connected"
            files = []
            statusMessage = "Connect your Telegram account to get started."
        case .initializing, .waitTdlibParameters:
            isConnected = false
            statusMessage = "Starting Telegram session…"
        case .waitPhoneNumber:
            isConnected = false
            statusMessage = "Enter your phone number to sign in to Telegram."
        case .waitCode:
            isConnected = false
            statusMessage = "Enter the Telegram login code to continue."
        case .waitPassword:
            isConnected = false
            statusMessage = "Enter your Two-Step Verification password."
        case .waitEmailAddress, .waitEmailCode:
            isConnected = false
            statusMessage = "Complete Telegram email verification to continue."
        case .waitRegistration:
            isConnected = false
            statusMessage = "Register this phone number in the official Telegram app first."
        case .loggingOut:
            isConnected = false
            currentUser = nil
            accountName = "Signing out…"
            files = []
            statusMessage = "Signing out of Telegram…"
        case .closing, .closed:
            isConnected = false
            currentUser = nil
            accountName = "Not connected"
            files = []
            statusMessage = "Telegram session closed."
        case .failed(let message):
            isConnected = false
            statusMessage = message
        }
    }

    public var visibleFiles: [DriveFile] {
        let base = searchText.isEmpty ? files : files.filter { $0.name.localizedCaseInsensitiveContains(searchText) }
        switch selectedSection {
        case .allFiles, .recent: return base
        case .uploads: return base
        case .downloads: return []
        case .favorites: return []
        }
    }

    public func bootstrap() async {
        await telegram.restoreSessionIfConfigured()
    }

    public func connect() {
        isShowingLogin = true
    }

    public func logOut() async {
        do {
            try await telegram.logOut()
            statusMessage = "Signed out of Telegram."
        } catch {
            statusMessage = "Sign out failed: \(error.localizedDescription)"
        }
    }

    public func resetAccount(clearAPICredentials: Bool) async {
        do {
            try await telegram.resetAccount(clearAPICredentials: clearAPICredentials)
            statusMessage = clearAPICredentials
                ? "Account reset and API credentials removed from Keychain."
                : "Local Telegram session reset."
        } catch {
            statusMessage = "Account reset failed: \(error.localizedDescription)"
        }
    }

    public func shutdown() {
        telegram.shutdown()
    }

    public func importFiles(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        Task {
            isUploading = true
            uploadProgress = 0
            defer { isUploading = false }
            for (index, url) in urls.enumerated() {
                do {
                    let access = url.startAccessingSecurityScopedResource()
                    defer { if access { url.stopAccessingSecurityScopedResource() } }
                    try await telegram.upload(fileURL: url)
                    uploadProgress = Double(index + 1) / Double(urls.count)
                } catch {
                    statusMessage = "Upload failed: \(error.localizedDescription)"
                    return
                }
            }
            statusMessage = "Upload completed. Refresh your Telegram storage to view files."
            await refreshFiles()
        }
    }

    public func refreshFiles() async {
        do {
            files = try await telegram.fetchStorageFiles()
            statusMessage = "\(files.count) files loaded from Telegram."
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    public func download(_ file: DriveFile) {
        Task {
            do {
                try await telegram.download(file: file)
            } catch {
                statusMessage = "Download failed: \(error.localizedDescription)"
            }
        }
    }
}
