import Foundation
import Security

/// Storage for secret material (session keys). Backed by the Keychain in the apps and by
/// memory in tests.
protocol SecretStore: Sendable {
    func set(_ data: Data, account: String) throws
    func get(account: String) -> Data?
    func remove(account: String)
    func removeAll()
}

enum SecretStoreError: Error, Equatable {
    case keychain(OSStatus)
}

final class KeychainSecretStore: SecretStore, @unchecked Sendable {
    let service: String

    init(service: String) { self.service = service }

    private func baseQuery(account: String? = nil) -> [String: Any] {
        var q: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
        ]
        if let account { q[kSecAttrAccount as String] = account }
        return q
    }

    func set(_ data: Data, account: String) throws {
        let query = baseQuery(account: account)
        let update: [String: Any] = [kSecValueData as String: data]
        let status = SecItemUpdate(query as CFDictionary, update as CFDictionary)
        if status == errSecItemNotFound {
            var add = query
            add[kSecValueData as String] = data
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            let addStatus = SecItemAdd(add as CFDictionary, nil)
            guard addStatus == errSecSuccess else { throw SecretStoreError.keychain(addStatus) }
        } else if status != errSecSuccess {
            throw SecretStoreError.keychain(status)
        }
    }

    func get(account: String) -> Data? {
        var q = baseQuery(account: account)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess else { return nil }
        return out as? Data
    }

    func remove(account: String) {
        SecItemDelete(baseQuery(account: account) as CFDictionary)
    }

    func removeAll() {
        SecItemDelete(baseQuery() as CFDictionary)
    }
}

final class InMemorySecretStore: SecretStore, @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String: Data] = [:]
    init() {}
    func set(_ data: Data, account: String) throws { lock.lock(); values[account] = data; lock.unlock() }
    func get(account: String) -> Data? { lock.lock(); defer { lock.unlock() }; return values[account] }
    func remove(account: String) { lock.lock(); values[account] = nil; lock.unlock() }
    func removeAll() { lock.lock(); values.removeAll(); lock.unlock() }
}
