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

    private struct StoredItem {
        let secret: Data
        let synchronizable: Bool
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

    /// Stores (or replaces) the secret for `id` using the current backup setting.
    static func save(_ secret: Data, id: String) throws {
        try save(
            secret,
            id: id,
            synchronizable: AppSettings.isICloudKeychainBackupEnabled
        )
    }

    /// Stores a secret either in iCloud Keychain or only on this device.
    static func save(_ secret: Data, id: String, synchronizable: Bool) throws {
        let previousItem = try storedItem(id: id)
        let deleteStatus = SecItemDelete(matchQuery(id: id) as CFDictionary)
        guard deleteStatus == errSecSuccess || deleteStatus == errSecItemNotFound else {
            throw KeychainError.unexpectedStatus(deleteStatus)
        }

        let status = add(secret, id: id, synchronizable: synchronizable)
        guard status == errSecSuccess else {
            if let previousItem {
                _ = add(
                    previousItem.secret,
                    id: id,
                    synchronizable: previousItem.synchronizable
                )
            }
            throw KeychainError.unexpectedStatus(status)
        }

        cacheLock.withLock { cache[id] = secret }
    }

    /// Moves existing secrets between iCloud Keychain and device-only Keychain.
    static func setSynchronizable(_ synchronizable: Bool, ids: [String]) throws {
        for id in ids {
            guard let item = try storedItem(id: id),
                  item.synchronizable != synchronizable else {
                continue
            }
            try save(item.secret, id: id, synchronizable: synchronizable)
        }
    }

    /// Returns whether the stored secret participates in iCloud Keychain sync.
    static func isSynchronizable(id: String) -> Bool? {
        try? storedItem(id: id)?.synchronizable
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

    private static func add(
        _ secret: Data,
        id: String,
        synchronizable: Bool
    ) -> OSStatus {
        var query = baseQuery(id: id)
        query[kSecValueData as String] = secret
        query[kSecAttrSynchronizable as String] = synchronizable
        query[kSecAttrAccessible as String] = synchronizable
            ? kSecAttrAccessibleAfterFirstUnlock
            : kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        return SecItemAdd(query as CFDictionary, nil)
    }

    private static func storedItem(id: String) throws -> StoredItem? {
        var query = matchQuery(id: id)
        query[kSecReturnAttributes as String] = true
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess,
              let attributes = result as? [String: Any],
              let secret = attributes[kSecValueData as String] as? Data else {
            throw KeychainError.unexpectedStatus(status)
        }

        let synchronizable =
            (attributes[kSecAttrSynchronizable as String] as? NSNumber)?.boolValue
            ?? false
        return StoredItem(secret: secret, synchronizable: synchronizable)
    }
}

private extension NSLock {
    func withLock<T>(_ body: () -> T) -> T {
        lock()
        defer { unlock() }
        return body()
    }
}
