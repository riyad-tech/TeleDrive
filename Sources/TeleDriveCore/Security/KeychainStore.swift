import Foundation
import Security

public enum KeychainError: LocalizedError, Equatable, Sendable {
    case unexpectedStatus(OSStatus)
    case invalidDataEncoding
    case randomGenerationFailed(OSStatus)

    public var errorDescription: String? {
        switch self {
        case .unexpectedStatus(let status):
            if let message = SecCopyErrorMessageString(status, nil) as String? {
                return "Keychain error (\(status)): \(message)"
            }
            return "Keychain error (\(status))."
        case .invalidDataEncoding:
            return "Stored Keychain item could not be decoded as UTF-8."
        case .randomGenerationFailed(let status):
            return "Failed to generate secure random key (\(status))."
        }
    }
}

/// Abstraction over macOS Keychain for dependency injection and deterministic testing.
public protocol SecretStoring: Sendable {
    func save(_ data: Data, forKey key: String) throws
    func readData(forKey key: String) throws -> Data?
    func delete(forKey key: String) throws
    func deleteAll() throws
}

public extension SecretStoring {
    func save(_ value: String, forKey key: String) throws {
        try save(Data(value.utf8), forKey: key)
    }

    func readString(forKey key: String) throws -> String? {
        guard let data = try readData(forKey: key) else { return nil }
        guard let value = String(data: data, encoding: .utf8) else {
            throw KeychainError.invalidDataEncoding
        }
        return value
    }
}

/// Production macOS Keychain store scoped to this device only when unlocked.
public final class KeychainStore: SecretStoring {
    public static let shared = KeychainStore()

    private let service: String

    public init(service: String = "com.riyad.TeleDrive") {
        self.service = service
    }

    public func save(_ data: Data, forKey key: String) throws {
        let baseQuery: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key
        ]

        let deleteStatus = SecItemDelete(baseQuery as CFDictionary)
        if deleteStatus != errSecSuccess && deleteStatus != errSecItemNotFound {
            throw KeychainError.unexpectedStatus(deleteStatus)
        }

        var insertQuery = baseQuery
        insertQuery[kSecValueData as String] = data
        insertQuery[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly

        let addStatus = SecItemAdd(insertQuery as CFDictionary, nil)
        guard addStatus == errSecSuccess else {
            throw KeychainError.unexpectedStatus(addStatus)
        }
    }

    public func readData(forKey key: String) throws -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]

        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess else {
            throw KeychainError.unexpectedStatus(status)
        }
        return result as? Data
    }

    public func delete(forKey key: String) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: key
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainError.unexpectedStatus(status)
        }
    }

    public func deleteAll() throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainError.unexpectedStatus(status)
        }
    }
}
