import Foundation
import TDLibKit

public struct TelegramUserProfile: Equatable, Hashable, Codable, Sendable {
    public let id: Int64
    public let firstName: String
    public let lastName: String
    public let username: String?
    public let phoneNumber: String
    public let isPremium: Bool

    public init(
        id: Int64,
        firstName: String,
        lastName: String,
        username: String?,
        phoneNumber: String,
        isPremium: Bool
    ) {
        self.id = id
        self.firstName = firstName
        self.lastName = lastName
        self.username = username
        self.phoneNumber = phoneNumber
        self.isPremium = isPremium
    }

    public var displayName: String {
        let full = [firstName, lastName]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        if !full.isEmpty { return full }
        if let username, !username.isEmpty { return "@\(username)" }
        return phoneNumber.isEmpty ? "Telegram Account" : "+\(phoneNumber)"
    }

    public var formattedHandle: String? {
        guard let username, !username.isEmpty else { return nil }
        return "@\(username)"
    }

    public init(tdUser: User) {
        self.id = tdUser.id
        self.firstName = tdUser.firstName
        self.lastName = tdUser.lastName
        self.username = tdUser.usernames?.editableUsername ?? tdUser.usernames?.activeUsernames.first
        self.phoneNumber = tdUser.phoneNumber
        self.isPremium = tdUser.isPremium
    }
}

public struct CodeDeliveryInfo: Equatable, Sendable {
    public let phoneNumber: String
    public let deliveryDescription: String
    public let codeLength: Int?
    public let timeoutSeconds: Int
    public let canResend: Bool

    public init(
        phoneNumber: String,
        deliveryDescription: String,
        codeLength: Int?,
        timeoutSeconds: Int,
        canResend: Bool
    ) {
        self.phoneNumber = phoneNumber
        self.deliveryDescription = deliveryDescription
        self.codeLength = codeLength
        self.timeoutSeconds = timeoutSeconds
        self.canResend = canResend
    }

    public init(tdInfo: AuthenticationCodeInfo) {
        self.phoneNumber = tdInfo.phoneNumber
        self.timeoutSeconds = tdInfo.timeout
        self.canResend = tdInfo.nextType != nil
        switch tdInfo.type {
        case .authenticationCodeTypeTelegramMessage(let info):
            self.deliveryDescription = "Check the Telegram app on another logged-in device."
            self.codeLength = info.length
        case .authenticationCodeTypeSms(let info):
            self.deliveryDescription = "An SMS code was sent to \(tdInfo.phoneNumber)."
            self.codeLength = info.length
        case .authenticationCodeTypeSmsWord:
            self.deliveryDescription = "A verification word was sent via SMS to \(tdInfo.phoneNumber)."
            self.codeLength = nil
        case .authenticationCodeTypeSmsPhrase:
            self.deliveryDescription = "A verification phrase was sent via SMS to \(tdInfo.phoneNumber)."
            self.codeLength = nil
        case .authenticationCodeTypeCall(let info):
            self.deliveryDescription = "Telegram is calling \(tdInfo.phoneNumber) with your code."
            self.codeLength = info.length
        case .authenticationCodeTypeFlashCall:
            self.deliveryDescription = "Enter the phone number from Telegram's incoming call."
            self.codeLength = nil
        case .authenticationCodeTypeMissedCall(let info):
            self.deliveryDescription = "Enter the last \(info.length) digits of the missed call number."
            self.codeLength = info.length
        case .authenticationCodeTypeFragment(let info):
            self.deliveryDescription = "Check Fragment for your \(info.length)-digit login code."
            self.codeLength = info.length
        case .authenticationCodeTypeFirebaseAndroid(let info):
            self.deliveryDescription = "A verification code was sent to your Android device."
            self.codeLength = info.length
        case .authenticationCodeTypeFirebaseIos(let info):
            self.deliveryDescription = "A verification code was sent to your iOS device."
            self.codeLength = info.length
        }
    }
}

public struct PasswordChallengeInfo: Equatable, Sendable {
    public let hint: String
    public let hasRecoveryEmail: Bool
    public let recoveryEmailPattern: String

    public init(hint: String, hasRecoveryEmail: Bool, recoveryEmailPattern: String) {
        self.hint = hint
        self.hasRecoveryEmail = hasRecoveryEmail
        self.recoveryEmailPattern = recoveryEmailPattern
    }

    public init(tdState: AuthorizationStateWaitPassword) {
        self.hint = tdState.passwordHint
        self.hasRecoveryEmail = tdState.hasRecoveryEmailAddress
        self.recoveryEmailPattern = tdState.recoveryEmailAddressPattern
    }
}

public enum TelegramAuthState: Equatable, Sendable {
    case unconfigured
    case initializing
    case waitTdlibParameters
    case waitPhoneNumber
    case waitCode(CodeDeliveryInfo)
    case waitEmailAddress
    case waitEmailCode(emailPattern: String)
    case waitPassword(PasswordChallengeInfo)
    case waitRegistration
    case ready(TelegramUserProfile)
    case loggingOut
    case closing
    case closed
    case failed(String)

    public var isReady: Bool {
        if case .ready = self { return true }
        return false
    }

    public var userProfile: TelegramUserProfile? {
        if case .ready(let profile) = self { return profile }
        return nil
    }

    public var statusDescription: String {
        switch self {
        case .unconfigured: return "Not configured"
        case .initializing: return "Starting Telegram engine…"
        case .waitTdlibParameters: return "Configuring TDLib…"
        case .waitPhoneNumber: return "Waiting for phone number"
        case .waitCode: return "Waiting for login code"
        case .waitEmailAddress: return "Waiting for email address"
        case .waitEmailCode: return "Waiting for email verification code"
        case .waitPassword: return "Waiting for 2FA password"
        case .waitRegistration: return "Account registration required"
        case .ready(let profile): return "Connected as \(profile.displayName)"
        case .loggingOut: return "Signing out…"
        case .closing: return "Closing Telegram session…"
        case .closed: return "Session closed"
        case .failed(let message): return "Error: \(message)"
        }
    }
}

public enum TelegramConnectionState: Equatable, Sendable {
    case disconnected
    case waitingForNetwork
    case connectingToProxy
    case connecting
    case updating
    case ready

    public init(tdState: ConnectionState) {
        switch tdState {
        case .connectionStateWaitingForNetwork: self = .waitingForNetwork
        case .connectionStateConnectingToProxy: self = .connectingToProxy
        case .connectionStateConnecting: self = .connecting
        case .connectionStateUpdating: self = .updating
        case .connectionStateReady: self = .ready
        }
    }

    public var label: String {
        switch self {
        case .disconnected: return "Disconnected"
        case .waitingForNetwork: return "Waiting for network…"
        case .connectingToProxy: return "Connecting to proxy…"
        case .connecting: return "Connecting to Telegram…"
        case .updating: return "Syncing…"
        case .ready: return "Connected"
        }
    }
}

/// Pure helper for validating and normalizing phone numbers before sending to TDLib.
public enum PhoneNumberValidator {
    public static func normalize(_ raw: String) throws -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let allowed = CharacterSet.decimalDigits.union(CharacterSet(charactersIn: "+"))
        let cleaned = trimmed.unicodeScalars
            .filter { allowed.contains($0) }
            .map(String.init)
            .joined()

        let digits = cleaned.filter(\.isNumber)
        guard digits.count >= 7 && digits.count <= 15 else {
            throw TeleDriveError.invalidPhoneNumber
        }
        return cleaned.hasPrefix("+") ? cleaned : "+\(digits)"
    }
}
