import Foundation
import UserNotifications

public enum TeleDriveNotificationEvent: Equatable, Sendable {
    case uploadCompleted(fileName: String)
    case downloadCompleted(fileName: String)
    case uploadFailed(fileName: String, reason: String)
    case downloadFailed(fileName: String, reason: String)
    case connectionLost
    case connectionRestored

    public var identifier: String {
        switch self {
        case .uploadCompleted(let name): return "upload.completed.\(name)"
        case .downloadCompleted(let name): return "download.completed.\(name)"
        case .uploadFailed(let name, _): return "upload.failed.\(name)"
        case .downloadFailed(let name, _): return "download.failed.\(name)"
        case .connectionLost: return "connection.lost"
        case .connectionRestored: return "connection.restored"
        }
    }

    public var title: String {
        switch self {
        case .uploadCompleted: return "Upload Completed"
        case .downloadCompleted: return "Download Completed"
        case .uploadFailed: return "Upload Failed"
        case .downloadFailed: return "Download Failed"
        case .connectionLost: return "Telegram Connection Lost"
        case .connectionRestored: return "Telegram Connection Restored"
        }
    }

    public var body: String {
        switch self {
        case .uploadCompleted(let name): return "\(name) is now stored in Telegram."
        case .downloadCompleted(let name): return "\(name) finished downloading."
        case .uploadFailed(let name, let reason): return "\(name): \(reason)"
        case .downloadFailed(let name, let reason): return "\(name): \(reason)"
        case .connectionLost: return "Active transfers are paused until Telegram reconnects."
        case .connectionRestored: return "Connected to Telegram. Queued transfers will resume."
        }
    }
}

public protocol UserNotificationDelivering: Sendable {
    func requestPermissionIfNeeded() async -> Bool
    func deliver(_ event: TeleDriveNotificationEvent) async
}

/// Native macOS UserNotifications service that respects user preferences, system permissions,
/// and safely no-ops when running outside an app bundle (such as `swift run`).
public final class MacNotificationService: UserNotificationDelivering, @unchecked Sendable {
    private let preferences: AppPreferencesStore

    public init(preferences: AppPreferencesStore = AppPreferencesStore()) {
        self.preferences = preferences
    }

    private var isBundledApp: Bool {
        Bundle.main.bundleIdentifier != nil && Bundle.main.bundleURL.pathExtension == "app"
    }

    public func requestPermissionIfNeeded() async -> Bool {
        guard preferences.notificationsEnabled, isBundledApp else { return false }
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional:
            return true
        case .notDetermined:
            return (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
        default:
            return false
        }
    }

    public func deliver(_ event: TeleDriveNotificationEvent) async {
        guard preferences.notificationsEnabled, isBundledApp else { return }
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else {
            return
        }

        let content = UNMutableNotificationContent()
        content.title = event.title
        content.body = event.body
        content.sound = .default

        let request = UNNotificationRequest(
            identifier: "\(event.identifier).\(UUID().uuidString)",
            content: content,
            trigger: nil
        )
        try? await center.add(request)
    }
}
