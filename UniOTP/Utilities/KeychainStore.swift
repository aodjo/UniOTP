//
//  KeychainStore.swift
//  UniOTP
//
//  Stores OTP shared secrets in the Keychain, keyed by a per-account id.
//  Only the id is persisted in SwiftData; the secret bytes never touch the
//  on-disk model store.
//

import Foundation
import Security

enum KeychainStore {
    /// Namespaces our items so they don't collide with other services.
    private static let service = "dev.junx.UniOTP.otp-secrets"

    /// In-memory cache so live code generation (once per second per account)
    /// doesn't hit the Keychain repeatedly.
    private static var cache = [String: Data]()
    private static let cacheLock = NSLock()

    enum KeychainError: LocalizedError {
        case unexpectedStatus(OSStatus)

        var errorDescription: String? {
            switch self {
            case .unexpectedStatus(let status):
                let message = SecCopyErrorMessageString(status, nil) as String? ?? "Unknown error"
                return "Keychain error (\(status)): \(message)"
            }
        }
    }

    private static func baseQuery(id: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecUseDataProtectionKeychain as String: true,
            kSecAttrService as String: service,
            kSecAttrAccount as String: id,
        ]
    }

    /// A lookup query that matches an item whether or not it is synchronizable,
    /// so we can find/replace items created before iCloud sync was enabled.
    private static func matchQuery(id: String) -> [String: Any] {
        var query = baseQuery(id: id)
        query[kSecAttrSynchronizable as String] = kSecAttrSynchronizableAny
        return query
    }

    /// Stores (or replaces) the secret for `id`.
    ///
    /// Items are marked synchronizable so they ride iCloud Keychain (end-to-end
    /// encrypted) to the user's other devices. `AfterFirstUnlock` (rather than a
    /// `ThisDeviceOnly` class) is required for synchronizable items.
    static func save(_ secret: Data, id: String) throws {
        // Replace any existing item (sync or not) to keep this idempotent.
        SecItemDelete(matchQuery(id: id) as CFDictionary)

        var query = baseQuery(id: id)
        query[kSecValueData as String] = secret
        query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        query[kSecAttrSynchronizable as String] = true

        let status = SecItemAdd(query as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw KeychainError.unexpectedStatus(status)
        }

        cacheLock.withLock { cache[id] = secret }
    }

    /// Returns the secret for `id`, or `nil` if it isn't present.
    static func load(id: String) -> Data? {
        if let cached = cacheLock.withLock({ cache[id] }) {
            return cached
        }

        var query = matchQuery(id: id)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        guard status == errSecSuccess, let data = result as? Data else {
            return nil
        }

        cacheLock.withLock { cache[id] = data }
        return data
    }

    /// Removes the secret for `id` (from this device and iCloud Keychain).
    static func delete(id: String) {
        SecItemDelete(matchQuery(id: id) as CFDictionary)
        cacheLock.withLock { _ = cache.removeValue(forKey: id) }
    }
}

private extension NSLock {
    func withLock<T>(_ body: () -> T) -> T {
        lock()
        defer { unlock() }
        return body()
    }
}
