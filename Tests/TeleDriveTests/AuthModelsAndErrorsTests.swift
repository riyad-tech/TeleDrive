import Foundation
import TDLibKit
import Testing
@testable import TeleDriveCore

@Suite("Auth Models and Error Mapping Tests")
struct AuthModelsAndErrorsTests {
    @Test("PhoneNumberValidator normalizes valid numbers")
    func phoneNumberValidatorNormalizesValidNumbers() throws {
        #expect(try PhoneNumberValidator.normalize("+1 (415) 555-0100") == "+14155550100")
        #expect(try PhoneNumberValidator.normalize("8801712345678") == "+8801712345678")
        #expect(try PhoneNumberValidator.normalize("  +44 20 7946 0958  ") == "+442079460958")
    }

    @Test("PhoneNumberValidator rejects invalid numbers")
    func phoneNumberValidatorRejectsInvalidNumbers() {
        #expect(throws: TeleDriveError.invalidPhoneNumber) {
            _ = try PhoneNumberValidator.normalize("123")
        }
        #expect(throws: TeleDriveError.invalidPhoneNumber) {
            _ = try PhoneNumberValidator.normalize("abc")
        }
        #expect(throws: TeleDriveError.invalidPhoneNumber) {
            _ = try PhoneNumberValidator.normalize("+1234567890123456789")
        }
    }

    @Test("TDLib errors map to human-readable TeleDriveError")
    func tdlibErrorMapping() {
        let invalidPhone = TeleDriveError.from(TDLibKit.Error(code: 400, message: "PHONE_NUMBER_INVALID"))
        #expect(invalidPhone.localizedDescription.contains("country code"))

        let invalidCode = TeleDriveError.from(TDLibKit.Error(code: 400, message: "PHONE_CODE_INVALID"))
        #expect(invalidCode.localizedDescription.contains("incorrect"))

        let expiredCode = TeleDriveError.from(TDLibKit.Error(code: 400, message: "PHONE_CODE_EXPIRED"))
        #expect(expiredCode.localizedDescription.contains("expired"))

        let invalidPassword = TeleDriveError.from(TDLibKit.Error(code: 400, message: "PASSWORD_HASH_INVALID"))
        #expect(invalidPassword.localizedDescription.contains("Two-Step Verification"))

        let floodWait = TeleDriveError.from(TDLibKit.Error(code: 429, message: "FLOOD_WAIT_42"))
        #expect(floodWait.localizedDescription.contains("42 seconds"))

        let encryptionMismatch = TeleDriveError.from(TDLibKit.Error(code: 401, message: "Wrong database encryption key"))
        #expect(encryptionMismatch == .databaseEncryptionKeyMismatch)

        let code406 = TeleDriveError.from(TDLibKit.Error(code: 406, message: "INTERNAL_SECRET_MESSAGE"))
        #expect(!code406.localizedDescription.contains("INTERNAL_SECRET_MESSAGE"))
    }

    @Test("TelegramUserProfile display name fallbacks work")
    func userProfileDisplayNameFallbacks() {
        let full = TelegramUserProfile(id: 1, firstName: "Ada", lastName: "Lovelace", username: "ada", phoneNumber: "14155550100", isPremium: true)
        #expect(full.displayName == "Ada Lovelace")
        #expect(full.formattedHandle == "@ada")

        let usernameOnly = TelegramUserProfile(id: 2, firstName: "", lastName: "", username: "teleuser", phoneNumber: "14155550100", isPremium: false)
        #expect(usernameOnly.displayName == "@teleuser")

        let phoneOnly = TelegramUserProfile(id: 3, firstName: "", lastName: "", username: nil, phoneNumber: "14155550100", isPremium: false)
        #expect(phoneOnly.displayName == "+14155550100")
        #expect(phoneOnly.formattedHandle == nil)
    }

    @Test("TelegramConnectionState maps all TDLib states")
    func connectionStateMapping() {
        #expect(TelegramConnectionState(tdState: .connectionStateWaitingForNetwork) == .waitingForNetwork)
        #expect(TelegramConnectionState(tdState: .connectionStateConnectingToProxy) == .connectingToProxy)
        #expect(TelegramConnectionState(tdState: .connectionStateConnecting) == .connecting)
        #expect(TelegramConnectionState(tdState: .connectionStateUpdating) == .updating)
        #expect(TelegramConnectionState(tdState: .connectionStateReady) == .ready)
    }
}
