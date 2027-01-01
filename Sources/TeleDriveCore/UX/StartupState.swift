import Foundation

/// Explicit non-blocking startup progression so the macOS UI stays immediately interactive
/// while local database health checks and Telegram session restoration run asynchronously.
public enum StartupState: Equatable, Sendable {
    case initializing
    case loadingDatabase
    case restoringSession
    case ready
    case degraded(String)

    public var isReady: Bool {
        if case .ready = self { return true }
        return false
    }

    public var statusText: String {
        switch self {
        case .initializing: return "Initializing local services…"
        case .loadingDatabase: return "Verifying local database…"
        case .restoringSession: return "Restoring Telegram session…"
        case .ready: return "Ready"
        case .degraded(let reason): return reason
        }
    }
}
