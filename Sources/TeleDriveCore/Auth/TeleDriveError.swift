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
    case invalidFileURL(String)
    case fileNotFound(String)
    case fileNotReadable(String)
    case directoryUploadUnsupported(String)
    case emptyFileUnsupported(String)
    case fileExceedsTelegramLimit(fileName: String, size: Int64, limit: Int64)
    case fileIntegrityMismatch(fileName: String)
    case remoteFileUnavailable(String)
    case rateLimited(retryAfterSeconds: Int)
    case transferCancelled
    case invalidFolderName
    case folderNotFound
    case deletionConfirmationRequired
    case cannotRemoveSavedMessages
    case previewFileTooLarge(fileName: String, size: Int64, limit: Int64)
    case insufficientDiskSpace(required: Int64, available: Int64)
    case databaseCorrupted(String)
    case incompatibleBackupVersion(backupVersion: Int, supportedVersion: Int)
    case unsafeFilePath(String)
    case symlinkNotAllowed(String)
    case unauthorizedDestination(Int64)
    case databaseError(String)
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
            return "Telegram storage engine is not initialized."
        case .invalidFileURL(let value):
            return "Invalid local file URL: \(value)"
        case .fileNotFound(let name):
            return "File not found: \(name)"
        case .fileNotReadable(let name):
            return "TeleDrive does not have permission to read \(name)."
        case .directoryUploadUnsupported(let name):
            return "Folders cannot be uploaded directly yet: \(name)"
        case .emptyFileUnsupported(let name):
            return "Telegram does not allow uploading empty (0-byte) files: \(name)"
        case .fileExceedsTelegramLimit(let fileName, let size, let limit):
            let formattedSize = ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
            let formattedLimit = ByteCountFormatter.string(fromByteCount: limit, countStyle: .file)
            return "\(fileName) (\(formattedSize)) exceeds Telegram's \(formattedLimit) file size limit."
        case .fileIntegrityMismatch(let fileName):
            return "Downloaded file \(fileName) failed integrity verification."
        case .remoteFileUnavailable(let fileName):
            return "\(fileName) is no longer available in Telegram (message may have been deleted or revoked)."
        case .rateLimited(let seconds):
            return "Telegram rate limit reached. Retrying automatically in \(seconds) seconds."
        case .transferCancelled:
            return "Transfer was cancelled."
        case .invalidFolderName:
            return "Folder name cannot be empty."
        case .folderNotFound:
            return "The selected folder could not be found."
        case .deletionConfirmationRequired:
            return "Explicit user confirmation is required before deleting files from Telegram."
        case .cannotRemoveSavedMessages:
            return "Saved Messages is the default storage destination and cannot be removed."
        case .previewFileTooLarge(let fileName, let size, let limit):
            let formattedSize = ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
            let formattedLimit = ByteCountFormatter.string(fromByteCount: limit, countStyle: .file)
            return "\(fileName) (\(formattedSize)) exceeds the \(formattedLimit) automatic Quick Look cache limit. Download it first to preview."
        case .insufficientDiskSpace(let required, let available):
            let req = ByteCountFormatter.string(fromByteCount: required, countStyle: .file)
            let avail = ByteCountFormatter.string(fromByteCount: available, countStyle: .file)
            return "Not enough free disk space (needs \(req), only \(avail) available)."
        case .databaseCorrupted(let details):
            return "Local database integrity check failed: \(details)"
        case .incompatibleBackupVersion(let backupVersion, let supportedVersion):
            return "Backup schema version v\(backupVersion) is newer than this version of TeleDrive (v\(supportedVersion))."
        case .unsafeFilePath(let path):
            return "Blocked unsafe file path: \(path)"
        case .symlinkNotAllowed(let name):
            return "Symbolic links are not allowed for security reasons: \(name)"
        case .unauthorizedDestination(let chatID):
            return "Blocked operation on unregistered Telegram destination (\(chatID))."
        case .databaseError(let message):
            return "Local database error: \(message)"
        case .tdlibError(let code, let message):
            return Self.humanReadableTDLibMessage(code: code, message: message)
        case .storageDirectoryFailed(let details):
            return "Could not prepare local TeleDrive storage directory: \(details)"
        }
    }

    public static func floodWaitSeconds(from message: String) -> Int? {
        let upper = message.uppercased()
        guard upper.contains("FLOOD_WAIT_") else { return nil }
        let digits = upper.components(separatedBy: "FLOOD_WAIT_").last?
            .components(separatedBy: CharacterSet.decimalDigits.inverted)
            .first
        return digits.flatMap(Int.init)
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
        let redacted = LogSanitizer.redact(message)
        return redacted.isEmpty ? "Telegram error (\(code))." : redacted
    }
}
