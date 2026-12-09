import Foundation
import Security

/// Where the assistant keeps secrets (API keys, refresh tokens). A protocol so tests and
/// previews never touch the real keychain.
public protocol SecretStore: Sendable {
    func get(_ account: String) throws -> String?
    /// Add or replace.
    func set(_ value: String, for account: String) throws
    /// Remove; removing something absent is not an error.
    func delete(_ account: String) throws
}

/// Account names for the items the assistant stores.
public enum SecretAccount {
    public static let grokAPIKey = "grok.apiKey"
    public static let googleRefreshToken = "google.refreshToken"
    /// The signed-in Google account's address, shown in Settings.
    public static let googleEmail = "google.email"
}

public struct KeychainError: Error, Equatable, CustomStringConvertible {
    public let status: OSStatus
    public var description: String {
        let text = SecCopyErrorMessageString(status, nil) as String? ?? "unknown"
        return "Keychain error \(status): \(text)"
    }
}

/// Generic-password items in the login keychain.
///
/// Uses the legacy file-based keychain on purpose (no `kSecUseDataProtectionKeychain`):
/// the data-protection keychain needs a keychain-access-groups entitlement tied to a team
/// ID, and Nook is ad-hoc signed with none. Because each ad-hoc build has a new code
/// signature, macOS may ask "Nook wants to use your confidential information" once after
/// an update; choosing Always Allow re-grants it.
public struct KeychainStore: SecretStore {
    public static let defaultService = "io.github.devin-m5706.nook.assistant"
    public let service: String

    public init(service: String = KeychainStore.defaultService) {
        self.service = service
    }

    private func query(_ account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    public func get(_ account: String) throws -> String? {
        var q = query(account)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &out)
        switch status {
        case errSecSuccess:
            guard let data = out as? Data else { return nil }
            return String(data: data, encoding: .utf8)
        case errSecItemNotFound:
            return nil
        default:
            throw KeychainError(status: status)
        }
    }

    public func set(_ value: String, for account: String) throws {
        let data = Data(value.utf8)
        let update = [kSecValueData as String: data]
        let status = SecItemUpdate(query(account) as CFDictionary, update as CFDictionary)
        switch status {
        case errSecSuccess:
            return
        case errSecItemNotFound:
            var add = query(account)
            add[kSecValueData as String] = data
            add[kSecAttrLabel as String] = "Nook assistant (\(account))"
            let addStatus = SecItemAdd(add as CFDictionary, nil)
            guard addStatus == errSecSuccess else { throw KeychainError(status: addStatus) }
        default:
            throw KeychainError(status: status)
        }
    }

    public func delete(_ account: String) throws {
        let status = SecItemDelete(query(account) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw KeychainError(status: status) }
    }
}

/// A `SecretStore` in memory, for tests and previews.
public final class InMemorySecretStore: SecretStore, @unchecked Sendable {
    private let lock = NSLock()
    private var items: [String: String]

    public init(_ items: [String: String] = [:]) {
        self.items = items
    }

    public func get(_ account: String) throws -> String? {
        lock.lock(); defer { lock.unlock() }
        return items[account]
    }

    public func set(_ value: String, for account: String) throws {
        lock.lock(); defer { lock.unlock() }
        items[account] = value
    }

    public func delete(_ account: String) throws {
        lock.lock(); defer { lock.unlock() }
        items[account] = nil
    }
}
