import Foundation
import TDLibKit

public enum TeleDriveError: LocalizedError, Equatable, Sendable {
    case missingAPIConfiguration
    case invalidAPICredentials
    case invalidPhoneNumber
    case invalidVerificationCode
    case emptyPassword
    case notConnected
    case invalidAuthState(expected: String, actual: String)
    case databaseEncryptionKeyMismatch
    case transferLayerNotConfigured
    case tdlibError(code: Int, message: String)
    case storageDirectoryFailed(String)

    public var errorDescription: String? {
        switch self {
        case .missingAPIConfiguration:
            return "Add your Telegram API ID and API Hash first."
        case .invalidAPICredentials:
            return "Enter a valid numeric API ID and API Hash from my.telegram.org."
        case .invalidPhoneNumber:
            return "Enter a valid phone number including the country code (for example, +14155550100)."
        case .invalidVerificationCode:
            return "Enter the login code you received from Telegram."
        case .emptyPassword:
            return "Enter your Telegram Two-Step Verification password."
        case .notConnected:
            return "Telegram is not connected yet."
        case .invalidAuthState(let expected, let actual):
            return "Cannot perform this step right now (expected \(expected), currently \(actual))."
        case .databaseEncryptionKeyMismatch:
            return "Local Telegram session encryption key does not match the database on disk. Reset the local session to sign in again."
        case .transferLayerNotConfigured:
            return "Telegram file transfer is scheduled for Phase 2 and is not enabled yet."
        case .tdlibError(let code, let message):
            return Self.humanReadableTDLibMessage(code: code, message: message)
        case .storageDirectoryFailed(let details):
            return "Could not prepare local TeleDrive storage directory: \(details)"
        }
    }

    /// Maps any Swift error (including `TDLibKit.Error`) to a user-facing `TeleDriveError`.
    public static func from(_ error: Swift.Error) -> TeleDriveError {
        if let existing = error as? TeleDriveError {
            return existing
        }
        if let tdError = error as? TDLibKit.Error {
            if tdError.code == 401 && tdError.message.localizedCaseInsensitiveContains("encryption") {
                return .databaseEncryptionKeyMismatch
            }
            return .tdlibError(code: tdError.code, message: tdError.message)
        }
        return .tdlibError(code: -1, message: error.localizedDescription)
    }

    public static func humanReadableTDLibMessage(code: Int, message: String) -> String {
        let upper = message.uppercased()
        if upper.contains("PHONE_NUMBER_INVALID") {
            return "Invalid phone number. Include your country code (for example, +14155550100)."
        }
        if upper.contains("PHONE_CODE_INVALID") {
            return "The verification code is incorrect. Please check and try again."
        }
        if upper.contains("PHONE_CODE_EXPIRED") {
            return "The verification code has expired. Request a new code."
        }
        if upper.contains("PASSWORD_HASH_INVALID") {
            return "Incorrect Two-Step Verification password."
        }
        if upper.contains("API_ID_INVALID") || upper.contains("API_ID_PUBLISHED_FLOOD") {
            return "Invalid Telegram API ID or API Hash. Check your credentials at my.telegram.org."
        }
        if upper.contains("PHONE_NUMBER_BANNED") {
            return "This phone number is banned from Telegram."
        }
        if upper.contains("FLOOD_WAIT_") {
            let seconds = upper.components(separatedBy: "FLOOD_WAIT_").last?
                .components(separatedBy: CharacterSet.decimalDigits.inverted)
                .first
            if let seconds, !seconds.isEmpty {
                return "Too many attempts. Telegram requires waiting \(seconds) seconds before trying again."
            }
            return "Too many attempts. Please wait before trying again."
        }
        if code == 406 {
            return "Telegram declined the request. Please try again later."
        }
        return message.isEmpty ? "Telegram error (\(code))." : message
    }
}
